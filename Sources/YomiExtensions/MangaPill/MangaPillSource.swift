import Foundation
import SwiftSoup
import YomiCore

/// Native high-performance connector for MangaPill (fast, comprehensive mainstream manga catalog).
public final class MangaPillSource: SourceProtocol, Sendable {
    public static let sourceId: Int64 = 10002
    private let baseUrl = "https://mangapill.com"
    private let referer = "https://mangapill.com/"

    public var manifest: SourceManifest {
        SourceManifest(
            id: Self.sourceId,
            name: "MangaPill",
            lang: "en",
            baseUrl: baseUrl,
            iconUrl: "\(baseUrl)/favicon.ico",
            version: "1.2.0",
            isConfigurable: true,
            supportsLatest: true,
            isNsfw: false
        )
    }

    public func getFilters() -> [Filter] {
        [
            .select(
                id: "type",
                name: "Type",
                values: ["All", "Manga", "Manhwa / Manhua", "Novel", "One-Shot", "Doujinshi", "Oel"],
                selectedIndex: 0
            ),
            .select(
                id: "status",
                name: "Status",
                values: ["All", "Publishing", "Finished", "On Hiatus", "Discontinued"],
                selectedIndex: 0
            ),
            .select(
                id: "genre",
                name: "Genre",
                values: [
                    "All", "Action", "Adventure", "Comedy", "Drama", "Ecchi", "Fantasy",
                    "Gender Bender", "Harem", "Historical", "Horror", "Isekai", "Josei",
                    "Magic", "Martial Arts", "Mecha", "Mystery", "Psychological", "Romance",
                    "School", "Sci-Fi", "Seinen", "Shoujo", "Shounen", "Slice of Life",
                    "Sports", "Supernatural", "Thriller", "Tragedy"
                ],
                selectedIndex: 0
            )
        ]
    }

    public init() {}

    private func makeRequest(url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(NetworkBridge.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.timeoutInterval = 20
        return request
    }

    // MARK: - Search & Discovery

    public func getPopularManga(page: Int) async throws -> MangaPageResult {
        let p = max(1, page)
        // `/search?type=manga&page=N` serves ranked mainstream titles with real pagination
        // (unlike `/mangas/new`, which ignores the page parameter and repeats identical items).
        let urlString = "\(baseUrl)/search?type=manga&page=\(p)"
        return try await fetchMangaListing(from: urlString, currentPage: p, paginated: true)
    }

    public func getLatestUpdates(page: Int) async throws -> MangaPageResult {
        guard page <= 1 else {
            return MangaPageResult(mangas: [], hasNextPage: false)
        }
        let urlString = "\(baseUrl)/chapters"
        return try await fetchMangaListing(from: urlString, currentPage: 1, paginated: false)
    }

    public func searchManga(query: String, filters: [Filter], page: Int) async throws -> MangaPageResult {
        let p = max(1, page)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        var queryItems: [String] = ["page=\(p)"]
        if !trimmed.isEmpty {
            let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            queryItems.append("q=\(encoded)")
        }

        for filter in filters {
            switch filter {
            case .select(let id, _, let values, let selectedIndex):
                guard selectedIndex > 0 && selectedIndex < values.count else { continue }
                let val = values[selectedIndex]
                if id == "type" {
                    let paramVal = val.contains("Manhwa")
                        ? "manhua"
                        : val.lowercased().replacingOccurrences(of: " ", with: "-")
                    queryItems.append("type=\(paramVal)")
                } else if id == "status" {
                    let paramVal = val.lowercased().addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? val.lowercased()
                    queryItems.append("status=\(paramVal)")
                } else if id == "genre" {
                    let paramVal = val.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? val
                    queryItems.append("genre=\(paramVal)")
                }
            default:
                break
            }
        }

        if trimmed.isEmpty && queryItems.count == 1 {
            return try await getPopularManga(page: p)
        }
        let queryString = queryItems.joined(separator: "&")
        let urlString = "\(baseUrl)/search?\(queryString)"
        return try await fetchMangaListing(from: urlString, currentPage: p, paginated: true)
    }

    // MARK: - Manga Details & Chapters

    public func getMangaDetails(manga: Manga) async throws -> Manga {
        let fullUrl = manga.url.hasPrefix("http") ? manga.url : "\(baseUrl)\(manga.url)"
        guard let url = URL(string: fullUrl) else { throw YomiError.networkError("Invalid manga URL") }

        let request = makeRequest(url: url)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw YomiError.httpError(statusCode: http.statusCode, body: nil)
        }

        guard let html = String(data: data, encoding: .utf8) else { return manga }
        return try parseMangaDetails(html: html, existing: manga)
    }

