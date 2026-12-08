import Foundation

#if canImport(ActivityKit)
import ActivityKit

/// Attributes defining the Dynamic Island and Lock Screen Live Activity for active chapter downloads.
public struct DownloadActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var currentMangaTitle: String
        public var currentChapterName: String
        public var downloadedPages: Int
        public var totalPages: Int
        public var remainingJobsCount: Int
        public var progress: Double

        public init(
            currentMangaTitle: String,
            currentChapterName: String,
            downloadedPages: Int,
            totalPages: Int,
            remainingJobsCount: Int,
            progress: Double
        ) {
            self.currentMangaTitle = currentMangaTitle
            self.currentChapterName = currentChapterName
            self.downloadedPages = downloadedPages
            self.totalPages = totalPages
            self.remainingJobsCount = remainingJobsCount
            self.progress = progress
        }
    }

    public var queueId: String

    public init(queueId: String = UUID().uuidString) {
        self.queueId = queueId
    }
}

/// Controller managing the lifecycle of the download Live Activity.
public final class DownloadActivityController: @unchecked Sendable {
    public static let shared = DownloadActivityController()

    private let lock = NSLock()
    private var activeActivity: Activity<DownloadActivityAttributes>?

    private init() {}

    /// Starts or updates a Dynamic Island Live Activity for a downloading chapter.
    public func startActivity(mangaTitle: String, chapterName: String, totalPages: Int, remainingCount: Int) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        let initialContent = DownloadActivityAttributes.ContentState(
            currentMangaTitle: mangaTitle,
            currentChapterName: chapterName,
            downloadedPages: 0,
            totalPages: totalPages,
            remainingJobsCount: remainingCount,
            progress: 0.0
        )

        if let existing = currentActivity() {
            Task {
                await existing.update(.init(state: initialContent, staleDate: nil))
            }
            return
        }

        let attributes = DownloadActivityAttributes()
        do {
            let created = try Activity.request(
                attributes: attributes,
                content: .init(state: initialContent, staleDate: nil)
            )
            setActiveActivity(created)
        } catch {
            print("[DownloadActivity] Failed to request Live Activity: \(error)")
        }
    }

    /// Updates the Live Activity with latest page progress.
    public func updateProgress(mangaTitle: String, chapterName: String, downloadedPages: Int, totalPages: Int, remainingCount: Int) {
        guard let activity = currentActivity() else { return }

        let progress = totalPages > 0 ? Double(downloadedPages) / Double(totalPages) : 0.0
        let updatedContent = DownloadActivityAttributes.ContentState(
            currentMangaTitle: mangaTitle,
            currentChapterName: chapterName,
            downloadedPages: downloadedPages,
            totalPages: totalPages,
            remainingJobsCount: remainingCount,
            progress: progress
        )

        Task {
            await activity.update(.init(state: updatedContent, staleDate: nil))
        }
    }

    /// Dismisses the Live Activity once all chapter downloads are complete.
    public func endActivity() {
        guard let activity = takeActiveActivity() else { return }
        Task {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private func currentActivity() -> Activity<DownloadActivityAttributes>? {
        lock.lock()
        defer { lock.unlock() }
        return activeActivity
    }

    private func setActiveActivity(_ activity: Activity<DownloadActivityAttributes>) {
        lock.lock()
        defer { lock.unlock() }
        activeActivity = activity
    }

    private func takeActiveActivity() -> Activity<DownloadActivityAttributes>? {
        lock.lock()
        defer { lock.unlock() }
        let current = activeActivity
        activeActivity = nil
        return current
    }
}
#else
public final class DownloadActivityController: @unchecked Sendable {
    public static let shared = DownloadActivityController()
    private init() {}
    public func startActivity(mangaTitle: String, chapterName: String, totalPages: Int, remainingCount: Int) {}
    public func updateProgress(mangaTitle: String, chapterName: String, downloadedPages: Int, totalPages: Int, remainingCount: Int) {}
    public func endActivity() {}
}
#endif
