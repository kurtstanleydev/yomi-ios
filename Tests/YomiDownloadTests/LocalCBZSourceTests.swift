import XCTest
@testable import YomiDownload
@testable import YomiCore

private final class FlakyTestSource: SourceProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var attemptsByPage: [Int: Int] = [:]
    let failFirstAttempt: Bool
    let pageCount: Int
    let delayNanoseconds: UInt64

    init(pageCount: Int = 2, failFirstAttempt: Bool = false, delayNanoseconds: UInt64 = 0) {
        self.pageCount = pageCount
        self.failFirstAttempt = failFirstAttempt
        self.delayNanoseconds = delayNanoseconds
    }

    var manifest: SourceManifest {
        SourceManifest(id: 9999, name: "TestSource", baseUrl: "https://example.com")
    }

    func getPopularManga(page: Int) async throws -> MangaPageResult { MangaPageResult(mangas: [], hasNextPage: false) }
    func getLatestUpdates(page: Int) async throws -> MangaPageResult { MangaPageResult(mangas: [], hasNextPage: false) }
    func searchManga(query: String, filters: [Filter], page: Int) async throws -> MangaPageResult { MangaPageResult(mangas: [], hasNextPage: false) }
    func getMangaDetails(manga: Manga) async throws -> Manga { manga }
    func getChapterList(manga: Manga) async throws -> [Chapter] { [] }

    func getPageList(chapter: Chapter) async throws -> [ReaderPage] {
        (0..<pageCount).map { ReaderPage(index: $0, url: "https://example.com/p\($0).jpg") }
    }

    private func nextAttempt(for pageIndex: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let next = (attemptsByPage[pageIndex] ?? 0) + 1
        attemptsByPage[pageIndex] = next
        return next
    }

    func getImageData(page: ReaderPage) async throws -> Data {
        if delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }
        let attempt = nextAttempt(for: page.index)
        if failFirstAttempt && attempt == 1 {
            throw YomiError.httpError(statusCode: 503, body: nil)
        }
        // Valid PNG magic header + payload bytes
        var data = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D])
        data.append(Data("page-\(page.index)".utf8))
        return data
    }
}

final class LocalCBZSourceTests: XCTestCase {

    private func makeTempArchiveURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("yomi-cbz-test-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("chapter.cbz")
    }

    func testReadCBZPagesExposesArchiveEntriesInsteadOfWholeArchive() throws {
        let archiveURL = makeTempArchiveURL()
        try FileManager.default.createDirectory(at: archiveURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: archiveURL.deletingLastPathComponent()) }

        let pageBytes: [Data] = [Data("page-one".utf8), Data("page-two".utf8), Data("page-three".utf8)]
        let chapter = Chapter(mangaId: 1, url: "/chapter/1", name: "Chapter 1")
        let manga = Manga(sourceId: 1, url: "/manga/1", title: "Test Manga")

        try CBZArchiver.createCBZ(at: archiveURL, manga: manga, chapter: chapter, pageDataList: pageBytes)

        let pages = try CBZArchiver.readCBZPages(from: archiveURL)
        XCTAssertEqual(pages.count, pageBytes.count)

