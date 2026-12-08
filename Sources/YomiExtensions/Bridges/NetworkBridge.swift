import Foundation
import JavaScriptCore
import YomiCore

public enum NetworkBridge {
    public static let defaultUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    /// Canonicalizes dead/legacy manga mirrors to their active working hosts.
    public static func canonicalizeURL(_ url: URL) -> URL {
        guard let rawHost = url.host?.lowercased(), !rawHost.isEmpty else { return url }
        let isKakalotLegacy = rawHost == "mangakakalot.com"
            || rawHost.hasSuffix(".mangakakalot.com")
            || rawHost == "mangakakalot.gg"
            || rawHost.hasSuffix(".mangakakalot.gg")
            || rawHost == "mangakakalot.tv"
            || rawHost.hasSuffix(".mangakakalot.tv")
            || rawHost == "mangakakalot.org"
            || rawHost.hasSuffix(".mangakakalot.org")
            || rawHost == "mangagoku.com"
            || rawHost.hasSuffix(".mangagoku.com")
            || rawHost == "mangakakalove.com"
            || rawHost == "www.mangakakalove.com"

        if isKakalotLegacy {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.host = "www.mangakakalove.com"
            if let path = components?.path, path.hasPrefix("/chapter/") {
                components?.path = "/manga/" + path.dropFirst("/chapter/".count)
            }
            return components?.url ?? url
        }

        if rawHost == "asuracomic.net" || rawHost.hasSuffix(".asuracomic.net") {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.host = "asurascans.com"
            return components?.url ?? url
        }

        return url
    }

    /// Single canonical Referer header mapping shared across bridges, JS extensions, and UI image loaders.
    public static func defaultReferer(for url: URL, fallbackBaseUrl: String? = nil) -> String? {
        let host = url.host?.lowercased() ?? ""

        if host.contains("readdetectiveconan.com") || host.contains("mangapill.com") {
            return "https://mangapill.com/"
        }
        if host.contains("mangakakalot")
            || host.contains("mangakakalove")
            || host.contains("mangagoku")
            || host.contains("manganato")
            || host.contains("natomanga")
            || host.contains("nelomanga")
            || host.contains("2xstorage")
            || host.contains("waitst") {
            return "https://www.mangakakalove.com/"
        }
        if host.contains("mangakatana") {
            return "https://mangakatana.com/"
        }
        if host.contains("asurascans") || host.contains("asuracomic") {
            return "https://asurascans.com/"
        }
        if host.contains("flamecomics") {
            return "https://flamecomics.xyz/"
        }
        if host.contains("mangadex") {
            return "https://mangadex.org/"
        }
        if host.contains("weebcentral") {
            return "https://weebcentral.com/"
        }

        if let fallback = fallbackBaseUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !fallback.isEmpty {
            return ensureTrailingSlashForOrigin(fallback)
        }

        if let scheme = url.scheme, !host.isEmpty {
            return "\(scheme)://\(host)/"
        }

        return nil
    }

    /// Normalizes a caller-supplied Referer header (fixing dead mirrors and bare origin trailing slashes).
    public static func sanitizeReferer(_ value: String) -> String {
        let lower = value.lowercased()
        if lower.contains("2xstorage")
            || lower.contains("waitst")
            || lower.contains("mangakakalot")
            || lower.contains("mangakakalove")
            || lower.contains("mangagoku") {
            return "https://www.mangakakalove.com/"
        }
        if lower.contains("asuracomic.net") {
            return "https://asurascans.com/"
        }
        return ensureTrailingSlashForOrigin(value)
    }

    private static func ensureTrailingSlashForOrigin(_ value: String) -> String {
        if !value.hasSuffix("/")
            && (value.hasPrefix("http://") || value.hasPrefix("https://"))
            && !value.dropFirst(8).contains("/") {
            return value + "/"
        }
        return value
    }

