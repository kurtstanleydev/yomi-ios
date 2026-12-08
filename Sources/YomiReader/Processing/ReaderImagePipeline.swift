import Foundation
import CoreGraphics
import YomiCore

#if canImport(UIKit)
import UIKit

/// Off-main-actor image download, retry, downsampling, and autocrop pipeline for the reader.
enum ReaderImagePipeline {
    static func cacheKey(for page: ReaderPage, autocrop: Bool) -> String {
        let base = page.localPath ?? page.imageUrl ?? page.url
        return autocrop ? "crop_\(base)" : base
    }

    static func fetchAndProcessImage(
        page: ReaderPage,
        source: (any SourceProtocol)?,
        targetSize: CGSize,
        displayScale: CGFloat,
        shouldAutocrop: Bool
    ) async -> UIImage? {
        let baseKey = cacheKey(for: page, autocrop: false)
        let finalKey = cacheKey(for: page, autocrop: shouldAutocrop)

        if let cached = ImageDownsampler.shared.cachedImage(
            forKey: finalKey,
            pointSize: targetSize,
            scale: displayScale
        ) {
            return cached
        }

        // If toggling autocrop on, reuse an already-decoded raw image before hitting the network.
        if shouldAutocrop,
           let cachedRaw = ImageDownsampler.shared.cachedImage(
               forKey: baseKey,
               pointSize: targetSize,
               scale: displayScale
           ) {
            return await runOffMain {
                let cropped = AutocropProcessor.cropBorders(from: cachedRaw)
                ImageDownsampler.shared.store(cropped, forKey: finalKey, pointSize: targetSize, scale: displayScale)
                return cropped
            }
        }

        guard let data = await fetchPageDataWithRetry(page: page, source: source), !data.isEmpty else {
            return nil
        }

        return await runOffMain {
            guard let downsampled = ImageDownsampler.shared.downsample(
                data: data,
                to: targetSize,
                scale: displayScale,
                cacheKey: baseKey
            ) else {
                return nil
            }
            guard shouldAutocrop else { return downsampled }
            let cropped = AutocropProcessor.cropBorders(from: downsampled)
            ImageDownsampler.shared.store(cropped, forKey: finalKey, pointSize: targetSize, scale: displayScale)
            return cropped
        }
    }

    /// Runs CPU-heavy ImageIO decode / autocrop off the main actor while propagating parent cancellation.
    private static func runOffMain(_ work: @escaping @Sendable () -> UIImage?) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let worker = Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard !Task.isCancelled else { return nil }
            return autoreleasepool { () -> UIImage? in
                work()
            }
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func fetchPageDataWithRetry(
        page: ReaderPage,
        source: (any SourceProtocol)?
    ) async -> Data? {
        if let localPath = page.localPath, FileManager.default.fileExists(atPath: localPath) {
            return try? Data(contentsOf: URL(fileURLWithPath: localPath))
        }
        guard let source else { return nil }

        let retryDelaysNs: [UInt64] = [400_000_000, 1_000_000_000]
        for attempt in 0...retryDelaysNs.count {
            if Task.isCancelled { return nil }
            do {
                let data = try await source.getImageData(page: page)
                if !data.isEmpty {
                    return data
                }
            } catch {
                if !shouldRetry(error: error) || attempt == retryDelaysNs.count {
                    print("[ReaderImagePipeline] Failed to load image at page \(page.index): \(error)")
                    return nil
                }
            }
            if attempt < retryDelaysNs.count {
                try? await Task.sleep(nanoseconds: retryDelaysNs[attempt])
            }
        }
        return nil
    }

    private static func shouldRetry(error: Error) -> Bool {
        if error is CancellationError { return false }
        if let yomiError = error as? YomiError {
            switch yomiError {
            case .cancelled, .cloudflareChallengeRequired, .sourceNotFound, .decryptionFailed:
                return false
            case .httpError(let code, _):
                return code == 408 || code == 429 || code >= 500
            default:
                return true
            }
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return false
        }
        return true
    }
}
#endif
