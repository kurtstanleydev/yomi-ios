import XCTest
import JavaScriptCore
@testable import YomiCore
@testable import YomiExtensions

final class MultiEngineScraperTests: XCTestCase {

    func testScraperScriptGeneratorArchetypeSelection() {
        let repoManager = RepoManager.shared

        // 1. MangaKakalot (including Keiyoushi mangagoku mirror)
        let mkPkg = RemoteExtensionPackage(
            id: 1, name: "MangaKakalot", lang: "en", baseUrl: "https://www.mangagoku.com", scriptUrl: ""
        )
        let mkScript = repoManager.generateScraperScript(for: mkPkg)
        XCTAssertTrue(mkScript.contains("mangakakalove.com"))
        XCTAssertTrue(mkScript.contains(ScraperScriptGenerator.generatedMarker))

        // 2. Asura Scans (canonicalizes asuracomic.net -> asurascans.com)
        let asuraPkg = RemoteExtensionPackage(
            id: 2, name: "Asura Scans", lang: "en", baseUrl: "https://asuracomic.net", scriptUrl: "", packageName: "eu.kanade.tachiyomi.extension.en.asurascans"
        )
        let asuraScript = repoManager.generateScraperScript(for: asuraPkg)
        XCTAssertTrue(asuraScript.contains("https://asurascans.com"))
        XCTAssertTrue(asuraScript.contains("a[href*='/comics/']"))

        // 3. Flame Comics
        let flamePkg = RemoteExtensionPackage(
            id: 3, name: "Flame Comics", lang: "en", baseUrl: "https://flamecomics.xyz", scriptUrl: "", packageName: "eu.kanade.tachiyomi.extension.en.flamecomics"
        )
        let flameScript = repoManager.generateScraperScript(for: flamePkg)
        XCTAssertTrue(flameScript.contains("a[href*='/series/']"))

        // 4. Universal Fallback
        let otherPkg = RemoteExtensionPackage(
            id: 4, name: "Custom Manga", lang: "en", baseUrl: "https://example.com", scriptUrl: ""
        )
        let otherScript = repoManager.generateScraperScript(for: otherPkg)
        XCTAssertTrue(otherScript.contains("BASE_URL = \"https://example.com\""))
    }

    func testMadaraScraperParsingAndAsuraSSRPages() {
        guard let context = JSContext() else {
            XCTFail("Failed to create JSContext")
            return
        }
        HTMLBridge.inject(into: context)

        let asuraPkg = RemoteExtensionPackage(
            id: 2, name: "Asura Scans", lang: "en", baseUrl: "https://asurascans.com", scriptUrl: ""
        )
        let script = RepoManager.shared.generateScraperScript(for: asuraPkg)
        context.evaluateScript(script)

        let html = """
        <div class="page-item-detail">
            <a href="https://asurascans.com/comics/solo-leveling" title="Solo Leveling">
                <img src="https://cdn.asurascans.com/covers/solo.webp" alt="Solo Leveling">
            </a>
            <div class="post-title">
                <h3><a href="https://asurascans.com/comics/solo-leveling">Solo Leveling</a></h3>
            </div>
        </div>
        """
        context.setObject(html, forKeyedSubscript: "__asuraHtml" as NSString)
        let result = context.evaluateScript("Extension.parseMangaList(__asuraHtml)")
        guard let dict = result?.toDictionary() as? [String: Any],
              let mangas = dict["mangas"] as? [[String: Any]],
              let first = mangas.first else {
            XCTFail("Failed to parse Asura manga list")
            return
        }

        XCTAssertEqual(first["title"] as? String, "Solo Leveling")
        XCTAssertEqual(first["url"] as? String, "https://asurascans.com/comics/solo-leveling")
        XCTAssertEqual(first["thumbnailUrl"] as? String, "https://cdn.asurascans.com/covers/solo.webp")

        // Real Asura Astro SSR JSON fixture with HTML-encoded &quot; quotes and cover image
        let asuraChapterHtml = """
        <astro-island props="{&quot;cover&quot;:[0,&quot;https://cdn.asurascans.com/asura-images/covers/man-of-the-aftermath.7eb538.webp&quot;],&quot;pages&quot;:[1,[[0,{&quot;url&quot;:[0,&quot;https://cdn.asurascans.com/asura-images/chapters/man-of-the-aftermath/1/d8eddc.webp?v=1796489036&quot;]}],[0,{&quot;url&quot;:[0,&quot;https://cdn.asurascans.com/asura-images/chapters/man-of-the-aftermath/1/d02016.webp?v=1796489036&quot;]}]]]}"></astro-island>
        """
        context.setObject(asuraChapterHtml, forKeyedSubscript: "__asuraChapterHtml" as NSString)
        let pages = context.evaluateScript("Extension.parsePageUrls(__asuraChapterHtml)")?.toArray() as? [String] ?? []
        XCTAssertEqual(pages.count, 2, "Must extract individual page URLs without concatenating across &quot; and exclude cover")
        XCTAssertEqual(pages.first, "https://cdn.asurascans.com/asura-images/chapters/man-of-the-aftermath/1/d8eddc.webp?v=1796489036")
        XCTAssertEqual(pages.last, "https://cdn.asurascans.com/asura-images/chapters/man-of-the-aftermath/1/d02016.webp?v=1796489036")
    }

