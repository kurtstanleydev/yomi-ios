import Foundation
import YomiCore
import YomiDatabase
import YomiDownload
import YomiExtensions
import YomiSync

/// Pure helper routines extracted from `ReaderContainerView` to keep the container slim (<380L).
enum ReaderSessionHelper {
    /// Normalizes legacy MangaKakalot chapter URLs stored in older local databases.
    static func canonicalizedChapter(_ chapter: Chapter) -> Chapter {
        var copy = chapter
        if copy.url.contains("mangakakalot") || copy.url.contains("mangakakalove") {
            copy.url = copy.url
                .replacingOccurrences(of: "://www.mangakakalot.com", with: "://www.mangakakalove.com")
                .replacingOccurrences(of: "://mangakakalot.com", with: "://www.mangakakalove.com")
                .replacingOccurrences(of: "://www.mangakakalot.gg", with: "://www.mangakakalove.com")
                .replacingOccurrences(of: "://mangakakalot.gg", with: "://www.mangakakalove.com")
            if copy.url.contains("mangakakalove.com/chapter/") {
                copy.url = copy.url.replacingOccurrences(
                    of: "mangakakalove.com/chapter/",
                    with: "mangakakalove.com/manga/"
                )
            }
        }
        return copy
    }

    /// Resolves a local `.cbz` archive either from on-device comic imports or offline downloads.
    static func resolveLocalCBZURL(
        manga: Manga,
        chapter: Chapter,
        downloadManager: DownloadManager = .shared
    ) -> URL? {
        if manga.sourceId == LocalComicImporter.localSourceId,
           FileManager.default.fileExists(atPath: chapter.url) {
            return URL(fileURLWithPath: chapter.url)
        }
        if let chId = chapter.id, let mId = manga.id,
           let cbzURL = downloadManager.getDownloadedCBZURL(chapterId: chId, mangaId: mId),
           FileManager.default.fileExists(atPath: cbzURL.path) {
            return cbzURL
        }
        return nil
    }

    /// Computes the starting page index. Re-opening a completed chapter starts at page 0;
    /// in-progress chapters resume where the reader left off.
    static func initialPageIndex(for chapter: Chapter, pageCount: Int) -> Int {
        guard pageCount > 0 else { return 0 }
        if chapter.read && chapter.lastPageRead >= pageCount - 1 {
            return 0
        }
        return max(0, min(chapter.lastPageRead, pageCount - 1))
    }

    /// Pushes completed chapter progress to the linked AniList entry without blocking the reader.
    static func syncAniListIfLinked(
        mangaId: Int64,
        chapterNumber: Float,
        trackRepo: TrackRepository
    ) async {
        guard AniListClient.shared.isLoggedIn,
              chapterNumber.isFinite,
              let track = try? await trackRepo.getTrack(
                  mangaId: mangaId,
                  syncId: TrackerServiceType.aniList.rawValue
              ) else {
            return
        }

        let progress = max(track.lastChapterRead, chapterNumber)
        do {
            try await AniListClient.shared.updateProgress(
                mediaId: track.remoteId,
                chapterProgress: Int(progress),
                status: track.status,
                score: track.score
            )
            var updated = track
            updated.lastChapterRead = progress
            _ = try? await trackRepo.upsertTrack(updated)
        } catch {
            print("[Reader] AniList progress sync failed: \(error)")
        }
    }

    struct MigrationOutcome: Sendable {
        let migratedManga: Manga
        let source: MangaPillSource
        let chapters: [Chapter]
        let targetChapter: Chapter
    }

    /// Migrates a MangaDex title with external/missing chapters onto MangaPill and selects
    /// the closest matching chapter (or lowest unread chapter).
    static func migrateToMangaPill(
        manga: Manga,
        currentChapter: Chapter,
        chapterRepo: ChapterRepository
    ) async throws -> MigrationOutcome? {
        let pillSource = MangaPillSource()
        let results = try await pillSource.searchManga(query: manga.title, filters: [], page: 1)
        let normalizedTitle = manga.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let exactMatch = results.mangas.first {
            $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedTitle
        }

        guard let target = exactMatch ?? results.mangas.first else { return nil }
        let tool = SourceMigrationTool(mangaRepo: MangaRepository(), chapterRepo: chapterRepo)
        _ = try await tool.migrate(manga: manga, toTarget: target, targetSource: pillSource)

        guard let mangaId = manga.id,
              let newChapters = try? await chapterRepo.getChapters(forMangaId: mangaId),
              !newChapters.isEmpty else {
            return nil
        }

        // Chapters are stored descending; prefer matching chapter number, then lowest unread.
        let matched = currentChapter.chapterNumber >= 0
            ? newChapters.first(where: { $0.chapterNumber == currentChapter.chapterNumber })
            : nil
        let targetChapter = matched
            ?? newChapters.last(where: { !$0.read })
            ?? newChapters.last!

        var migrated = target
        migrated.id = manga.id
        return MigrationOutcome(
            migratedManga: migrated,
            source: pillSource,
            chapters: newChapters,
            targetChapter: targetChapter
        )
    }
}
