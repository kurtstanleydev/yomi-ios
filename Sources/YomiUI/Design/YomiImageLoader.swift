import SwiftUI
import ImageIO
import YomiExtensions
#if canImport(UIKit)
import UIKit
public typealias YomiImage = UIImage
#elseif canImport(AppKit)
import AppKit
public typealias YomiImage = NSImage
#endif

/// High-performance, memory-efficient image cache and loader with automatic downsampling,
/// in-flight request deduplication, strict cancellation hygiene, and CDN referer header support.
public final class YomiImageCache: @unchecked Sendable {
    public static let shared = YomiImageCache()

    #if canImport(UIKit)
    private let cache = NSCache<NSString, UIImage>()
    private let inFlight = ImageInFlightStore()
    #endif
    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 6
        config.urlCache = URLCache(
            memoryCapacity: 20 * 1024 * 1024,
            diskCapacity: 150 * 1024 * 1024,
            diskPath: "yomi_cover_cache"
        )
        self.session = URLSession(configuration: config)

        #if canImport(UIKit)
        cache.countLimit = 180
        cache.totalCostLimit = 40 * 1024 * 1024 // 40 MB max in RAM

        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.cache.removeAllObjects()
        }
        #endif
    }

    public func cacheKey(for urlString: String, targetSize: CGSize = CGSize(width: 240, height: 340)) -> String {
        "\(urlString)-\(Int(targetSize.width))x\(Int(targetSize.height))"
    }

    #if canImport(UIKit)
    public func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    public func insertImage(_ image: UIImage, for key: String, cost: Int) {
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }
    #endif

    public func clear() {
        #if canImport(UIKit)
        cache.removeAllObjects()
        #endif
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    public func loadImage(
        from urlString: String,
        referer: String? = nil,
        targetSize: CGSize = CGSize(width: 320, height: 440)
    ) async -> YomiImage? {
        #if canImport(UIKit)
        guard !Task.isCancelled else { return nil }
        let key = cacheKey(for: urlString, targetSize: targetSize)
        if let cached = image(for: key) {
            return cached
        }

        return await inFlight.load(key: key) { [weak self] in
            guard let self else { return nil }
            return await self.fetchAndDecode(
                urlString: urlString,
                referer: referer,
                targetSize: targetSize,
                cacheKey: key
            )
        }
        #else
        return nil
        #endif
    }

    #if canImport(UIKit)
    private func fetchAndDecode(
        urlString: String,
        referer: String?,
        targetSize: CGSize,
        cacheKey: String
    ) async -> UIImage? {
        guard !Task.isCancelled else { return nil }

        // Fast-path locally imported comic covers (POSIX paths or file:// URLs) without network/WebKit.
        if let localFileURL = Self.localFileURL(from: urlString) {
            let downsampled: UIImage? = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                guard let data = try? Data(contentsOf: localFileURL), !data.isEmpty else { return nil }
                return Self.downsample(imageData: data, to: targetSize)
            }.value
            guard !Task.isCancelled, let downsampled else { return nil }
            let cost = downsampled.cgImage.map { $0.bytesPerRow * $0.height }
                ?? Int(targetSize.width * targetSize.height * 4)
            insertImage(downsampled, for: cacheKey, cost: cost)
            return downsampled
        }

        guard let rawURL = URL(string: urlString) else { return nil }
        let url = NetworkBridge.canonicalizeURL(rawURL)

        let request = makeImageRequest(url: url, referer: referer)
        var candidateData: Data?

        do {
            let (data, response) = try await session.data(for: request)
            guard !Task.isCancelled else { return nil }

            if let http = response as? HTTPURLResponse,
               (200..<400).contains(http.statusCode),
               !Self.isHTMLResponse(http, data: data) {
                candidateData = data
            } else {
                // Only fall back to WebKit when direct fetch was rejected/challenged and task is still active.
                guard !Task.isCancelled else { return nil }
                candidateData = await WebViewFetchService.shared.fetchData(request)
            }
        } catch {
            // Never escalate a scrolled-past cancellation into a hidden WebKit load.
            if Task.isCancelled || Self.isCancellationError(error) {
                return nil
            }
            candidateData = await WebViewFetchService.shared.fetchData(request)
        }

        guard !Task.isCancelled, let rawData = candidateData, !rawData.isEmpty else {
            return nil
        }

        // Perform ImageIO subsampling off the main actor.
        let downsampled: UIImage? = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            Self.downsample(imageData: rawData, to: targetSize)
        }.value

        guard !Task.isCancelled, let downsampled else { return nil }

        let cost: Int
        if let cgImage = downsampled.cgImage {
            cost = cgImage.bytesPerRow * cgImage.height
        } else {
            cost = Int(targetSize.width * targetSize.height * 4)
        }
        insertImage(downsampled, for: cacheKey, cost: cost)
        return downsampled
    }

    private func makeImageRequest(url: URL, referer: String?) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15

        if let resolvedReferer = NetworkBridge.defaultReferer(for: url, fallbackBaseUrl: referer) {
            request.setValue(NetworkBridge.sanitizeReferer(resolvedReferer), forHTTPHeaderField: "Referer")
        }

        request.setValue(NetworkBridge.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("image/webp,image/avif,image/jpeg,image/png,*/*;q=0.8", forHTTPHeaderField: "Accept")

        if let cookies = HTTPCookieStorage.shared.cookies(for: url), !cookies.isEmpty {
            for (k, v) in HTTPCookie.requestHeaderFields(with: cookies) {
                request.setValue(v, forHTTPHeaderField: k)
            }
        }

        return request
    }

    private static func localFileURL(from urlString: String) -> URL? {
        if urlString.hasPrefix("/") {
            return URL(fileURLWithPath: urlString)
        }
        if urlString.lowercased().hasPrefix("file://"), let url = URL(string: urlString), url.isFileURL {
            return url
        }
        return nil
    }

    private static func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }

    private static func isHTMLResponse(_ response: HTTPURLResponse, data: Data) -> Bool {
        if let contentType = response.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
           contentType.contains("text/html") {
            return true
        }
        guard data.count >= 15 else { return false }
        let prefix = String(decoding: data.prefix(64), as: UTF8.self).lowercased()
        return prefix.contains("<!doctype html") || prefix.contains("<html")
    }

    public static func downsample(imageData: Data, to targetSize: CGSize, scale: CGFloat = 2.0) -> UIImage? {
        let maxPixelSize = max(targetSize.width, targetSize.height) * scale
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]

        guard let source = CGImageSourceCreateWithData(imageData as CFData, options as CFDictionary) else {
            return imageData.count < 512_000 ? UIImage(data: imageData) : nil
        }

        let downsampleOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]

        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, downsampleOptions as CFDictionary) else {
            return imageData.count < 512_000 ? UIImage(data: imageData) : nil
        }

        return UIImage(cgImage: thumbnail)
    }
    #endif
}

