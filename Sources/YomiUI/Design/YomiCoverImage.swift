import SwiftUI
import YomiExtensions
#if canImport(UIKit)
import UIKit
#endif

/// Standardized manga cover renderer with downsampling, custom CDN referer support,
/// in-memory caching, cancellation hygiene, and minimalist placeholder state.
public struct YomiCoverImage: View {
    public let urlString: String?
    public let title: String
    public let cornerRadius: CGFloat
    public let sourceId: Int64?
    public let referer: String?

    private static let coverTargetSize = CGSize(width: 240, height: 340)

    #if canImport(UIKit)
    @State private var loadedImage: UIImage?
    @State private var isLoading: Bool = false
    #endif

    public init(
        urlString: String?,
        title: String,
        cornerRadius: CGFloat = 6,
        sourceId: Int64? = nil,
        referer: String? = nil
    ) {
        self.urlString = urlString
        self.title = title
        self.cornerRadius = cornerRadius
        self.sourceId = sourceId
        self.referer = referer
    }

    private var resolvedReferer: String? {
        if let referer, !referer.isEmpty { return referer }
        guard let sourceId else { return nil }
        return ExtensionManager.shared.getSource(id: sourceId)?.manifest.baseUrl
    }

    public var body: some View {
        ZStack {
            #if canImport(UIKit)
            if let loadedImage {
                Image(uiImage: loadedImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else if isLoading {
                placeholder
                    .overlay(ProgressView().tint(YomiTheme.textTertiary).scaleEffect(0.65))
            } else {
                placeholder
            }
            #else
            AsyncImage(url: URL(string: urlString ?? "")) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: .fill)
                case .failure:
                    placeholder
                case .empty:
                    placeholder.overlay(ProgressView().tint(YomiTheme.textTertiary).scaleEffect(0.65))
                @unknown default:
                    placeholder
                }
            }
            #endif
        }
        .background(YomiTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(YomiTheme.border, lineWidth: 0.5)
        )
        #if canImport(UIKit)
        .task(id: urlString) {
            guard let urlString, !urlString.isEmpty else {
                loadedImage = nil
                isLoading = false
                return
            }

            let key = YomiImageCache.shared.cacheKey(for: urlString, targetSize: Self.coverTargetSize)
            if let cached = YomiImageCache.shared.image(for: key) {
                loadedImage = cached
                isLoading = false
                return
            }

            loadedImage = nil
            isLoading = true
            let img = await YomiImageCache.shared.loadImage(
                from: urlString,
                referer: resolvedReferer,
                targetSize: Self.coverTargetSize
            )
            guard !Task.isCancelled else { return }

            withAnimation(.easeIn(duration: 0.16)) {
                loadedImage = img
                isLoading = false
            }
        }
        #endif
    }

    private var placeholder: some View {
        ZStack {
            YomiTheme.elevatedSurface
            Image(systemName: "book.closed")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(YomiTheme.textTertiary)
        }
    }
}
