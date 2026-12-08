import Foundation
import CryptoKit
import YomiCore
import YomiDatabase

/// Coordinates cross-device synchronization between iPhone and iPad using iCloud NSUbiquitousKeyValueStore.
public final class CloudSyncCoordinator: @unchecked Sendable {
    public static let shared = CloudSyncCoordinator()

    private let store = NSUbiquitousKeyValueStore.default
    private let chapterRepo: ChapterRepository
    private let observerLock = NSLock()
    private var observerToken: NSObjectProtocol?

    public init(chapterRepo: ChapterRepository = ChapterRepository()) {
        self.chapterRepo = chapterRepo
    }

    deinit {
        observerLock.lock()
        let token = observerToken
        observerToken = nil
        observerLock.unlock()
        if let token {
            NotificationCenter.default.removeObserver(token)
        }
    }

    /// Starts observing remote iCloud changes (idempotent).
    public func startObserving() {
        observerLock.lock()
        defer { observerLock.unlock() }
        guard observerToken == nil else {
            store.synchronize()
            return
        }

        observerToken = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: store,
            queue: .main
        ) { [weak self] notification in
            self?.handleRemoteChange(notification)
        }
        store.synchronize()
    }

    /// Generates a deterministic key strictly under iCloud KVS's 64-byte key length limit.
    public static func storageKey(mangaUrl: String, chapterUrl: String) -> String {
        let digest = SHA256.hash(data: Data("\(mangaUrl)|\(chapterUrl)".utf8))
        let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        return "p_\(hex)"
    }

    /// Records chapter reading progress to iCloud.
    public func recordProgress(mangaUrl: String, chapterUrl: String, page: Int, isRead: Bool) {
        let key = Self.storageKey(mangaUrl: mangaUrl, chapterUrl: chapterUrl)
        let payload: [String: Any] = [
            "mangaUrl": mangaUrl,
            "chapterUrl": chapterUrl,
            "page": page,
            "read": isRead,
            "timestamp": Date().timeIntervalSince1970
        ]
        store.set(payload, forKey: key)
        store.synchronize()
    }

    private func handleRemoteChange(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let reason = userInfo[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int,
              reason == NSUbiquitousKeyValueStoreServerChange || reason == NSUbiquitousKeyValueStoreInitialSyncChange,
              let changedKeys = userInfo[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] else {
            return
        }

        // Snapshot Sendable tuples before crossing into async DB work.
        var updates: [(chapterUrl: String, page: Int, isRead: Bool)] = []
        for key in changedKeys where key.hasPrefix("p_") || key.hasPrefix("prog_") {
            guard let dict = store.dictionary(forKey: key),
                  let chapterUrl = dict["chapterUrl"] as? String,
                  !chapterUrl.isEmpty,
                  let page = dict["page"] as? Int,
                  let isRead = dict["read"] as? Bool else {
                continue
            }
            updates.append((chapterUrl: chapterUrl, page: page, isRead: isRead))
        }

        guard !updates.isEmpty else { return }
        let repo = chapterRepo
        Task {
            for item in updates {
                _ = try? await repo.mergeRemoteProgress(
                    chapterUrl: item.chapterUrl,
                    lastPageRead: item.page,
                    isRead: item.isRead
                )
            }
        }
    }
}
