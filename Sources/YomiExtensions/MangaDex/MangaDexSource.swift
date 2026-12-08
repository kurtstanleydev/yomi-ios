import Foundation
import YomiCore

/// Native high-performance connector for the official MangaDex API (v5).
public final class MangaDexSource: SourceProtocol, Sendable {
    public static let sourceId: Int64 = 10001
    private let apiBase = "https://api.mangadex.org"
    private let userAgent = "Yomi/1.0 (iOS; MangaDexSource)"

    public var manifest: SourceManifest {
        SourceManifest(
            id: Self.sourceId,
            name: "MangaDex",
            lang: "en",
            baseUrl: "https://mangadex.org",
            iconUrl: "https://mangadex.org/favicon.ico",
            version: "2.1.0",
            isConfigurable: true,
            supportsLatest: true,
            isNsfw: false
        )
    }

    public init() {}

    private func makeRequest(url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        return request
    }

    /// Executes an API request with single-backoff 429 retry and HTTP status validation.
    private func fetchAPIData(url: URL) async throws -> (Data, HTTPURLResponse) {
        let request = makeRequest(url: url)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw YomiError.networkError("Invalid HTTP response from MangaDex")
        }

        if http.statusCode == 429 {
            let retryAfter = (http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)) ?? 1.2
            let delayNs = UInt64(min(max(retryAfter, 0.5), 3.0) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: delayNs)
            let (retryData, retryResponse) = try await URLSession.shared.data(for: request)
            if let retryHttp = retryResponse as? HTTPURLResponse {
                return (retryData, retryHttp)
            }
        }
        return (data, http)
    }

    // MARK: - Search & Discovery

    public func getPopularManga(page: Int) async throws -> MangaPageResult {
        let offset = (max(1, page) - 1) * 24
        var components = URLComponents(string: "\(apiBase)/manga")!
        components.queryItems = [
            URLQueryItem(name: "limit", value: "24"),
            URLQueryItem(name: "offset", value: "\(offset)"),
            URLQueryItem(name: "order[followedCount]", value: "desc"),
            URLQueryItem(name: "includes[]", value: "cover_art"),
            URLQueryItem(name: "includes[]", value: "author"),
            URLQueryItem(name: "contentRating[]", value: "safe"),
            URLQueryItem(name: "contentRating[]", value: "suggestive")
        ]
        guard let url = components.url else {
            throw YomiError.networkError("Invalid MangaDex URL components")
        }
        return try await fetchMangaList(from: url)
    }

    public func getLatestUpdates(page: Int) async throws -> MangaPageResult {
        let offset = (max(1, page) - 1) * 24
        var components = URLComponents(string: "\(apiBase)/manga")!
        components.queryItems = [
            URLQueryItem(name: "limit", value: "24"),
            URLQueryItem(name: "offset", value: "\(offset)"),
            URLQueryItem(name: "order[latestUploadedChapter]", value: "desc"),
            URLQueryItem(name: "includes[]", value: "cover_art"),
            URLQueryItem(name: "includes[]", value: "author"),
            URLQueryItem(name: "contentRating[]", value: "safe"),
            URLQueryItem(name: "contentRating[]", value: "suggestive")
        ]
        guard let url = components.url else {
            throw YomiError.networkError("Invalid MangaDex URL components")
        }
        return try await fetchMangaList(from: url)
    }

    public func getFilters() -> [Filter] {
        [
            .select(
                id: "status",
                name: "Status",
                values: ["All", "Ongoing", "Completed", "Hiatus", "Cancelled"],
                selectedIndex: 0
            ),
            .select(
                id: "contentRating",
                name: "Content Rating",
                values: ["Safe & Suggestive", "Safe Only", "Erotica", "All Ratings (incl. NSFW)"],
                selectedIndex: 0
            ),
            .select(
                id: "sort",
                name: "Sort",
                values: ["Most Popular", "Latest Upload", "Title", "Recently Added"],
                selectedIndex: 0
            )
        ]
    }

    public func searchManga(query: String, filters: [Filter], page: Int) async throws -> MangaPageResult {
        let offset = (max(1, page) - 1) * 24
        var components = URLComponents(string: "\(apiBase)/manga")!
        var queryItems = [
            URLQueryItem(name: "limit", value: "24"),
            URLQueryItem(name: "offset", value: "\(offset)"),
            URLQueryItem(name: "includes[]", value: "cover_art"),
            URLQueryItem(name: "includes[]", value: "author")
        ]

        var contentRatings = ["safe", "suggestive"]
        var sortParam = ("followedCount", "desc")

        for filter in filters {
            switch filter {
            case .select(let id, _, let values, let selectedIndex):
                guard selectedIndex >= 0 && selectedIndex < values.count else { continue }
                if id == "status" && selectedIndex > 0 {
                    queryItems.append(URLQueryItem(name: "status[]", value: values[selectedIndex].lowercased()))
                } else if id == "contentRating" {
                    switch selectedIndex {
                    case 1: contentRatings = ["safe"]
                    case 2: contentRatings = ["safe", "suggestive", "erotica"]
                    case 3: contentRatings = ["safe", "suggestive", "erotica", "pornographic"]
                    default: contentRatings = ["safe", "suggestive"]
                    }
                } else if id == "sort" {
                    switch selectedIndex {
                    case 1: sortParam = ("latestUploadedChapter", "desc")
                    case 2: sortParam = ("title", "asc")
                    case 3: sortParam = ("createdAt", "desc")
                    default: sortParam = ("followedCount", "desc")
                    }
                }
            default:
                break
            }
        }

        for rating in contentRatings {
            queryItems.append(URLQueryItem(name: "contentRating[]", value: rating))
        }
        queryItems.append(URLQueryItem(name: "order[\(sortParam.0)]", value: sortParam.1))

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            queryItems.append(URLQueryItem(name: "title", value: trimmed))
        }

        components.queryItems = queryItems
        guard let url = components.url else {
            throw YomiError.networkError("Invalid MangaDex URL components")
        }
        return try await fetchMangaList(from: url)
    }

    // MARK: - Details, Chapters & Pages

    public func getMangaDetails(manga: Manga) async throws -> Manga {
        let mangaId = MangaDexParser.extractMangaId(from: manga.url)
        var components = URLComponents(string: "\(apiBase)/manga/\(mangaId)")!
        components.queryItems = [
            URLQueryItem(name: "includes[]", value: "cover_art"),
            URLQueryItem(name: "includes[]", value: "author"),
            URLQueryItem(name: "includes[]", value: "artist")
        ]
        guard let url = components.url else { throw YomiError.networkError("Invalid MangaDex URL") }

        let (data, http) = try await fetchAPIData(url: url)
        if http.statusCode >= 400 {
            throw YomiError.httpError(statusCode: http.statusCode, body: nil)
        }
        return try MangaDexParser.parseMangaDetails(from: data, existing: manga, mangaId: mangaId)
    }

    public func getChapterList(manga: Manga) async throws -> [Chapter] {
        let mangaId = MangaDexParser.extractMangaId(from: manga.url)
        let enChapters = try await fetchChaptersFeed(manga: manga, mangaId: mangaId, englishOnly: true)
        if !enChapters.isEmpty {
            return enChapters
        }
        return try await fetchChaptersFeed(manga: manga, mangaId: mangaId, englishOnly: false)
    }

    private func fetchChaptersFeed(manga: Manga, mangaId: String, englishOnly: Bool) async throws -> [Chapter] {
        var chapters: [Chapter] = []
        var offset = 0
        let limit = 100
        var total = 100
        var seenIds = Set<String>()

        while offset < min(total, 500) {
            var components = URLComponents(string: "\(apiBase)/manga/\(mangaId)/feed")!
            var queryItems = [
                URLQueryItem(name: "limit", value: "\(limit)"),
                URLQueryItem(name: "offset", value: "\(offset)"),
                URLQueryItem(name: "order[chapter]", value: "desc"),
                URLQueryItem(name: "includes[]", value: "scanlation_group"),
                URLQueryItem(name: "contentRating[]", value: "safe"),
                URLQueryItem(name: "contentRating[]", value: "suggestive"),
                URLQueryItem(name: "contentRating[]", value: "erotica"),
                URLQueryItem(name: "contentRating[]", value: "pornographic")
            ]
            if englishOnly {
                queryItems.append(URLQueryItem(name: "translatedLanguage[]", value: "en"))
            }
            components.queryItems = queryItems
            guard let url = components.url else { break }

            let (data, http) = try await fetchAPIData(url: url)
            if http.statusCode >= 400 {
                if chapters.isEmpty {
                    throw YomiError.httpError(statusCode: http.statusCode, body: nil)
                }
                break
            }

            let page = MangaDexParser.parseChaptersPage(
                from: data,
                mangaId: manga.id ?? 0,
                offset: offset,
                seenIds: &seenIds
            )
            total = page.total
            chapters.append(contentsOf: page.chapters)
            offset += limit
            if page.count == 0 { break }
        }

        return chapters
    }

    public func getPageList(chapter: Chapter) async throws -> [ReaderPage] {
        let chId = chapter.url.components(separatedBy: "/").last ?? chapter.url
        let urlString = "\(apiBase)/at-home/server/\(chId)"
        guard let url = URL(string: urlString) else { throw YomiError.networkError("Invalid chapter URL") }

        let (data, http) = try await fetchAPIData(url: url)
        if http.statusCode >= 400 {
            if http.statusCode == 404 {
                throw YomiError.chapterNotFound("MangaDex does not host images for this chapter (external license or removed). Try another source.")
            }
            throw YomiError.httpError(statusCode: http.statusCode, body: nil)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let baseUrl = json["baseUrl"] as? String,
              let chapterDict = json["chapter"] as? [String: Any],
              let hash = chapterDict["hash"] as? String else {
            throw YomiError.jsonParsingError("Failed to parse MangaDex at-home response")
        }

        let headers = ["Referer": "https://mangadex.org/"]
        let originalFiles = chapterDict["data"] as? [String] ?? []
        let dataSaverFiles = chapterDict["dataSaver"] as? [String] ?? []

        if !originalFiles.isEmpty {
            return originalFiles.enumerated().map { idx, fileName in
                let imageUrl = "\(baseUrl)/data/\(hash)/\(fileName)"
                return ReaderPage(index: idx, url: imageUrl, imageUrl: imageUrl, headers: headers)
            }
        } else if !dataSaverFiles.isEmpty {
            return dataSaverFiles.enumerated().map { idx, fileName in
                let imageUrl = "\(baseUrl)/data-saver/\(hash)/\(fileName)"
                return ReaderPage(index: idx, url: imageUrl, imageUrl: imageUrl, headers: headers)
            }
        } else {
            throw YomiError.chapterNotFound("MangaDex does not host image files for this chapter. Try another source.")
        }
    }

    public func getImageData(page: ReaderPage) async throws -> Data {
        guard let url = URL(string: page.imageUrl ?? page.url) else {
            throw YomiError.networkError("Invalid page URL")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue("https://mangadex.org/", forHTTPHeaderField: "Referer")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("image/avif,image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw YomiError.httpError(statusCode: http.statusCode, body: nil)
        }
        guard !data.isEmpty else {
            throw YomiError.networkError("Empty image response from MangaDex")
        }
        return data
    }

    private func fetchMangaList(from url: URL) async throws -> MangaPageResult {
        let (data, http) = try await fetchAPIData(url: url)
        if http.statusCode >= 400 {
            throw YomiError.httpError(statusCode: http.statusCode, body: nil)
        }
        return try MangaDexParser.parseMangaList(from: data, sourceId: Self.sourceId)
    }
}
