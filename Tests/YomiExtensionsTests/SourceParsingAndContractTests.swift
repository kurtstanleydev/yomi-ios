import XCTest
import JavaScriptCore
@testable import YomiCore
@testable import YomiExtensions

final class SourceParsingAndContractTests: XCTestCase {

    func testCryptoBridgeMD5MatchesStandardHexDigest() {
        guard let context = JSContext() else {
            XCTFail("Failed to create JSContext")
            return
        }
        CryptoBridge.inject(into: context)

        // Verify standard RFC 1321 + app string MD5 digests
        let yomiMd5 = context.evaluateScript("__yomi_md5('yomi')")?.toString()
        XCTAssertEqual(yomiMd5, "d855dee332563a7a677f43c524951c20")

        let abcMd5 = context.evaluateScript("__yomi_md5('abc')")?.toString()
        XCTAssertEqual(abcMd5, "900150983cd24fb0d6963f7d28e17f72")
    }

    func testNetworkBridgeDefaultRefererAndCanonicalization() throws {
        let pillImg = try XCTUnwrap(URL(string: "https://cdn.readdetectiveconan.com/file/mangapill/i/2.webp"))
        XCTAssertEqual(NetworkBridge.defaultReferer(for: pillImg), "https://mangapill.com/")

        let kakalotImg = try XCTUnwrap(URL(string: "https://img-r1.2xstorage.com/love-algebra/9/0.webp"))
        XCTAssertEqual(NetworkBridge.defaultReferer(for: kakalotImg), "https://www.mangakakalove.com/")

        let waitstImg = try XCTUnwrap(URL(string: "https://storage.waitst.com/ch1/0.jpg"))
        XCTAssertEqual(NetworkBridge.defaultReferer(for: waitstImg), "https://www.mangakakalove.com/")

        let katanaImg = try XCTUnwrap(URL(string: "https://i1.mangakatana.com/token/abc/0.jpg"))
        XCTAssertEqual(NetworkBridge.defaultReferer(for: katanaImg), "https://mangakatana.com/")

        let asuraImg = try XCTUnwrap(URL(string: "https://cdn.asurascans.com/asura-images/covers/test.webp"))
        XCTAssertEqual(NetworkBridge.defaultReferer(for: asuraImg), "https://asurascans.com/")

        let flameImg = try XCTUnwrap(URL(string: "https://cdn.flamecomics.xyz/uploads/images/series/2/001.jpg"))
        XCTAssertEqual(NetworkBridge.defaultReferer(for: flameImg), "https://flamecomics.xyz/")

        let dexImg = try XCTUnwrap(URL(string: "https://uploads.mangadex.org/covers/abc/file.jpg.512.jpg"))
        XCTAssertEqual(NetworkBridge.defaultReferer(for: dexImg), "https://mangadex.org/")

        let customImg = try XCTUnwrap(URL(string: "https://cdn.unknown.org/p1.jpg"))
        XCTAssertEqual(NetworkBridge.defaultReferer(for: customImg, fallbackBaseUrl: "https://customsite.org"), "https://customsite.org/")

        // Dead mirror canonicalization
        let deadKakalot = try XCTUnwrap(URL(string: "https://mangakakalot.com/chapter/naruto/chapter-1"))
        XCTAssertEqual(NetworkBridge.canonicalizeURL(deadKakalot).absoluteString, "https://www.mangakakalove.com/manga/naruto/chapter-1")

        let deadAsura = try XCTUnwrap(URL(string: "https://asuracomic.net/comics/solo"))
        XCTAssertEqual(NetworkBridge.canonicalizeURL(deadAsura).absoluteString, "https://asurascans.com/comics/solo")
    }

    func testGeneratedScriptDetectionPreservesCustomUserExtensions() {
        let pkg = RemoteExtensionPackage(
            id: 42, name: "MangaKatana", lang: "en", baseUrl: "https://mangakatana.com", scriptUrl: ""
        )
        let generated = ScraperScriptGenerator.generateScraperScript(for: pkg)
        XCTAssertTrue(ScraperScriptGenerator.isGeneratedScript(generated))

        // Custom user-authored JS extension must NOT be detected as generated or overwritten on reload
        let customScript = """
        const Extension = {
            getPopularManga: async function(page) {
                return { mangas: [], hasNextPage: false };
            }
        };
        """
        XCTAssertFalse(ScraperScriptGenerator.isGeneratedScript(customScript))
    }