    func testMangaKakaloveDetailsLiveFixtureParsing() {
        guard let context = JSContext() else {
            XCTFail("Failed to create JSContext")
            return
        }
        HTMLBridge.inject(into: context)

        let pkg = RemoteExtensionPackage(
            id: 1, name: "MangaKakalot", lang: "en", baseUrl: "https://www.mangakakalove.com", scriptUrl: ""
        )
        context.evaluateScript(RepoManager.shared.generateScraperScript(for: pkg))

        let detailHtml = """
        <div class="manga-info-pic">
            <img src="https://img-r1.2xstorage.com/thumb/love-algebra.webp" alt="Love Algebra">
        </div>
        <ul class="manga-info-text">
            <li><h1>Love Algebra</h1></li>
            <li>Author(s) : Euaeng</li>
            <li>Status : Ongoing</li>
            <li>Genres : <a href="/genre/romance">Romance</a>, <a href="/genre/drama">Drama</a></li>
        </ul>
        <div id="contentBox">
            <h2><p>Love Algebra summary: </p></h2>
            I ran into my first love from high school by chance.
        </div>
        """
        context.setObject(detailHtml, forKeyedSubscript: "__mkDetail" as NSString)
        guard let dict = context.evaluateScript("Extension.parseMangaDetails(__mkDetail)")?.toDictionary() as? [String: Any] else {
            XCTFail("Failed to parse MangaKakalove details")
            return
        }
        XCTAssertEqual(dict["title"] as? String, "Love Algebra")
        XCTAssertEqual(dict["author"] as? String, "Euaeng")
        XCTAssertEqual(dict["thumbnailUrl"] as? String, "https://img-r1.2xstorage.com/thumb/love-algebra.webp")
        XCTAssertEqual(dict["description"] as? String, "I ran into my first love from high school by chance.")
        XCTAssertEqual(dict["genres"] as? [String], ["Romance", "Drama"])
        XCTAssertEqual(dict["status"] as? Int, 1)
    }

    func testUniversalScraperParsing() {
        guard let context = JSContext() else {
            XCTFail("Failed to create JSContext")
            return
        }
        HTMLBridge.inject(into: context)

        let pkg = RemoteExtensionPackage(
            id: 5, name: "Generic Manga", lang: "en", baseUrl: "https://genericmanga.com", scriptUrl: ""
        )
        context.evaluateScript(RepoManager.shared.generateScraperScript(for: pkg))

        let html = """
        <div class="grid">
            <div class="card">
                <a href="/manga/one-punch-man">
                    <img data-src="https://genericmanga.com/opm.jpg" alt="One Punch Man">
                    <h3 class="title">One Punch Man</h3>
                </a>
            </div>
        </div>
        """
        context.setObject(html, forKeyedSubscript: "__genHtml" as NSString)
        let result = context.evaluateScript("Extension.parseMangaList(__genHtml)")
        guard let dict = result?.toDictionary() as? [String: Any],
              let mangas = dict["mangas"] as? [[String: Any]],
              let first = mangas.first else {
            XCTFail("Failed to parse generic manga list")
            return
        }

        XCTAssertEqual(first["title"] as? String, "One Punch Man")
        XCTAssertEqual(first["url"] as? String, "https://genericmanga.com/manga/one-punch-man")
        XCTAssertEqual(first["thumbnailUrl"] as? String, "https://genericmanga.com/opm.jpg")
    }

