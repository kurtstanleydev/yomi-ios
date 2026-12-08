import Foundation
import YomiCore
import YomiDatabase

public struct MigrationResult: Sendable {
    public let mangaTitle: String
    public let oldSourceId: Int64
    public let newSourceId: Int64
    public let migratedChaptersCount: Int
    public let preservedReadCount: Int

    public init(
        mangaTitle: String,
        oldSourceId: Int64,
        newSourceId: Int64,
        migratedChaptersCount: Int,
        preservedReadCount: Int
    ) {
        self.mangaTitle = mangaTitle
        self.oldSourceId = oldSourceId
        self.newSourceId = newSourceId
        self.migratedChaptersCount = migratedChaptersCount
        self.preservedReadCount = preservedReadCount
    }
}

/// Smart migration engine transferring manga entries to alternative sources while preserving read history.
public final class SourceMigrationTool: Sendable {
    private let mangaRepo: MangaRepository
    private let chapterRepo: ChapterRepository

    public init(
        mangaRepo: MangaRepository = MangaRepository(),
        chapterRepo: ChapterRepository = ChapterRepository()
    ) {
        self.mangaRepo = mangaRepo
        self.chapterRepo = chapterRepo
    }

    /// Migrates a manga to a new target manga found on an alternative source.
    public func migrate(
        manga: Manga,
        toTarget targetManga: Manga,
        targetSource: any SourceProtocol
    ) async throws -> MigrationResult {
        guard let mangaId = manga.id else {
            throw YomiError.storageError("Original manga has no database primary key")
        }

        // 1. Fetch current chapters to preserve read progress
        let oldChapters = try await chapterRepo.getChapters(forMangaId: mangaId)
        var oldByNumber: [Float: Chapter] = [:]
        var oldByName: [String: Chapter] = [:]
        for ch in oldChapters {
            if ch.chapterNumber >= 0 {
                if let existing = oldByNumber[ch.chapterNumber] {
                    if ch.read && !existing.read { oldByNumber[ch.chapterNumber] = ch }
                } else {
                    oldByNumber[ch.chapterNumber] = ch
                }
            }
            let normalizedName = ch.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !normalizedName.isEmpty && oldByName[normalizedName] == nil {
                oldByName[normalizedName] = ch
            }
        }

        // 2. Fetch fresh chapter list from the new source
        let newChapters = try await targetSource.getChapterList(manga: targetManga)

        // 3. Reconcile read status, bookmarking, and page progress
        var reconciledChapters: [Chapter] = []
        var preservedRead = 0

        for fresh in newChapters {
            var updated = fresh
            updated.mangaId = mangaId

            let matchedOld: Chapter?
            if fresh.chapterNumber >= 0, let byNum = oldByNumber[fresh.chapterNumber] {
                matchedOld = byNum
            } else {
                let normalizedName = fresh.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                matchedOld = oldByName[normalizedName]
            }

            if let old = matchedOld {
                updated.read = old.read
                updated.bookmark = old.bookmark
                updated.lastPageRead = old.lastPageRead
                if old.read { preservedRead += 1 }
            }
            reconciledChapters.append(updated)
        }

        // 4. Update Manga entity with new sourceId and url (preserving primary key & library state)
        var updatedManga = manga
        updatedManga.sourceId = targetSource.manifest.id
        updatedManga.url = targetManga.url
        if let newThumb = targetManga.thumbnailUrl, !newThumb.isEmpty {
            updatedManga.thumbnailUrl = newThumb
        }

        try await mangaRepo.upsert(updatedManga)

        // 5. Atomically replace old source chapters so no stale duplicate chapters remain
        _ = try await chapterRepo.replaceChapters(reconciledChapters, forMangaId: mangaId)

        return MigrationResult(
            mangaTitle: manga.title,
            oldSourceId: manga.sourceId,
            newSourceId: targetSource.manifest.id,
            migratedChaptersCount: reconciledChapters.count,
            preservedReadCount: preservedRead
        )
    }
}