    func testMangaDexParserPrefersEnglishAltTitleOverRomanizedPrimary() {
        // Real MangaDex payload for Solo Leveling: title has only `ko-ro`, English is in `altTitles`
        let attributes: [String: Any] = [
            "title": ["ko-ro": "Na Honjaman Level-Up"],
            "altTitles": [
                ["ja": "俺だけレベルアップな件"],
                ["en": "Solo Leveling"]
            ]
        ]
        XCTAssertEqual(MangaDexParser.resolveTitle(from: attributes), "Solo Leveling")

        let directEnglish: [String: Any] = [
            "title": ["en": "One Piece"],
            "altTitles": [["en": "OP"]]
        ]
        XCTAssertEqual(MangaDexParser.resolveTitle(from: directEnglish), "One Piece")
    }

    func testMangaPillLiveDetailAndPaginationParsing() throws {
        let source = MangaPillSource()
        let baseManga = Manga(sourceId: MangaPillSource.sourceId, url: "/manga/2/one-piece", title: "One Piece")

        let detailHtml = """
        <html><body>
            <h1>One Piece</h1>
            <figure><img data-src="https://cdn.readdetectiveconan.com/file/mangapill/i/2.webp" alt="One Piece"></figure>
            <p class="text-sm text--secondary">Gol D. Roger, a man referred to as the Pirate King.</p>
            <div><label class="text-secondary">Status</label><div>publishing</div></div>
            <div>
                <a href="/search?genre=Action">Action</a>
                <a href="/search?genre=Adventure">Adventure</a>
            </div>
        </body></html>
        """
        let details = try source.parseMangaDetails(html: detailHtml, existing: baseManga)
        XCTAssertEqual(details.title, "One Piece")
        XCTAssertEqual(details.status, .ongoing)
        XCTAssertEqual(details.genres, ["Action", "Adventure"])
        XCTAssertEqual(details.thumbnailUrl, "https://cdn.readdetectiveconan.com/file/mangapill/i/2.webp")

        let searchHtml = """
        <div class="grid">
            <div>
                <a href="/manga/1/berserk"><img data-src="https://cdn.readdetectiveconan.com/file/mangapill/i/1.webp"></a>
                <div class="font-black">Berserk</div>
            </div>
        </div>
        <a href="/search?type=manga&page=2">Next</a>
        """
        let paginated = try source.parseMangaListing(html: searchHtml, currentPage: 1, paginated: true)
        XCTAssertEqual(paginated.mangas.count, 1)
        XCTAssertTrue(paginated.hasNextPage, "Explicit page=2 Next link must set hasNextPage = true")

        let nonPaginated = try source.parseMangaListing(html: searchHtml, currentPage: 1, paginated: false)
        XCTAssertFalse(nonPaginated.hasNextPage, "Non-paginating endpoints like /chapters must return hasNextPage = false")
    }

    func testJSExtensionAsyncExecutionMarshalsSendableData() async throws {
        let manifest = SourceManifest(id: 77777, name: "AsyncTest", baseUrl: "https://example.com")
        let script = """
        const Extension = {
            getPopularManga: async function(page) {
                return {
                    mangas: [{ url: "/manga/1", title: "Test Title", thumbnailUrl: "https://example.com/1.jpg" }],
                    hasNextPage: page === 1
                };
            },
            getMangaDetails: async function(url) {
                return {
                    title: "Updated Title",
                    author: "Author Name",
                    description: "Clean summary",
                    genres: ["Action"],
                    status: 2
                };
            }
        };
        """
        let ext = JSExtension(manifest: manifest, scriptContent: script)
        let page1 = try await ext.getPopularManga(page: 1)
        XCTAssertEqual(page1.mangas.count, 1)
        XCTAssertEqual(page1.mangas.first?.title, "Test Title")
        XCTAssertTrue(page1.hasNextPage)

        let details = try await ext.getMangaDetails(manga: page1.mangas[0])
        XCTAssertEqual(details.title, "Updated Title")
        XCTAssertEqual(details.author, "Author Name")
        XCTAssertEqual(details.status, .completed)
        XCTAssertEqual(details.genres, ["Action"])
    }
}