#if canImport(UIKit)
/// Thread-safe, race-free waiter box bridging structured task cancellation with shared in-flight loads.
private final class ImageWaiterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UIImage?, Never>?
    private var isFinished = false

    var isCancelledOrFinished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isFinished
    }

    func attach(_ cont: CheckedContinuation<UIImage?, Never>) -> Bool {
        lock.lock()
        if isFinished {
            lock.unlock()
            cont.resume(returning: nil)
            return false
        }
        continuation = cont
        lock.unlock()
        return true
    }

    @discardableResult
    func finish(with image: UIImage?) -> Bool {
        lock.lock()
        guard !isFinished else {
            lock.unlock()
            return false
        }
        isFinished = true
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: image)
        return true
    }
}

/// Coalesces concurrent requests for the same cover key and cancels the underlying fetch
/// as soon as all waiting views disappear or cancel.
private actor ImageInFlightStore {
    private struct Entry {
        let task: Task<Void, Never>
        var waiters: [UUID: ImageWaiterBox]
    }

    private var entries: [String: Entry] = [:]

    func load(key: String, factory: @escaping @Sendable () async -> UIImage?) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let waiterId = UUID()
        let box = ImageWaiterBox()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard box.attach(continuation) else { return }
                Task {
                    await self.register(key: key, id: waiterId, box: box, factory: factory)
                }
            }
        } onCancel: {
            box.finish(with: nil)
            Task {
                await self.cancel(key: key, id: waiterId)
            }
        }
    }

    private func register(
        key: String,
        id: UUID,
        box: ImageWaiterBox,
        factory: @escaping @Sendable () async -> UIImage?
    ) {
        guard !box.isCancelledOrFinished else { return }
        if var existing = entries[key] {
            existing.waiters[id] = box
            entries[key] = existing
            return
        }

        let task = Task(priority: .userInitiated) {
            let image = await factory()
            await self.complete(key: key, image: image)
        }
        entries[key] = Entry(task: task, waiters: [id: box])
    }

    private func cancel(key: String, id: UUID) {
        guard var entry = entries[key] else { return }
        entry.waiters.removeValue(forKey: id)
        if entry.waiters.isEmpty {
            entry.task.cancel()
            entries.removeValue(forKey: key)
        } else {
            entries[key] = entry
        }
    }

    private func complete(key: String, image: UIImage?) {
        guard let entry = entries.removeValue(forKey: key) else { return }
        for box in entry.waiters.values {
            box.finish(with: image)
        }
    }
}
#endif
