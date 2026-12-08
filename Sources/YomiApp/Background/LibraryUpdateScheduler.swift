import Foundation
#if os(iOS)
import BackgroundTasks
#endif
import UserNotifications
import YomiCore
import YomiDatabase
import YomiDownload
import YomiExtensions

/// Orchestrates periodic background library updates and chapter release notifications.
public final class LibraryUpdateScheduler: @unchecked Sendable {
    public static let shared = LibraryUpdateScheduler()
    public static let taskIdentifier = "com.yomiapp.reader.libraryupdate"

    private let mangaRepo = MangaRepository()
    private let chapterRepo = ChapterRepository()
    private let extensionManager = ExtensionManager.shared
    private let downloadManager = DownloadManager.shared

    private init() {}

    /// Registers the background task identifier with iOS BGTaskScheduler.
    public func registerBackgroundTask() {
        #if os(iOS)
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: nil) { task in
            guard let appRefreshTask = task as? BGAppRefreshTask else { return }
            self.handleAppRefresh(task: appRefreshTask)
        }
        #endif
    }

    /// Schedules the next background library refresh (typically after 6 hours).
    public func scheduleNextLibraryRefresh() {
        #if os(iOS)
        let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 6 * 3600)

        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            print("[LibraryUpdateScheduler] Failed to submit background refresh: \(error)")
        }
        #endif
    }

    #if os(iOS)
    private func handleAppRefresh(task: BGAppRefreshTask) {
        scheduleNextLibraryRefresh()

        let updateTask = Task {
            let success = await executeLibraryUpdate()
            task.setTaskCompleted(success: success && !Task.isCancelled)
        }

        task.expirationHandler = {
            updateTask.cancel()
        }
    }
    #endif

    private func executeLibraryUpdate() async -> Bool {
        do {
            let libraryMangas = try await mangaRepo.getLibraryMangas()
            let autoDownload = UserDefaults.standard.bool(forKey: "yomi.download.autoNext")
                || UserDefaults.standard.bool(forKey: "yomi_auto_download_new_chapters")

            for manga in libraryMangas {
                guard !Task.isCancelled else { return false }
                guard let mangaId = manga.id,
                      let src = extensionManager.getSource(id: manga.sourceId) else { continue }

                do {
                    let existingChapters = try await chapterRepo.getChapters(forMangaId: mangaId)
                    let existingUrls = Set(existingChapters.map(\.url))

                    let freshChapters = try await src.getChapterList(manga: manga)
                    guard !Task.isCancelled else { return false }

                    let newlyDiscoveredUrls = Set(freshChapters.map(\.url)).subtracting(existingUrls)
                    guard !newlyDiscoveredUrls.isEmpty else { continue }

                    // Persist first so synced chapters carry database primary keys required by DownloadManager.
                    let syncedChapters = try await chapterRepo.syncChapters(freshChapters, forMangaId: mangaId)
                    let persistedNewChapters = syncedChapters.filter { newlyDiscoveredUrls.contains($0.url) }

                    if let newest = persistedNewChapters.first {
                        sendNewChapterNotification(mangaTitle: manga.title, chapterTitle: newest.displayTitle)
                    }

                    if autoDownload && !persistedNewChapters.isEmpty {
                        downloadManager.enqueue(manga: manga, chapters: persistedNewChapters, source: src)
                    }
                } catch {
                    // Isolate single-source errors so remaining library titles still update.
                    print("[LibraryUpdateScheduler] Failed to refresh \(manga.title): \(error)")
                }
            }

            return true
        } catch {
            print("[LibraryUpdateScheduler] Error loading library for update: \(error)")
            return false
        }
    }

    private func sendNewChapterNotification(mangaTitle: String, chapterTitle: String) {
        let content = UNMutableNotificationContent()
        content.title = "New Chapter: \(mangaTitle)"
        content.body = chapterTitle
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )

        UNUserNotificationCenter.current().add(request)
    }
}