        // Previously localPath pointed at the .cbz itself, so the reader loaded the whole
        // archive into memory per page (out-of-memory crash) and never decoded an image.
        for page in pages {
            XCTAssertNil(page.localPath, "CBZ pages must not be treated as standalone image files")
            XCTAssertNotNil(page.archiveEntry)
            XCTAssertTrue(page.url.contains("#"), "CBZ page URLs should reference their archive entry")
        }
    }

    func testIncrementalCBZWriterProducesReadableArchive() async throws {
        let archiveURL = makeTempArchiveURL()
        try FileManager.default.createDirectory(at: archiveURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: archiveURL.deletingLastPathComponent()) }

        let chapter = Chapter(mangaId: 1, url: "/chapter/incremental", name: "Chapter Incremental")
        let manga = Manga(sourceId: 1, url: "/manga/incremental", title: "Incremental Manga")
        let pageBytes = [Data("first".utf8), Data("second".utf8)]

        let writer = try CBZWriter(destinationURL: archiveURL, manga: manga, chapter: chapter)
        for bytes in pageBytes {
            try writer.appendImageData(bytes)
        }
        try writer.finish()

        let source = try LocalCBZSource(archiveURL: archiveURL)
        XCTAssertEqual(source.pages.count, pageBytes.count)
        let firstPage = try XCTUnwrap(source.pages.first)
        let data = try await source.getImageData(page: firstPage)
        XCTAssertEqual(data, pageBytes[0])
    }

    func testLocalCBZSourceExtractsExactPageData() async throws {
        let archiveURL = makeTempArchiveURL()
        try FileManager.default.createDirectory(at: archiveURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: archiveURL.deletingLastPathComponent()) }

        let pageBytes: [Data] = [Data(repeating: 0x41, count: 2048), Data(repeating: 0x42, count: 4096)]
        let chapter = Chapter(mangaId: 1, url: "/chapter/2", name: "Chapter 2")
        let manga = Manga(sourceId: 1, url: "/manga/2", title: "Test Manga 2")

        try CBZArchiver.createCBZ(at: archiveURL, manga: manga, chapter: chapter, pageDataList: pageBytes)

        let source = try LocalCBZSource(archiveURL: archiveURL)
        XCTAssertEqual(source.pages.count, 2)

        let firstPage = try XCTUnwrap(source.pages.first)
        let data = try await source.getImageData(page: firstPage)
        XCTAssertEqual(data, pageBytes[0])
        XCTAssertLessThan(data.count, 16 * 1024, "Only the single entry should be extracted")
    }

    func testDetectImageExtensionAndXMLUnescaping() {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D])
        let webp = Data([0x52, 0x49, 0x46, 0x46, 0x12, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50])
        let gif = Data([0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00])
        let fallback = Data("unknown-bytes".utf8)

        XCTAssertEqual(CBZArchiver.detectImageExtension(for: png), "png")
        XCTAssertEqual(CBZArchiver.detectImageExtension(for: webp), "webp")
        XCTAssertEqual(CBZArchiver.detectImageExtension(for: gif), "gif")
        XCTAssertEqual(CBZArchiver.detectImageExtension(for: fallback), "jpg")

        let xml = "<ComicInfo><Series>D&amp;D &lt;Legends&gt; &quot;One&quot;</Series></ComicInfo>"
        XCTAssertEqual(LocalComicImporter.extractXMLTag(from: xml, tag: "Series"), "D&D <Legends> \"One\"")
    }

    func testLocalComicImporterCleansUpInvalidArchive() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yomi-import-test-\(UUID().uuidString)", isDirectory: true)
        let storageDir = tempDir.appendingPathComponent("storage", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let badFile = tempDir.appendingPathComponent("corrupt.cbz")
        try Data("not a zip archive".utf8).write(to: badFile)

        XCTAssertThrowsError(try LocalComicImporter.importArchive(from: badFile, storageDirectory: storageDir))
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: storageDir.path)) ?? []
        XCTAssertTrue(leftovers.isEmpty, "Failed import must clean up copied archive from storage")
    }

    func testDownloadManagerRetriesTransientErrorsAndPrunesEmptyDirectories() async throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yomi-dl-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let manager = DownloadManager(downloadsRoot: rootDir, wifiOnly: false, initialUnmetered: true)
        let manga = Manga(id: 77, sourceId: 9999, url: "/m/77", title: "Retry Manga")
        let chapter = Chapter(id: 101, mangaId: 77, url: "/c/101", name: "Ch 1", chapterNumber: 1)
        let flakySource = FlakyTestSource(pageCount: 2, failFirstAttempt: true)

        manager.enqueue(manga: manga, chapters: [chapter], source: flakySource)

        // Wait up to 5s for retry + completion
        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline {
            if case .completed = manager.queue.first?.status {
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }

        XCTAssertTrue(manager.isChapterDownloaded(chapterId: 101, mangaId: 77))
        let cbzURL = try XCTUnwrap(manager.getDownloadedCBZURL(chapterId: 101, mangaId: 77))
        let pages = try CBZArchiver.readCBZPages(from: cbzURL)
        XCTAssertEqual(pages.count, 2)
        XCTAssertTrue(pages[0].archiveEntry?.hasSuffix(".png") == true)

        try manager.deleteDownloadedChapter(chapterId: 101, mangaId: 77)
        XCTAssertFalse(manager.isChapterDownloaded(chapterId: 101, mangaId: 77))
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootDir.appendingPathComponent("77").path))
    }

    func testDownloadManagerPauseStopsActiveJobAndResumeCompletesIt() async throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("yomi-dl-pause-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let manager = DownloadManager(downloadsRoot: rootDir, wifiOnly: false, initialUnmetered: true)
        let manga = Manga(id: 88, sourceId: 9999, url: "/m/88", title: "Pause Manga")
        let chapter = Chapter(id: 202, mangaId: 88, url: "/c/202", name: "Ch 1", chapterNumber: 1)
        let slowSource = FlakyTestSource(pageCount: 4, failFirstAttempt: false, delayNanoseconds: 250_000_000)

        manager.enqueue(manga: manga, chapters: [chapter], source: slowSource)
        let jobId = try XCTUnwrap(manager.queue.first?.id)

        try await Task.sleep(nanoseconds: 100_000_000)
        manager.pause(jobId: jobId)

        // Allow cancellation to settle and confirm status stays .paused (not .failed)
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(manager.queue.first?.status, .paused)
        XCTAssertFalse(manager.isChapterDownloaded(chapterId: 202, mangaId: 88))

        // Resume and verify completion
        manager.resume(jobId: jobId)
        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline {
            if case .completed = manager.queue.first?.status {
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertTrue(manager.isChapterDownloaded(chapterId: 202, mangaId: 88))
    }
}
