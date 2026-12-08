import Foundation
import CoreGraphics

#if canImport(UIKit)
import UIKit

/// Algorithms for detecting and removing empty whitespace or dark scan borders from manga pages.
public enum AutocropProcessor {
    /// Maximum dimension for the lightweight border-analysis canvas (<1 MB RAM even for 4K strips).
    private static let maxAnalysisDimension: Int = 512

    /// Analyzes image pixels on a downscaled canvas and returns a losslessly cropped image.
    public static func cropBorders(from image: UIImage) -> UIImage {
        guard let cgImage = image.cgImage else { return image }

        let fullWidth = cgImage.width
        let fullHeight = cgImage.height
        guard fullWidth > 20, fullHeight > 20 else { return image }

        let longestSide = max(fullWidth, fullHeight)
        let analysisScale = longestSide > maxAnalysisDimension
            ? CGFloat(maxAnalysisDimension) / CGFloat(longestSide)
            : 1.0
        let width = max(16, Int((CGFloat(fullWidth) * analysisScale).rounded()))
        let height = max(16, Int((CGFloat(fullHeight) * analysisScale).rounded()))

        let bytesPerPixel = 4
        let bytesPerRow = bytesPerPixel * width
        var rawData = [UInt8](repeating: 0, count: height * bytesPerRow)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &rawData,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            return image
        }

        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        func isBorderPixel(r: UInt8, g: UInt8, b: UInt8) -> Bool {
            (r > 240 && g > 240 && b > 240) || (r < 15 && g < 15 && b < 15)
        }

        let xStep = max(1, width / 64)
        let yStep = max(1, height / 64)

        func isRowEmpty(_ y: Int) -> Bool {
            let rowOffset = y * bytesPerRow
            for x in stride(from: 0, to: width, by: xStep) {
                let offset = rowOffset + (x * bytesPerPixel)
                if !isBorderPixel(r: rawData[offset], g: rawData[offset + 1], b: rawData[offset + 2]) {
                    return false
                }
            }
            return true
        }

        func isColEmpty(_ x: Int, top: Int, bottom: Int) -> Bool {
            for y in stride(from: top, through: bottom, by: yStep) {
                let offset = (y * bytesPerRow) + (x * bytesPerPixel)
                if !isBorderPixel(r: rawData[offset], g: rawData[offset + 1], b: rawData[offset + 2]) {
                    return false
                }
            }
            return true
        }

        var top = 0
        while top < height / 4 && isRowEmpty(top) {
            top += 1
        }

        var bottom = height - 1
        while bottom > (height * 3) / 4 && isRowEmpty(bottom) {
            bottom -= 1
        }

        var left = 0
        while left < width / 4 && isColEmpty(left, top: top, bottom: bottom) {
            left += 1
        }

        var right = width - 1
        while right > (width * 3) / 4 && isColEmpty(right, top: top, bottom: bottom) {
            right -= 1
        }

        let cropWidth = right - left + 1
        let cropHeight = bottom - top + 1
        let trimmedEnough = left > 1 || right < width - 2 || top > 1 || bottom < height - 2
        guard trimmedEnough, cropWidth > width / 2, cropHeight > height / 2 else {
            return image
        }

        let scaleX = CGFloat(fullWidth) / CGFloat(width)
        let scaleY = CGFloat(fullHeight) / CGFloat(height)
        let fullLeft = max(0, min(fullWidth - 1, Int(floor(CGFloat(left) * scaleX))))
        let fullTop = max(0, min(fullHeight - 1, Int(floor(CGFloat(top) * scaleY))))
        let fullRight = max(fullLeft + 1, min(fullWidth, Int(ceil(CGFloat(right + 1) * scaleX))))
        let fullBottom = max(fullTop + 1, min(fullHeight, Int(ceil(CGFloat(bottom + 1) * scaleY))))

        let cropRect = CGRect(
            x: fullLeft,
            y: fullTop,
            width: fullRight - fullLeft,
            height: fullBottom - fullTop
        )
        guard let croppedCG = cgImage.cropping(to: cropRect) else {
            return image
        }
        return UIImage(cgImage: croppedCG, scale: image.scale, orientation: image.imageOrientation)
    }
}
#endif
