import Foundation
import JavaScriptCore
import YomiCore

/// Executes community JavaScript manga scrapers inside an isolated JavaScriptCore sandbox.
public final class JSExtension: SourceProtocol, @unchecked Sendable {
    public let manifest: SourceManifest
    public let scriptContent: String

    private let executionQueue = DispatchQueue(label: "com.yomi.jsextension.\(UUID().uuidString)", qos: .userInitiated)
    private let filtersLock = NSLock()
    private var cachedFilters: [Filter]?

    public init(manifest: SourceManifest, scriptContent: String) {
        self.manifest = manifest
        self.scriptContent = scriptContent
    }

    /// Creates and configures an isolated JSContext with all bridges installed.
    private func makeContext() throws -> JSContext {
        guard let context = JSContext() else {
            throw YomiError.storageError("Failed to initialize JavaScriptCore context")
        }

        context.exceptionHandler = { _, exception in
            let errorMsg = exception?.toString() ?? "Unknown JS Exception"
            print("[JSExtension Error - \(self.manifest.name)]: \(errorMsg)")
        }

        HTMLBridge.inject(into: context)
        CryptoBridge.inject(into: context)
        NetworkBridge.inject(into: context)

        context.evaluateScript(scriptContent)
        return context
    }

    /// Safely encodes a Swift string as a valid JavaScript string literal.
    private static func jsStringLiteral(_ value: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [value]),
           let json = String(data: data, encoding: .utf8),
           json.count >= 2 {
            // Strip outer `[` and `]` to obtain the exact JSON-escaped string literal.
            let inner = String(json.dropFirst().dropLast())
            return inner
                .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
                .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        }
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
        return "\"\(escaped)\""
    }

    /// Evaluates an async JavaScript expression on the extension's serial queue and marshals
    /// the resolved result to UTF-8 JSON `Data` before crossing the concurrency boundary.
    private func executeAsyncJSON(script: String) async throws -> Data {
        return try await withCheckedThrowingContinuation { continuation in
            let hasResumed = LockedFlag()

            let resumeSuccess: (Data) -> Void = { data in
                guard hasResumed.claim() else { return }
                continuation.resume(returning: data)
            }

            let resumeFailure: (Error) -> Void = { error in
                guard hasResumed.claim() else { return }
                continuation.resume(throwing: error)
            }

            executionQueue.async {
                do {
                    let context = try self.makeContext()
                    let wrapper = """
                    (async () => {
                        const __res = await (\(script));
                        return JSON.stringify(__res === undefined ? null : __res);
                    })()
                    """

                    guard let promise = context.evaluateScript(wrapper) else {
                        resumeFailure(YomiError.jsonParsingError("Failed to evaluate script wrapper"))
                        return
                    }

                    if let exception = context.exception {
                        resumeFailure(YomiError.networkError(exception.toString() ?? "JS Evaluation Error"))
                        return
                    }

                    let onFulfilled: @convention(block) (JSValue) -> Void = { val in
                        let jsonText = val.isString ? (val.toString() ?? "null") : "null"
                        resumeSuccess(Data(jsonText.utf8))
                    }
                    let onRejected: @convention(block) (JSValue) -> Void = { err in
                        let errMsg = err.toString() ?? "JS Promise Rejected"
                        if errMsg.contains("__CLOUDFLARE_BLOCKED__") {
                            let urlPart = errMsg.components(separatedBy: "__CLOUDFLARE_BLOCKED__:").last ?? ""
                            if let url = URL(string: urlPart) {
                                resumeFailure(YomiError.cloudflareChallengeRequired(url: url))
                                return
                            }
                        }
                        resumeFailure(YomiError.networkError(errMsg))
                    }

                    promise.invokeMethod("then", withArguments: [
                        unsafeBitCast(onFulfilled, to: AnyObject.self),
                        unsafeBitCast(onRejected, to: AnyObject.self)
                    ])

                    self.executionQueue.asyncAfter(deadline: .now() + 45) {
                        resumeFailure(YomiError.networkError("Extension request timed out"))
                    }
                } catch {
                    resumeFailure(error)
                }
            }
        }
    }

    // MARK: - SourceProtocol Implementation

    public func getFilters() -> [Filter] {
        filtersLock.lock()
        if let cached = cachedFilters {
            filtersLock.unlock()
            return cached
        }
        filtersLock.unlock()

        let parsed: [Filter] = executionQueue.sync {
            guard let context = try? makeContext() else { return [] }
            let jsCall = """
            (() => {
                try {
                    if (typeof Extension !== 'undefined' && typeof Extension.getFilters === 'function') {
                        return Extension.getFilters();
                    }
                } catch (e) {}
                return [];
            })()
            """
            guard let res = context.evaluateScript(jsCall), !res.isUndefined, !res.isNull else { return [] }
            guard let list = res.toArray() as? [[String: Any]] else { return [] }
            return Self.parseFilters(from: list)
        }

        filtersLock.lock()
        cachedFilters = parsed
        filtersLock.unlock()
        return parsed
    }

    private static func parseFilters(from list: [[String: Any]]) -> [Filter] {
        list.compactMap { dict -> Filter? in
            guard let type = dict["type"] as? String,
                  let id = dict["id"] as? String,
                  let name = dict["name"] as? String else { return nil }

            switch type {
            case "select":
                let values = dict["values"] as? [String] ?? []
                let selectedIndex = (dict["selectedIndex"] as? NSNumber)?.intValue ?? (dict["selectedIndex"] as? Int ?? 0)
                return Filter.select(id: id, name: name, values: values, selectedIndex: selectedIndex)
            case "triState":
                let stateRaw = (dict["state"] as? NSNumber)?.intValue ?? (dict["state"] as? Int ?? 0)
                let state = TriState(rawValue: stateRaw) ?? .ignored
                return Filter.triState(id: id, name: name, state: state)
            case "sort":
                let values = dict["values"] as? [String] ?? []
                let selectedIndex = (dict["selectedIndex"] as? NSNumber)?.intValue ?? (dict["selectedIndex"] as? Int ?? 0)
                let ascending = dict["ascending"] as? Bool ?? false
                return Filter.sort(id: id, name: name, values: values, selectedIndex: selectedIndex, ascending: ascending)
            case "text":
                let state = dict["state"] as? String ?? ""
                return Filter.text(id: id, name: name, state: state)
            default:
                return nil
            }
        }
    }

    public func getPopularManga(page: Int) async throws -> MangaPageResult {
        let script = "Extension.getPopularManga(\(page))"
        let data = try await executeWithCloudflareRecovery {
            try await self.executeAsyncJSON(script: script)
        }
        return parseMangaPageResult(from: data)
    }

    public func getLatestUpdates(page: Int) async throws -> MangaPageResult {
        let script = "Extension.getLatestUpdates(\(page))"
        let data = try await executeWithCloudflareRecovery {
            try await self.executeAsyncJSON(script: script)
        }
        return parseMangaPageResult(from: data)
    }

    public func searchManga(query: String, filters: [Filter], page: Int) async throws -> MangaPageResult {
        let queryLiteral = Self.jsStringLiteral(query)
        let filterJson = Self.serializeFilters(filters)
        let script = "Extension.searchManga.length <= 2 ? Extension.searchManga(\(queryLiteral), \(page)) : Extension.searchManga(\(queryLiteral), \(filterJson), \(page))"
        let data = try await executeWithCloudflareRecovery {
            try await self.executeAsyncJSON(script: script)
        }
        return parseMangaPageResult(from: data)
    }

    private static func serializeFilters(_ filters: [Filter]) -> String {
        var filterDicts: [[String: Any]] = []
        for filter in filters {
            switch filter {
            case .select(let id, let name, let values, let selectedIndex):
                filterDicts.append(["type": "select", "id": id, "name": name, "values": values, "selectedIndex": selectedIndex])
            case .triState(let id, let name, let state):
                filterDicts.append(["type": "triState", "id": id, "name": name, "state": state.rawValue])
            case .sort(let id, let name, let values, let selectedIndex, let ascending):
                filterDicts.append(["type": "sort", "id": id, "name": name, "values": values, "selectedIndex": selectedIndex, "ascending": ascending])
            case .text(let id, let name, let state):
                filterDicts.append(["type": "text", "id": id, "name": name, "state": state])
            }
        }
        if let data = try? JSONSerialization.data(withJSONObject: filterDicts),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "[]"
    }

    public func getMangaDetails(manga: Manga) async throws -> Manga {
        let urlLiteral = Self.jsStringLiteral(manga.url)
        let script = "Extension.getMangaDetails(\(urlLiteral))"
        let data = try await executeWithCloudflareRecovery {
            try await self.executeAsyncJSON(script: script)
        }

        var updated = manga
        if let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            if let title = dict["title"] as? String, !title.isEmpty { updated.title = title }
            if let author = dict["author"] as? String, !author.isEmpty { updated.author = author }
            if let artist = dict["artist"] as? String, !artist.isEmpty { updated.artist = artist }
            if let desc = dict["description"] as? String, !desc.isEmpty { updated.description = desc }
            if let genres = dict["genres"] as? [String], !genres.isEmpty { updated.genres = genres }
            if let thumb = dict["thumbnailUrl"] as? String, !thumb.isEmpty { updated.thumbnailUrl = thumb }
            if let statusInt = dict["status"] as? Int, let st = MangaStatus(rawValue: statusInt) {
                updated.status = st
            }
        }
        return updated
    }

    public func getChapterList(manga: Manga) async throws -> [Chapter] {
        let urlLiteral = Self.jsStringLiteral(manga.url)
        let script = "Extension.getChapterList(\(urlLiteral))"
        let data = try await executeWithCloudflareRecovery {
            try await self.executeAsyncJSON(script: script)
        }

        guard let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            return []
        }

        var chapters: [Chapter] = []
        for (index, dict) in array.enumerated() {
            let url = dict["url"] as? String ?? ""
            guard !url.isEmpty else { continue }
            let name = dict["name"] as? String ?? "Chapter \(index + 1)"
            let scanlator = dict["scanlator"] as? String
            let chNum = (dict["chapterNumber"] as? NSNumber)?.floatValue ?? Float(index + 1)
            let dateUpload = (dict["dateUpload"] as? Double).flatMap { Date(timeIntervalSince1970: $0 / 1000.0) } ?? Date()

            let chapter = Chapter(
                mangaId: manga.id ?? 0,
                url: url,
                name: name,
                scanlator: scanlator,
                chapterNumber: chNum,
                sourceOrder: index,
                dateFetch: Date(),
                dateUpload: dateUpload
            )
            chapters.append(chapter)
        }
        return chapters
    }

    public func getPageList(chapter: Chapter) async throws -> [ReaderPage] {
        let urlLiteral = Self.jsStringLiteral(chapter.url)
        let script = "Extension.getPageList(\(urlLiteral))"
        let data = try await executeWithCloudflareRecovery {
            try await self.executeAsyncJSON(script: script)
        }

        let rawArray = try? JSONSerialization.jsonObject(with: data)
        if let dictArray = rawArray as? [[String: Any]] {
            return dictArray.enumerated().compactMap { idx, item in
                guard let url = item["url"] as? String, !url.isEmpty, url != "#" else { return nil }
                let headers = item["headers"] as? [String: String] ?? [:]
                return ReaderPage(index: idx, url: url, imageUrl: url, headers: headers)
            }
        } else if let stringArray = rawArray as? [String] {
            return stringArray.enumerated().compactMap { idx, url in
                guard !url.isEmpty, url != "#" else { return nil }
                return ReaderPage(index: idx, url: url, imageUrl: url, headers: [:])
            }
        }
        return []
    }

    public func getImageData(page: ReaderPage) async throws -> Data {
        let targetUrlStr = page.imageUrl ?? page.url
        guard let rawUrl = URL(string: targetUrlStr) else {
            throw YomiError.networkError("Invalid page image URL: \(targetUrlStr)")
        }
        let url = NetworkBridge.canonicalizeURL(rawUrl)

        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue(NetworkBridge.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("image/avif,image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")

        if let referer = NetworkBridge.defaultReferer(for: url, fallbackBaseUrl: manifest.baseUrl) {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }

        for (k, v) in page.headers {
            let effective = k.lowercased() == "referer" ? NetworkBridge.sanitizeReferer(v) : v
            request.setValue(effective, forHTTPHeaderField: k)
        }

        if let cookies = HTTPCookieStorage.shared.cookies(for: url), !cookies.isEmpty {
            for (key, value) in HTTPCookie.requestHeaderFields(with: cookies) {
                request.setValue(value, forHTTPHeaderField: key)
            }
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let httpResponse = response as? HTTPURLResponse {
                var headers: [String: String] = [:]
                for (key, value) in httpResponse.allHeaderFields {
                    headers["\(key)".lowercased()] = "\(value)"
                }
                let contentType = headers["content-type"]?.lowercased() ?? ""
                let isHTMLPayload = contentType.contains("text/html")

                if httpResponse.statusCode >= 400 || data.isEmpty || isHTMLPayload {
                    if CloudflareSolver.shared.shouldUseWebViewFetch(for: url),
                       let webKitData = await WebViewFetchService.shared.fetchData(request),
                       !webKitData.isEmpty {
                        return webKitData
                    }
                    if isHTMLPayload {
                        let body = String(data: data, encoding: .utf8) ?? ""
                        if CloudflareResponseDetector.isChallenge(statusCode: httpResponse.statusCode, headers: headers, body: body) {
                            throw YomiError.cloudflareChallengeRequired(url: url)
                        }
                        throw YomiError.networkError("Image server returned HTML instead of image data")
                    }
                    if httpResponse.statusCode >= 400 {
                        throw YomiError.httpError(statusCode: httpResponse.statusCode, body: nil)
                    }
                    throw YomiError.networkError("Empty image response")
                }
            }
            return data
        } catch {
            if CloudflareSolver.shared.shouldUseWebViewFetch(for: url),
               let webKitData = await WebViewFetchService.shared.fetchData(request),
               !webKitData.isEmpty {
                return webKitData
            }
            throw error
        }
    }

    // MARK: - Helpers

    private func executeWithCloudflareRecovery<T>(_ block: () async throws -> T) async throws -> T {
        do {
            return try await block()
        } catch YomiError.cloudflareChallengeRequired(let url) {
            let solved = await CloudflareSolver.shared.resolveChallenge(for: url)
            guard solved else {
                throw YomiError.cloudflareChallengeRequired(url: url)
            }
            try? await Task.sleep(nanoseconds: 600_000_000)
            return try await block()
        }
    }

    private func parseMangaPageResult(from data: Data) -> MangaPageResult {
        guard let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let mangasArray = dict["mangas"] as? [[String: Any]] else {
            return MangaPageResult(mangas: [], hasNextPage: false)
        }

        let mangas: [Manga] = mangasArray.compactMap { item in
            guard let url = item["url"] as? String, !url.isEmpty,
                  let title = item["title"] as? String, !title.isEmpty else { return nil }
            let thumb = (item["thumbnailUrl"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return Manga(
                sourceId: manifest.id,
                url: url,
                title: title,
                status: .unknown,
                thumbnailUrl: thumb
            )
        }
        let hasNext = dict["hasNextPage"] as? Bool ?? false
        return MangaPageResult(mangas: mangas, hasNextPage: hasNext)
    }
}
