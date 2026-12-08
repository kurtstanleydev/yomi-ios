import Foundation
import Network
import Observation
import YomiCore

/// Central manager orchestrating background downloads and .cbz archive generation.
@Observable
public final class DownloadManager: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    public static let shared = DownloadManager()

    public private(set) var queue: [DownloadJob] = []
    public private(set) var isProcessing: Bool = false
    public var backgroundCompletionHandler: (() -> Void)?

    @ObservationIgnored private var backgroundSession: URLSession?
    @ObservationIgnored private let queueLock = NSLock()
    @ObservationIgnored private let pathMonitor: NWPathMonitor?
    @ObservationIgnored private let pathMonitorQueue = DispatchQueue(label: "com.yomi.downloader.network")
    @ObservationIgnored private let customDownloadsRoot: URL?
    @ObservationIgnored private let wifiOnlyOverride: Bool?
    @ObservationIgnored private var hasUnmeteredNetwork = false
    @ObservationIgnored private var activeTask: Task<Void, Never>?
    @ObservationIgnored private var activeJobID: UUID?

    private override init() {
        self.customDownloadsRoot = nil
        self.wifiOnlyOverride = nil
        self.pathMonitor = NWPathMonitor()
        super.init()

        let config = URLSessionConfiguration.background(withIdentifier: "com.yomi.downloader.session")
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        self.backgroundSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)

        pathMonitor?.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let unmetered = path.status == .satisfied
                && (!path.isExpensive || path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet))
            let becameAvailable = self.withQueueLock {
                let transition = unmetered && !self.hasUnmeteredNetwork
                self.hasUnmeteredNetwork = unmetered
                return transition
            }
            if becameAvailable {
                self.processNextJobIfNeeded()
            }
        }
        pathMonitor?.start(queue: pathMonitorQueue)
    }

    /// Isolated initializer for deterministic unit testing without background URLSession or shared disk paths.
    internal init(downloadsRoot: URL, wifiOnly: Bool = false, initialUnmetered: Bool = true) {
        self.customDownloadsRoot = downloadsRoot
        self.wifiOnlyOverride = wifiOnly
        self.pathMonitor = nil
        self.hasUnmeteredNetwork = initialUnmetered
        super.init()
    }

    private func withQueueLock<T>(_ body: () -> T) -> T {
        queueLock.lock()
        defer { queueLock.unlock() }
        return body()
    }

    private var isWifiOnlyEnabled: Bool {
        if let override = wifiOnlyOverride { return override }
        return (UserDefaults.standard.object(forKey: "yomi.download.wifiOnly") as? Bool) ?? true
    }

    /// True while the queue is intentionally waiting for an unmetered Wi-Fi connection.
    public var isWaitingForWiFi: Bool {
        withQueueLock {
            isWifiOnlyEnabled
                && !hasUnmeteredNetwork
                && queue.contains { $0.status == .queued }
        }
    }

    /// Re-evaluates the queue, for example immediately after the user turns off Wi-Fi-only mode.
    public func processQueuedJobs() {
        processNextJobIfNeeded()
    }

    /// Enqueues chapters for background download.
    public func enqueue(manga: Manga, chapters: [Chapter], source: any SourceProtocol) {
        withQueueLock {
            for chapter in chapters {
                guard let chId = chapter.id, let mId = manga.id, !isChapterDownloaded(chapterId: chId, mangaId: mId) else {
                    continue
                }
                if !queue.contains(where: { $0.chapter.id == chapter.id }) {
                    queue.append(DownloadJob(manga: manga, chapter: chapter, source: source, status: .queued))
                }
            }
        }
        processNextJobIfNeeded()
    }

    /// Checks if a chapter file exists on local storage.
    public func isChapterDownloaded(chapterId: Int64, mangaId: Int64) -> Bool {
        guard let url = getDownloadedCBZURL(chapterId: chapterId, mangaId: mangaId) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// Returns the file URL of the downloaded .cbz archive.
    public func getDownloadedCBZURL(chapterId: Int64, mangaId: Int64) -> URL? {
        downloadsRootURL()?.appendingPathComponent("\(mangaId)/\(chapterId).cbz")
    }

    /// Deletes a downloaded chapter archive from disk and prunes empty manga folders.
    public func deleteDownloadedChapter(chapterId: Int64, mangaId: Int64) throws {
        guard let url = getDownloadedCBZURL(chapterId: chapterId, mangaId: mangaId),
              FileManager.default.fileExists(atPath: url.path) else {
            return
        }
        try FileManager.default.removeItem(at: url)

        let parentDir = url.deletingLastPathComponent()
        let remaining = (try? FileManager.default.contentsOfDirectory(atPath: parentDir.path)) ?? []
        if remaining.isEmpty {
            try? FileManager.default.removeItem(at: parentDir)
        }
    }

    /// Lists every completed .cbz archive on disk.
    public func listDownloadedChapterFiles() -> [DownloadedChapterFile] {
        guard let root = downloadsRootURL() else { return [] }
        let fileManager = FileManager.default
        guard let mangaDirs = try? fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var files: [DownloadedChapterFile] = []
        for mangaDir in mangaDirs {
            guard (try? mangaDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  let mangaId = Int64(mangaDir.lastPathComponent) else { continue }
            let chapterFiles = (try? fileManager.contentsOfDirectory(
                at: mangaDir,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]
            )) ?? []

            for file in chapterFiles where file.pathExtension.lowercased() == "cbz" {
                guard let chapterId = Int64(file.deletingPathExtension().lastPathComponent) else { continue }
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                files.append(DownloadedChapterFile(
                    mangaId: mangaId,
                    chapterId: chapterId,
                    fileURL: file,
                    byteCount: Int64(size)
                ))
            }
        }
        return files.sorted { $0.fileURL.path < $1.fileURL.path }
    }

    public func downloadedChapterCounts() -> [Int64: Int] {
        listDownloadedChapterFiles().reduce(into: [Int64: Int]()) { counts, file in
            counts[file.mangaId, default: 0] += 1
        }
    }

    public func downloadedChapterIDs() -> Set<Int64> {
        Set(listDownloadedChapterFiles().map(\.chapterId))
    }

    public func totalDownloadedBytes() -> Int64 {
        listDownloadedChapterFiles().reduce(0) { $0 + $1.byteCount }
    }

    /// Deletes every downloaded archive. Active queue jobs are cancelled first.
    public func deleteAllDownloadedChapters() throws {
        let task: Task<Void, Never>? = withQueueLock {
            queue.removeAll()
            let current = activeTask
            activeTask = nil
            activeJobID = nil
            isProcessing = false
            return current
        }
        task?.cancel()

        guard let root = downloadsRootURL(), FileManager.default.fileExists(atPath: root.path) else { return }
        try FileManager.default.removeItem(at: root)
    }

    private func downloadsRootURL() -> URL? {
        if let customDownloadsRoot { return customDownloadsRoot }
        do {
            let appSupport = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            return appSupport.appendingPathComponent("Yomi/downloads", isDirectory: true)
        } catch {
            return nil
        }
    }

    /// Pauses an active or queued download job. If active, cancels in-flight work and moves on to the next job.
    public func pause(jobId: UUID) {
        let taskToCancel: Task<Void, Never>? = withQueueLock {
            if let idx = queue.firstIndex(where: { $0.id == jobId }) {
                queue[idx].status = .paused
            }
            if activeJobID == jobId {
                return activeTask
            }
            return nil
        }
        taskToCancel?.cancel()
    }

    /// Resumes a paused download job and resumes processing.
    public func resume(jobId: UUID) {
        withQueueLock {
            if let idx = queue.firstIndex(where: { $0.id == jobId }), queue[idx].status == .paused {
                queue[idx].status = .queued
            }
        }
        processNextJobIfNeeded()
    }

    /// Cancels and removes a job from the queue.
    public func cancel(jobId: UUID) {
        let taskToCancel: Task<Void, Never>? = withQueueLock {
            let isActive = activeJobID == jobId
            queue.removeAll { $0.id == jobId }
            return isActive ? activeTask : nil
        }
        taskToCancel?.cancel()
    }

    /// Removes completed and failed jobs while keeping active work untouched.
    public func clearFinishedJobs() {
        withQueueLock {
            queue.removeAll { job in
                switch job.status {
                case .completed, .failed: return true
                case .queued, .downloading, .paused: return false
                }
            }
        }
    }

    /// Requeues a failed or paused download. Existing partial archives are overwritten on completion.
    public func retry(jobId: UUID) {
        withQueueLock {
            if let index = queue.firstIndex(where: { $0.id == jobId }) {
                queue[index].status = .queued
            }
        }
        processNextJobIfNeeded()
    }

    // MARK: - Queue Processing

    private func processNextJobIfNeeded() {
        let shouldEndActivity: Bool = withQueueLock {
            guard !isProcessing else { return false }
            if isWifiOnlyEnabled && !hasUnmeteredNetwork { return false }

            guard let nextIndex = queue.firstIndex(where: { $0.status == .queued }) else {
                return true
            }

            isProcessing = true
            let currentJob = queue[nextIndex]
            queue[nextIndex].status = .downloading(progress: 0, current: 0, total: 0)
            activeJobID = currentJob.id
            activeTask = Task {
                await self.executeDownload(job: currentJob)
            }
            return false
        }

        if shouldEndActivity {
            DownloadActivityController.shared.endActivity()
        }
    }

    private func executeDownload(job: DownloadJob) async {
        var stagingURL: URL?
        do {
            let pages = try await job.source.getPageList(chapter: job.chapter)
            let total = pages.count
            guard total > 0 else {
                throw YomiError.networkError("The source returned no pages for this chapter.")
            }

            guard let chId = job.chapter.id, let mId = job.manga.id,
                  let targetURL = getDownloadedCBZURL(chapterId: chId, mangaId: mId) else {
                throw YomiError.storageError("Invalid storage path")
            }

            let dirURL = targetURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

            let partURL = targetURL.appendingPathExtension("part")
            stagingURL = partURL
            let writer = try CBZWriter(destinationURL: partURL, manga: job.manga, chapter: job.chapter)

            DownloadActivityController.shared.startActivity(
                mangaTitle: job.manga.title,
                chapterName: job.chapter.name,
                totalPages: total,
                remainingCount: remainingQueuedCount()
            )

            for (index, page) in pages.enumerated() {
                try Task.checkCancellation()
                let data = try await fetchPageDataWithRetry(source: job.source, page: page)
                try Task.checkCancellation()
                try writer.appendImageData(data)

                let progress = Float(index + 1) / Float(total)
                updateJobStatus(jobId: job.id, status: .downloading(progress: progress, current: index + 1, total: total))

                DownloadActivityController.shared.updateProgress(
                    mangaTitle: job.manga.title,
                    chapterName: job.chapter.name,
                    downloadedPages: index + 1,
                    totalPages: total,
                    remainingCount: remainingQueuedCount()
                )
            }

            try Task.checkCancellation()
            try writer.finish()
            try Task.checkCancellation()

            if FileManager.default.fileExists(atPath: targetURL.path) {
                try FileManager.default.removeItem(at: targetURL)
            }
            try FileManager.default.moveItem(at: partURL, to: targetURL)
            stagingURL = nil

            updateJobStatus(jobId: job.id, status: .completed(path: targetURL.path))
        } catch {
            if let stagingURL, FileManager.default.fileExists(atPath: stagingURL.path) {
                try? FileManager.default.removeItem(at: stagingURL)
            }
            if !Task.isCancelled && !isJobPaused(jobId: job.id) {
                updateJobStatus(jobId: job.id, status: .failed(error: error.localizedDescription))
            }
        }

        completeActiveJob(jobId: job.id)
        processNextJobIfNeeded()
    }

    private func fetchPageDataWithRetry(source: any SourceProtocol, page: ReaderPage) async throws -> Data {
        let retryDelaysNs: [UInt64] = [400_000_000, 1_000_000_000]
        var lastError: Error = YomiError.networkError("Empty image response for page \(page.index + 1)")

        for attempt in 0...retryDelaysNs.count {
            try Task.checkCancellation()
            do {
                let data = try await source.getImageData(page: page)
                if !data.isEmpty {
                    return data
                }
                lastError = YomiError.networkError("Empty image response for page \(page.index + 1)")
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
            if attempt < retryDelaysNs.count {
                try await Task.sleep(nanoseconds: retryDelaysNs[attempt])
            }
        }
        throw lastError
    }

    private func remainingQueuedCount() -> Int {
        withQueueLock {
            queue.filter { $0.status == .queued }.count
        }
    }

    private func isJobPaused(jobId: UUID) -> Bool {
        withQueueLock {
            queue.first(where: { $0.id == jobId })?.status == .paused
        }
    }

    private func completeActiveJob(jobId: UUID) {
        withQueueLock {
            isProcessing = false
            if activeJobID == jobId {
                activeJobID = nil
                activeTask = nil
            }
        }
    }

    private func updateJobStatus(jobId: UUID, status: DownloadStatus) {
        withQueueLock {
            if let idx = queue.firstIndex(where: { $0.id == jobId }) {
                // Never overwrite an intentional pause with an in-flight progress tick.
                if queue[idx].status == .paused, case .downloading = status {
                    return
                }
                queue[idx].status = status
            }
        }
    }

    // MARK: - URLSessionDownloadDelegate

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // Handled through page fetch pipeline and incremental CBZ writer
    }

    public func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async { [weak self] in
            self?.backgroundCompletionHandler?()
            self?.backgroundCompletionHandler = nil
        }
    }
}
