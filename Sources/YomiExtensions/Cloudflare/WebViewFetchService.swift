import Foundation

#if canImport(WebKit)
import WebKit

/// A serialized, headless WebKit transport for hosts that have passed the interactive
/// Cloudflare challenge.
///
/// `URLSession` can carry `cf_clearance` cookies, but Cloudflare also fingerprints the TLS and
/// HTTP/2 stack that obtained them. This service replays requests inside a hidden `WKWebView`
/// sharing the solver's cookie store so the transport matches the browser that solved the challenge.
public final class WebViewFetchService: NSObject, WKNavigationDelegate, @unchecked Sendable {
    public static let shared = WebViewFetchService()

    private struct Job {
        let request: URLRequest
        let continuation: CheckedContinuation<[String: Any]?, Never>
    }

    private var jobs: [Job] = []
    private var isProcessing = false
    private var webView: WKWebView?
    private var loadedOrigin: URL?
    private var navigationContinuation: CheckedContinuation<Bool, Never>?
    private var navigationTimeout: Task<Void, Never>?

    private override init() {
        super.init()
    }

    // MARK: - Synchronous bridge

    /// Runs a WebKit fetch from a background extension queue. Returns nil on the main thread to
    /// avoid deadlocking the main run loop, or when WebKit cannot complete the request.
    public nonisolated static func fetchSync(_ request: URLRequest, timeout: TimeInterval = 36) -> [String: Any]? {
        guard !Thread.isMainThread else { return nil }
        return runSync(request: request, timeout: timeout)
    }

    /// Fetches raw bytes through WebKit. Used for protected page images that reject URLSession.
    public nonisolated static func fetchDataSync(_ request: URLRequest, timeout: TimeInterval = 36) -> Data? {
        guard !Thread.isMainThread else { return nil }
        guard let result = runSync(request: request, timeout: timeout) else { return nil }
        return extractBinaryData(from: result)
    }

    /// Async image fetch used by extension and UI image loader code.
    public nonisolated func fetchData(_ request: URLRequest) async -> Data? {
        guard let result = await enqueue(request) else { return nil }
        return Self.extractBinaryData(from: result)
    }

    private nonisolated static func extractBinaryData(from result: [String: Any]) -> Data? {
        guard let status = result["status"] as? Int,
              (200..<400).contains(status),
              result["isCloudflare"] as? Bool != true,
              let base64 = result["bodyBase64"] as? String,
              let data = Data(base64Encoded: base64),
              !data.isEmpty else {
            return nil
        }
        return data
    }

    private nonisolated static func runSync(request: URLRequest, timeout: TimeInterval) -> [String: Any]? {
        let semaphore = DispatchSemaphore(value: 0)
        let box = LockedBox<[String: Any]?>(nil)
        Task { @MainActor in
            let result = await WebViewFetchService.shared.enqueue(request)
            box.set(result)
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + timeout)
        return box.value
    }

    // MARK: - Async queue

    @MainActor
    public func enqueue(_ request: URLRequest) async -> [String: Any]? {
        await withCheckedContinuation { continuation in
            jobs.append(Job(request: request, continuation: continuation))
            processNextJob()
        }
    }

    @MainActor
    private func processNextJob() {
        guard !isProcessing, !jobs.isEmpty else { return }
        isProcessing = true
        let job = jobs.removeFirst()

        Task { @MainActor in
            let result = await self.execute(job.request)
            job.continuation.resume(returning: result)
            self.isProcessing = false
            self.processNextJob()
        }
    }

    @MainActor
    private func execute(_ request: URLRequest) async -> [String: Any]? {
        guard let url = request.url,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let origin = CloudflareSolver.originURL(from: url) else {
            return nil
        }

        guard await loadOrigin(origin) else { return nil }
        var result = await evaluateFetch(request: request)

        let isBlocked = result == nil || result?["isCloudflare"] as? Bool == true || (result?["status"] as? Int ?? 0) >= 400
        let isGet = (request.httpMethod ?? "GET").uppercased() == "GET"
        let hasNoBody = request.httpBody == nil || request.httpBody?.isEmpty == true
        let isImageAsset = isLikelyImageURL(url)

        // Only use top-level HTML navigation fallback for HTML documents, never raw image binaries.
        if isBlocked && isGet && hasNoBody && !isImageAsset {
            if let navigatedResult = await navigateAndExtractHTML(url: url) {
                result = navigatedResult
            }
        }

        return result
    }

    private nonisolated func isLikelyImageURL(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        let exts = [".jpg", ".jpeg", ".png", ".webp", ".gif", ".avif"]
        return exts.contains { path.hasSuffix($0) }
    }