    func parseMangaDetails(html: String, existing manga: Manga) throws -> Manga {
        let doc = try SwiftSoup.parse(html)
        var updated = manga

        if let title = try doc.select("h1").first()?.text().trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            updated.title = title
        }

        if let descEl = try doc.select("p.text--secondary, p.description, .description").first() {
            let desc = try descEl.text().trimmingCharacters(in: .whitespacesAndNewlines)
            if !desc.isEmpty && !desc.contains("Chapter not found") {
                updated.description = desc
            }
        }

        if let coverEl = try doc.select("figure img, .detail--cover img, img[data-src]").first() {
            let thumb = try coverEl.attr("data-src")
            let fallbackThumb = try coverEl.attr("src")
            let coverUrl = !thumb.isEmpty ? thumb : fallbackThumb
            if let normalized = normalizeImageUrl(coverUrl) {
                updated.thumbnailUrl = normalized
            }
        }

        // Live MangaPill uses `/search?genre=...`; keep legacy `/genre/` selector as fallback.
        let genreEls = try doc.select("a[href*='/search?genre='], a[href*='/genre/'], .genres a").array()
        var uniqueGenres: [String] = []
        for el in genreEls {
            let text = (try? el.text().trimmingCharacters(in: .whitespacesAndNewlines)) ?? ""
            if !text.isEmpty && !uniqueGenres.contains(text) {
                uniqueGenres.append(text)
            }
        }
        if !uniqueGenres.isEmpty {
            updated.genres = uniqueGenres
        }

        // Parse Status label block (`<label class="text-secondary">Status</label><div>publishing</div>`)
        for label in try doc.select("label").array() {
            let labelText = (try? label.text().trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? ""
            if labelText == "status", let valueText = try? label.nextElementSibling()?.text().lowercased() {
                if valueText.contains("publish") || valueText.contains("ongoing") {
                    updated.status = .ongoing
                } else if valueText.contains("finish") || valueText.contains("complet") {
                    updated.status = .completed
                } else if valueText.contains("hiatus") {
                    updated.status = .onHiatus
                } else if valueText.contains("discontinu") || valueText.contains("cancel") {
                    updated.status = .cancelled
                }
                break
            }
        }

        return updated
    }

    public func getChapterList(manga: Manga) async throws -> [Chapter] {
        let fullUrl = manga.url.hasPrefix("http") ? manga.url : "\(baseUrl)\(manga.url)"
        guard let url = URL(string: fullUrl) else { throw YomiError.networkError("Invalid manga URL") }

        let request = makeRequest(url: url)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw YomiError.httpError(statusCode: http.statusCode, body: nil)
        }

