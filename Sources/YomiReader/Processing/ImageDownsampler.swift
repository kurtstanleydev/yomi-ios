import Foundation
import CoreGraphics
import ImageIO
import YomiCore

#if canImport(UIKit)
import UIKit

/// High-performance image decoding and thumbnail generation using ImageIO sub-sampling.
public final class ImageDownsampler: @unchecked Sendable {
    public static let shared = ImageDownsampler()

    private let memoryCache = NSCache<NSString, UIImage>()
    private var memoryWarningObserver: NSObjectProtocol?

    private init() {
        memoryCache.totalCostLimit = 150 * 1024 * 1024 // 150 MB memory budget
        memoryCache.countLimit = 60
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.purgeMemory()
        }
    }

    deinit {
        if let observer = memoryWarningObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Looks up a previously decoded image from the 150 MB memory cache.
    public func cachedImage(forKey cacheKey: String, pointSize: CGSize, scale: CGFloat = 2.0) -> UIImage? {
        let key = makeCacheKey(identifier: cacheKey, pointSize: pointSize, scale: scale)
        return memoryCache.object(forKey: key)
    }

    /// Stores a processed image (such as an autocropped page) into the bounded memory cache.
    public func store(_ image: UIImage, forKey cacheKey: String, pointSize: CGSize, scale: CGFloat = 2.0) {
        let key = makeCacheKey(identifier: cacheKey, pointSize: pointSize, scale: scale)
        memoryCache.setObject(image, forKey: key, cost: Self.estimatedByteCost(of: image))
    }

    /// Downsamples raw image data to target bounding point size before memory decoding.
    public func downsample(
        data: Data,
        to pointSize: CGSize,
        scale: CGFloat = 2.0,
        cacheKey: String? = nil
    ) -> UIImage? {
        guard pointSize.width > 0, pointSize.height > 0, !data.isEmpty else {
            return nil
        }

        let resolvedScale = max(1.0, scale)
        let keyIdentifier = cacheKey ?? Self.fastContentFingerprint(for: data)
        let nsCacheKey = makeCacheKey(identifier: keyIdentifier, pointSize: pointSize, scale: resolvedScale)
        if let cached = memoryCache.object(forKey: nsCacheKey) {
            return cached
        }

        let imageSourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let imageSource = CGImageSourceCreateWithData(data as CFData, imageSourceOptions),
              CGImageSourceGetCount(imageSource) > 0 else {
            return nil
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]
        let pixelWidth = properties?[kCGImagePropertyPixelWidth] as? CGFloat
        let pixelHeight = properties?[kCGImagePropertyPixelHeight] as? CGFloat

        // Compute a bounded target size: viewport-aware, with a hard pixel budget so
        // 4K webtoon long strips can never allocate hundreds of MB at once.
        let targetPixelSize: CGSize
        if let pixelWidth = pixelWidth, let pixelHeight = pixelHeight, pixelWidth > 0, pixelHeight > 0 {
            targetPixelSize = ReaderImageSizing.targetPixelSize(
                nativeWidth: pixelWidth,
                nativeHeight: pixelHeight,
                viewport: pointSize,
                scale: resolvedScale
            )
        } else {
            let fallbackSide = max(pointSize.width, pointSize.height) * resolvedScale
            targetPixelSize = CGSize(width: fallbackSide, height: fallbackSide)
        }

        guard targetPixelSize.width > 0, targetPixelSize.height > 0 else {
            return nil
        }

        let maxDimensionInPixels = max(targetPixelSize.width, targetPixelSize.height)
        let downsampleOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimensionInPixels
        ]

        guard let downsampledImage = CGImageSourceCreateThumbnailAtIndex(
            imageSource,
            0,
            downsampleOptions as CFDictionary
        ) else {
            return nil
        }

        let image = UIImage(cgImage: downsampledImage)
        let cost = downsampledImage.bytesPerRow > 0
            ? downsampledImage.bytesPerRow * downsampledImage.height
            : downsampledImage.width * downsampledImage.height * 4
        memoryCache.setObject(image, forKey: nsCacheKey, cost: cost)
        return image
    }

    /// Clears cached thumbnails under memory pressure.
    public func purgeMemory() {
        memoryCache.removeAllObjects()
    }

    private func makeCacheKey(identifier: String, pointSize: CGSize, scale: CGFloat) -> NSString {
        let scaleTag = Int((max(1.0, scale) * 10).rounded())
        return "\(identifier)_\(Int(pointSize.width))x\(Int(pointSize.height))@\(scaleTag)" as NSString
    }

    private static func estimatedByteCost(of image: UIImage) -> Int {
        if let cg = image.cgImage {
            return cg.bytesPerRow > 0 ? cg.bytesPerRow * cg.height : cg.width * cg.height * 4
        }
        return Int(image.size.width * image.size.height * image.scale * image.scale * 4)
    }

    /// O(1) deterministic content fingerprint sampling prefix, middle, and suffix bytes.
    private static func fastContentFingerprint(for data: Data) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        let count = data.count
        let sampleLen = 64

        func mix(_ slice: Data) {
            for byte in slice {
                hash ^= UInt64(byte)
                hash &*= 1_099_511_628_211
            }
        }

        if count <= sampleLen * 3 {
            mix(data)
        } else {
            let midStart = (count - sampleLen) / 2
            mix(data.prefix(sampleLen))
            mix(data.subdata(in: midStart..<(midStart + sampleLen)))
            mix(data.suffix(sampleLen))
        }
        return "\(count)_\(hash)"
    }
}
#else
public final class ImageDownsampler: @unchecked Sendable {
    public static let shared = ImageDownsampler()
    public func purgeMemory() {}
}
#endif