    /// Genuine top-level browser navigation fallback for protected HTML pages.
    @MainActor
    private func navigateAndExtractHTML(url: URL) async -> [String: Any]? {
        let view = ensureWebView()
        loadedOrigin = nil

        navigationTimeout?.cancel()
        navigationTimeout = nil
        navigationContinuation?.resume(returning: false)
        navigationContinuation = nil

        let success = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            navigationContinuation = continuation
            var req = URLRequest(url: url)
            req.timeoutInterval = 20
            req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
            req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
            view.load(req)

            navigationTimeout = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard !Task.isCancelled else { return }
                self?.finishNavigation(success: false)
            }
        }

        guard success else { return nil }
        try? await Task.sleep(nanoseconds: 350_000_000)

        guard let htmlObj = try? await view.evaluateJavaScript("document.documentElement.outerHTML"),
              let html = htmlObj as? String, !html.isEmpty else {
            return nil
        }

        let isChallenge = CloudflareResponseDetector.isChallenge(
            statusCode: 200,
            headers: ["content-type": "text/html"],
            body: html
        )

        return [
            "status": 200,
            "headers": ["content-type": "text/html; charset=UTF-8"],
            "body": html,
            "bodyBase64": (html.data(using: .utf8)?.base64EncodedString() ?? ""),
            "url": view.url?.absoluteString ?? url.absoluteString,
            "isCloudflare": isChallenge
        ]
    }

    /// Drops the hidden browser so the next fetch starts from a clean page and cookie state.
    @MainActor
    public func resetSession() {
        webView?.stopLoading()
        webView = nil
        loadedOrigin = nil
    }

    // MARK: - Origin loading

    @MainActor
    private func ensureWebView() -> WKWebView {
        if let webView { return webView }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false

        let view = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration
        )
        view.navigationDelegate = self
        view.isHidden = true
        webView = view
        return view
    }

    @MainActor
    private func loadOrigin(_ origin: URL) async -> Bool {
        if loadedOrigin == origin, webView != nil {
            return true
        }

        let view = ensureWebView()
        loadedOrigin = nil

        navigationTimeout?.cancel()
        navigationTimeout = nil
        navigationContinuation?.resume(returning: false)
        navigationContinuation = nil

        let success = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            navigationContinuation = continuation

            var request = URLRequest(url: origin)
            request.timeoutInterval = 15
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue(
                "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
                forHTTPHeaderField: "Accept"
            )
            view.load(request)

            navigationTimeout = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled else { return }
                self?.finishNavigation(success: false)
            }
        }

        if success {
            loadedOrigin = origin
        }
        return success
    }

    @MainActor
    private func finishNavigation(success: Bool) {
        navigationTimeout?.cancel()
        navigationTimeout = nil
        let continuation = navigationContinuation
        navigationContinuation = nil
        continuation?.resume(returning: success)
    }

    // MARK: - WKNavigationDelegate

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishNavigation(success: true)
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishNavigation(success: false)
    }

    public func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        finishNavigation(success: false)
    }

    // MARK: - Page-context fetch

    @MainActor
    private func evaluateFetch(request: URLRequest) async -> [String: Any]? {
        guard let view = webView, let url = request.url else { return nil }

        var safeHeaders: [String: String] = [:]
        for (key, value) in request.allHTTPHeaderFields ?? [:] {
            if !WebViewFetchHelpers.forbiddenFetchHeaders.contains(key.lowercased()) {
                safeHeaders[key] = value
            }
        }

        let args: [String: Any] = [
            "url": url.absoluteString,
            "method": request.httpMethod ?? "GET",
            "headers": safeHeaders,
            "bodyBase64": request.httpBody?.base64EncodedString() ?? ""
        ]

        return await withCheckedContinuation { continuation in
            let hasResumed = LockedFlag()
            let finish: (Result<Any, Error>) -> Void = { result in
                guard hasResumed.claim() else { return }
                switch result {
                case .success(let value):
                    continuation.resume(returning: WebViewFetchHelpers.decode(value: value))
                case .failure:
                    continuation.resume(returning: nil)
                }
            }

            view.callAsyncJavaScript(
                WebViewFetchHelpers.pageFetchScript,
                arguments: args,
                in: nil,
                in: .page
            ) { result in
                finish(result)
            }

            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 18_000_000_000)
                guard hasResumed.claim() else { return }
                continuation.resume(returning: nil)
            }
        }
    }
}

#else

public final class WebViewFetchService: NSObject, @unchecked Sendable {
    public static let shared = WebViewFetchService()
    private override init() { super.init() }
    public static func fetchSync(_ request: URLRequest, timeout: TimeInterval = 36) -> [String: Any]? { nil }
    public static func fetchDataSync(_ request: URLRequest, timeout: TimeInterval = 36) -> Data? { nil }
    public func fetchData(_ request: URLRequest) async -> Data? { nil }
    public func enqueue(_ request: URLRequest) async -> [String: Any]? { nil }
    public func resetSession() {}
}

#endif