        guard let html = String(data: data, encoding: .utf8) else { return [] }
        return try parseChapterList(html: html, mangaId: manga.id ?? 0)
    }

    func parseChapterList(html: String, mangaId: Int64) throws -> [Chapter] {
        let doc = try SwiftSoup.parse(html)
        let links = try doc.select("a[href*='/chapters/']").array()

        var chapters: [Chapter] = []
        var seen = Set<String>()
        for (idx, link) in links.enumerated() {
            let href = try link.attr("href").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !href.isEmpty, !seen.contains(href) else { continue }
            seen.insert(href)

            let name = try link.text().trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = name.isEmpty ? "Chapter \(links.count - idx)" : name

            var chNum: Float = Float(links.count - idx)
            let lower = displayName.lowercased()
            if let range = lower.range(of: "chapter\\s+([0-9]+(?:\\.[0-9]+)?)", options: .regularExpression) {
                let digits = String(lower[range]).components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).joined()
                if let parsed = Float(digits) { chNum = parsed }
            } else if let range = href.lowercased().range(of: "chapter-([0-9]+(?:\\.[0-9]+)?)", options: .regularExpression) {
                let digits = String(href[range]).components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).joined()
                if let parsed = Float(digits) { chNum = parsed }
            }

            chapters.append(Chapter(
                mangaId: mangaId,
                url: href,
                name: displayName,
                chapterNumber: chNum,
                sourceOrder: chapters.count,
                dateFetch: Date(),
                dateUpload: Date()
            ))
        }
        return chapters
    }

    public func getPageList(chapter: Chapter) async throws -> [ReaderPage] {
        let fullUrl = chapter.url.hasPrefix("http") ? chapter.url : "\(baseUrl)\(chapter.url)"
        guard let url = URL(string: fullUrl) else { throw YomiError.networkError("Invalid chapter URL") }

        let request = makeRequest(url: url)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw YomiError.httpError(statusCode: http.statusCode, body: nil)
        }

        guard let html = String(data: data, encoding: .utf8) else { return [] }
        let doc = try SwiftSoup.parse(html)
        let imgEls = try doc.select("img.js-page, #reader-area img").array()

        var pages: [ReaderPage] = []
        for img in imgEls {
            let dataSrc = try img.attr("data-src")
            let src = try img.attr("src")
            let imgUrl = !dataSrc.isEmpty ? dataSrc : src
            guard !imgUrl.isEmpty, imgUrl.hasPrefix("http") else { continue }

            pages.append(ReaderPage(
                index: pages.count,
                url: imgUrl,
                imageUrl: imgUrl,
                headers: ["Referer": referer, "User-Agent": NetworkBridge.defaultUserAgent]
            ))
        }

        return pages
    }

    public func getImageData(page: ReaderPage) async throws -> Data {
        guard let targetUrlStr = page.imageUrl ?? Optional(page.url),
              let url = URL(string: targetUrlStr) else {
            throw YomiError.networkError("Invalid page URL")
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue(NetworkBridge.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("image/avif,image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
        for (k, v) in page.headers {
            request.setValue(v, forHTTPHeaderField: k)
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw YomiError.httpError(statusCode: http.statusCode, body: nil)
        }
        guard !data.isEmpty else {
            throw YomiError.networkError("Empty image response from MangaPill")
        }
        return data
    }

    // MARK: - HTML Scraper Helpers

    private func fetchMangaListing(from urlString: String, currentPage: Int, paginated: Bool) async throws -> MangaPageResult {
        guard let url = URL(string: urlString) else {
            throw YomiError.networkError("Invalid listing URL: \(urlString)")
        }

        let request = makeRequest(url: url)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw YomiError.httpError(statusCode: http.statusCode, body: nil)
        }

        guard let html = String(data: data, encoding: .utf8) else {
            return MangaPageResult(mangas: [], hasNextPage: false)
        }
        return try parseMangaListing(html: html, currentPage: currentPage, paginated: paginated)
    }

    func parseMangaListing(html: String, currentPage: Int, paginated: Bool) throws -> MangaPageResult {
        let doc = try SwiftSoup.parse(html)
        let cards = try doc.select(".grid > div, div.grid > div, div:has(> a[href*='/manga/'])").array()

        var mangas: [Manga] = []
        var seenUrls = Set<String>()

        for card in cards {
            guard let linkEl = try card.select("a[href*='/manga/']").first() else { continue }
            let href = try linkEl.attr("href")
            guard !href.isEmpty, !seenUrls.contains(href) else { continue }
            seenUrls.insert(href)

            var title = try card.select(".font-black, .line-clamp-2, h3").first()?.text() ?? ""
            if title.isEmpty {
                title = try card.select("img").first()?.attr("alt") ?? ""
            }
            if title.isEmpty {
                title = try linkEl.text().trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !title.isEmpty else { continue }

            let imgEl = try card.select("img").first()
            let thumb = try imgEl?.attr("data-src") ?? ""
            let fallbackThumb = try imgEl?.attr("src") ?? ""
            let effectiveThumb = !thumb.isEmpty ? thumb : fallbackThumb
            let normalizedThumb = normalizeImageUrl(effectiveThumb)

            let cardText = try card.text().lowercased()
            let status: MangaStatus = (cardText.contains("completed") || cardText.contains("finished")) ? .completed : .ongoing

            mangas.append(Manga(
                sourceId: Self.sourceId,
                url: href,
                title: title,
                status: status,
                thumbnailUrl: normalizedThumb
            ))
        }

        if mangas.isEmpty {
            for link in try doc.select("a[href*='/manga/']").array() {
                let href = try link.attr("href")
                guard !href.isEmpty, !seenUrls.contains(href) else { continue }
                let title = try link.select(".font-black").first()?.text() ?? link.text().trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { continue }
                seenUrls.insert(href)

                let imgEl = try link.select("img").first()
                let thumb = try imgEl?.attr("data-src") ?? imgEl?.attr("src") ?? ""
                mangas.append(Manga(
                    sourceId: Self.sourceId,
                    url: href,
                    title: title,
                    status: .ongoing,
                    thumbnailUrl: normalizeImageUrl(thumb)
                ))
            }
        }

        let hasNext: Bool
        if !paginated {
            hasNext = false
        } else {
            let nextPageSelector = "a[href*='page=\(currentPage + 1)']"
            let hasExplicitNext = (try? !doc.select(nextPageSelector).isEmpty()) ?? false
            hasNext = hasExplicitNext || mangas.count >= 50
        }
        return MangaPageResult(mangas: mangas, hasNextPage: hasNext)
    }

    private func normalizeImageUrl(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return trimmed
        }
        if trimmed.hasPrefix("//") {
            return "https:" + trimmed
        }
        if trimmed.hasPrefix("/") {
            return baseUrl + trimmed
        }
        return "\(baseUrl)/\(trimmed)"
    }
}
