import Foundation
import CoreGraphics
import YomiCore

#if canImport(UIKit)
import UIKit

public final class ReaderCollectionViewCell: UICollectionViewCell {
    public static let reuseIdentifier = "ReaderCollectionViewCell"

    public let zoomScrollView = ZoomablePageScrollView()
    public let webtoonImageView = TiledImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let pageLabel = UILabel()
    private let retryButton = UIButton(type: .system)

    public var onRetry: (() -> Void)?
    public private(set) var boundPageIndex: Int?
    private var isWebtoonMode: Bool = false

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupViews()
    }

    private func setupViews() {
        backgroundColor = .black
        contentView.backgroundColor = .black

        // Webtoon CATiledLayer image view (seamless top-to-bottom stitching without GPU RAM spikes)
        webtoonImageView.clipsToBounds = true
        webtoonImageView.isHidden = true
        contentView.addSubview(webtoonImageView)

        // Paged zoom scroll view
        zoomScrollView.isHidden = false
        contentView.addSubview(zoomScrollView)

        // Spinner
        spinner.color = .white
        spinner.hidesWhenStopped = true
        contentView.addSubview(spinner)

        // Page number badge
        pageLabel.textColor = .white.withAlphaComponent(0.6)
        pageLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        pageLabel.textAlignment = .center
        pageLabel.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        pageLabel.layer.cornerRadius = 8
        pageLabel.clipsToBounds = true
        contentView.addSubview(pageLabel)

        // Retry button
        var retryConfig = UIButton.Configuration.plain()
        retryConfig.title = "Tap to Retry"
        retryConfig.image = UIImage(systemName: "arrow.clockwise")
        retryConfig.imagePadding = 6
        retryConfig.baseForegroundColor = .white
        retryConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = .systemFont(ofSize: 13, weight: .semibold)
            return outgoing
        }
        retryButton.configuration = retryConfig
        retryButton.backgroundColor = UIColor.white.withAlphaComponent(0.14)
        retryButton.layer.cornerRadius = 18
        retryButton.layer.borderWidth = 1
        retryButton.layer.borderColor = UIColor.white.withAlphaComponent(0.20).cgColor
        retryButton.clipsToBounds = true
        retryButton.isHidden = true
        retryButton.accessibilityLabel = "Retry loading page"
        retryButton.addTarget(self, action: #selector(didTapRetry), for: .touchUpInside)
        contentView.addSubview(retryButton)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        zoomScrollView.frame = contentView.bounds
        webtoonImageView.frame = contentView.bounds
        spinner.center = CGPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
        retryButton.frame = CGRect(
            x: (contentView.bounds.width - 156) / 2,
            y: (contentView.bounds.height - 42) / 2,
            width: 156,
            height: 42
        )
        pageLabel.frame = CGRect(
            x: contentView.bounds.width - 60,
            y: contentView.bounds.height - 35,
            width: 50,
            height: 24
        )
    }

    public override func prepareForReuse() {
        super.prepareForReuse()
        boundPageIndex = nil
        pageLabel.text = nil
        zoomScrollView.configure(with: nil)
        webtoonImageView.image = nil
        spinner.stopAnimating()
        retryButton.isHidden = true
        onRetry = nil
    }

    /// Configures the cell with an already-decoded (and optionally pre-autocropped) page image.
    public func configure(
        page: ReaderPage,
        image: UIImage?,
        isLoading: Bool,
        isWebtoon: Bool,
        autocrop: Bool
    ) {
        self.isWebtoonMode = isWebtoon
        self.boundPageIndex = page.index
        pageLabel.text = "\(page.index + 1)"

        if isLoading {
            spinner.startAnimating()
            retryButton.isHidden = true
            zoomScrollView.configure(with: nil)
            webtoonImageView.image = nil
        } else if let finalImage = image {
            spinner.stopAnimating()
            retryButton.isHidden = true

            if isWebtoon {
                zoomScrollView.isHidden = true
                webtoonImageView.isHidden = false
                webtoonImageView.image = finalImage
            } else {
                zoomScrollView.isHidden = false
                webtoonImageView.isHidden = true
                zoomScrollView.configure(with: finalImage)
            }
        } else {
            spinner.stopAnimating()
            retryButton.isHidden = false
            zoomScrollView.configure(with: nil)
            webtoonImageView.image = nil
        }
    }

    @objc private func didTapRetry() {
        onRetry?()
    }
}
#endif