    func testMangaKatanaArchetypeDetailsAndChapterIsolation() {
        let katanaPkg = RemoteExtensionPackage(
            id: 10, name: "MangaKatana", lang: "en", baseUrl: "https://mangakatana.com", scriptUrl: ""
        )
        let script = RepoManager.shared.generateScraperScript(for: katanaPkg)
        XCTAssertTrue(script.contains("mangakatana.com"))
        XCTAssertTrue(script.contains("thzq"))

        guard let context = JSContext() else {
            XCTFail("Failed to create JSContext")
            return
        }
        HTMLBridge.inject(into: context)
        context.evaluateScript(script)

        // Test Manga List
        let listHtml = """
        <div id="book_list">
            <div class="item">
                <div class="wrap_img">
                    <a href="https://mangakatana.com/manga/batsu-hare.26489">
                        <img src="https://mangakatana.com/imgs/cover/batsu.webp" alt="[Cover]">
                    </a>
                </div>
                <h3 class="title">
                    <a href="https://mangakatana.com/manga/batsu-hare.26489">Batsu-Hare</a>
                </h3>
            </div>
        </div>
        """
        context.setObject(listHtml, forKeyedSubscript: "__katanaListHtml" as NSString)
        guard let listDict = context.evaluateScript("Extension.parseMangaList(__katanaListHtml)")?.toDictionary() as? [String: Any],
              let mangas = listDict["mangas"] as? [[String: Any]],
              let firstManga = mangas.first else {
            XCTFail("Failed to parse MangaKatana manga list")
            return
        }
        XCTAssertEqual(firstManga["title"] as? String, "Batsu-Hare")
        XCTAssertEqual(firstManga["url"] as? String, "https://mangakatana.com/manga/batsu-hare.26489")
        XCTAssertEqual(firstManga["thumbnailUrl"] as? String, "https://mangakatana.com/imgs/cover/batsu.webp")

        // Test Details + Chapter list isolation (sidebar related manga must be excluded)
        let detailHtml = """
        <div class="cover"><img src="https://mangakatana.com/imgs/cover/naruto.webp"></div>
        <h1 class="heading">Naruto</h1>
        <a class="author" href="https://mangakatana.com/author/kishimoto">Kishimoto Masashi</a>
        <div class="genres"><a href="/genre/action">Action</a><a href="/genre/adventure">Adventure</a></div>
        <div class="value status">Completed</div>
        <div class="summary"><div class="label">Description</div><p>Twelve years ago, the Nine-Tailed Fox attacked.</p></div>
        <div class="sidebar"><a href="https://mangakatana.com/manga/boruto.2533/c2">Chapter 2</a></div>
        <div class="chapters">
            <table><tr><td class="chapter"><a href="https://mangakatana.com/manga/naruto.1205/c700">Chapter 700</a></td></tr>
            <tr><td class="chapter"><a href="https://mangakatana.com/manga/naruto.1205/c699">Chapter 699</a></td></tr></table>
        </div>
        """
        context.setObject(detailHtml, forKeyedSubscript: "__katanaDetailHtml" as NSString)
        let details = context.evaluateScript("Extension.parseMangaDetails(__katanaDetailHtml)")?.toDictionary() as? [String: Any]
        XCTAssertEqual(details?["title"] as? String, "Naruto")
        XCTAssertEqual(details?["author"] as? String, "Kishimoto Masashi")
        XCTAssertEqual(details?["genres"] as? [String], ["Action", "Adventure"])
        XCTAssertEqual(details?["status"] as? Int, 2)
        XCTAssertEqual(details?["description"] as? String, "Twelve years ago, the Nine-Tailed Fox attacked.")

        let chapters = context.evaluateScript("Extension.parseChapterList(__katanaDetailHtml, 'https://mangakatana.com/manga/naruto.1205')")?.toArray() as? [[String: Any]] ?? []
        XCTAssertEqual(chapters.count, 2, "Sidebar related chapters must be excluded")
        XCTAssertEqual(chapters.first?["url"] as? String, "https://mangakatana.com/manga/naruto.1205/c700")
        XCTAssertEqual(chapters.last?["url"] as? String, "https://mangakatana.com/manga/naruto.1205/c699")
    }
}