    /// Injects synchronous HTTP request capabilities and a modern fetch wrapper into JSContext.
    public static func inject(into context: JSContext) {
        let nativeFetchBlock: @convention(block) (String, String?) -> [String: Any] = { urlString, optionsJson in
            guard let rawUrl = URL(string: normalizeURLString(urlString)) else {
                return ["status": 400, "error": "Invalid URL string: \(urlString)"]
            }
            let url = canonicalizeURL(rawUrl)

            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            request.setValue(defaultUserAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
            request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

            if let cookies = HTTPCookieStorage.shared.cookies(for: url), !cookies.isEmpty {
                for (key, value) in HTTPCookie.requestHeaderFields(with: cookies) {
                    request.setValue(value, forHTTPHeaderField: key)
                }
            }

            if let referer = defaultReferer(for: url) {
                request.setValue(referer, forHTTPHeaderField: "Referer")
            }

            if let optionsJson,
               let data = optionsJson.data(using: .utf8),
               let options = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let method = options["method"] as? String {
                    request.httpMethod = method.uppercased()
                }
                if let headers = options["headers"] as? [String: String] {
                    for (key, value) in headers {
                        let effective = key.lowercased() == "referer" ? sanitizeReferer(value) : value
                        request.setValue(effective, forHTTPHeaderField: key)
                    }
                }
                if let body = options["body"] as? String {
                    request.httpBody = body.data(using: .utf8)
                }
            }

            var result = performURLSessionFetch(request)

            // Replay through WebKit for hosts already verified in the solver session.
            let responseURL = (result["url"] as? String).flatMap(URL.init(string:)) ?? url
            if result["isCloudflare"] as? Bool == true,
               CloudflareSolver.shared.shouldUseWebViewFetch(for: url) || CloudflareSolver.shared.shouldUseWebViewFetch(for: responseURL),
               let webKitResult = WebViewFetchService.fetchSync(request) {
                let webKitChallenge = webKitResult["isCloudflare"] as? Bool == true
                if !webKitChallenge, (webKitResult["status"] as? Int ?? 0) > 0 {
                    result = webKitResult
                }
            }

            return result
        }

        context.setObject(nativeFetchBlock, forKeyedSubscript: "__yomi_nativeFetch" as NSString)

        let polyfillScript = """
        function fetch(url, options = {}) {
            return new Promise((resolve, reject) => {
                const resp = __yomi_nativeFetch(url, JSON.stringify(options));
                if (resp.status === undefined) {
                    return reject(new Error("Network request timed out"));
                }
                if (resp.error) {
                    return reject(new Error(resp.error));
                }
                if (resp.isCloudflare) {
                    return reject(new Error("__CLOUDFLARE_BLOCKED__:" + (resp.url || url)));
                }
                resolve({
                    status: resp.status,
                    ok: resp.status >= 200 && resp.status < 300,
                    url: resp.url || url,
                    headers: {
                        get: (key) => (resp.headers && resp.headers[key.toLowerCase()]) || null
                    },
                    text: () => Promise.resolve(resp.body || ""),
                    json: () => {
                        try {
                            return Promise.resolve(JSON.parse(resp.body || ""));
                        } catch(e) {
                            return Promise.reject(e);
                        }
                    }
                });
            });
        }
        """
        context.evaluateScript(polyfillScript)
    }

    private static func normalizeURLString(_ value: String) -> String {
        var normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.contains("mangakakalot") || normalized.contains("mangakakalove") || normalized.contains("mangagoku") {
            normalized = normalized
                .replacingOccurrences(of: "://www.mangakakalot.com", with: "://www.mangakakalove.com")
                .replacingOccurrences(of: "://mangakakalot.com", with: "://www.mangakakalove.com")
                .replacingOccurrences(of: "://www.mangakakalot.gg", with: "://www.mangakakalove.com")
                .replacingOccurrences(of: "://mangakakalot.gg", with: "://www.mangakakalove.com")
                .replacingOccurrences(of: "://www.mangagoku.com", with: "://www.mangakakalove.com")
                .replacingOccurrences(of: "://mangagoku.com", with: "://www.mangakakalove.com")
            if normalized.contains("mangakakalove.com/chapter/") {
                normalized = normalized.replacingOccurrences(of: "mangakakalove.com/chapter/", with: "mangakakalove.com/manga/")
            }
        }
        return normalized
    }

    private static func performURLSessionFetch(_ request: URLRequest) -> [String: Any] {
        let semaphore = DispatchSemaphore(value: 0)
        let box = LockedFetchResult()

        URLSession.shared.dataTask(with: request) { data, response, error in
            defer { semaphore.signal() }

            if let error {
                box.set(["status": 0, "error": error.localizedDescription])
                return
            }

            guard let httpResponse = response as? HTTPURLResponse else {
                box.set(["status": 0, "error": "Invalid HTTP response"])
                return
            }

            var headers: [String: String] = [:]
            for (key, value) in httpResponse.allHeaderFields {
                headers["\(key)".lowercased()] = "\(value)"
            }

            let body: String
            if let data {
                body = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .isoLatin1)
                    ?? ""
            } else {
                body = ""
            }

            let isCloudflare = CloudflareResponseDetector.isChallenge(
                statusCode: httpResponse.statusCode,
                headers: headers,
                body: body
            )

            box.set([
                "status": httpResponse.statusCode,
                "headers": headers,
                "body": body,
                "url": httpResponse.url?.absoluteString ?? request.url?.absoluteString ?? "",
                "isCloudflare": isCloudflare
            ])
        }.resume()

        _ = semaphore.wait(timeout: .now() + 25)
        return box.value ?? ["status": 0, "error": "Network request timed out"]
    }
}

private final class LockedFetchResult: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String: Any]?

    func set(_ value: [String: Any]) {
        lock.lock()
        stored = value
        lock.unlock()
    }

    var value: [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}
