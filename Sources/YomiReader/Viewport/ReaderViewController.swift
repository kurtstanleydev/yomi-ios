import Foundation
import CoreGraphics
import YomiCore

#if canImport(UIKit)
import UIKit

public protocol ReaderViewControllerDelegate: AnyObject {
    func readerViewController(_ controller: ReaderViewController, didChangePage pageIndex: Int, totalPages: Int)
    func readerViewControllerDidToggleHUD(_ controller: ReaderViewController)
    func readerViewControllerRequestsNextChapter(_ controller: ReaderViewController)
    func readerViewControllerRequestsPreviousChapter(_ controller: ReaderViewController)
}

public final class ReaderViewController: UIViewController {
    public weak var delegate: ReaderViewControllerDelegate?

    public var pages: [ReaderPage] = [] {
        didSet {
            cancelAllInFlightLoads()
            loadGeneration &+= 1
            pageImages.removeAll()
            pageAspectRatios.removeAll()
            loadingIndices.removeAll()
            failedIndices.removeAll()
            pendingScrollIndex = nil
            currentPageIndex = 0
            if isViewLoaded {
                collectionView.collectionViewLayout.invalidateLayout()
                collectionView.reloadData()
            }
        }
    }

    public var viewer: MangaViewer = .defaultViewer {
        didSet {
            guard oldValue != viewer else { return }
            if isViewLoaded { configureLayout() }
        }
    }

    public var isAutocropEnabled: Bool = false {
        didSet {
            guard oldValue != isAutocropEnabled else { return }
            cancelAllInFlightLoads()
            loadGeneration &+= 1
            pageImages.removeAll()
            loadingIndices.removeAll()
            failedIndices.removeAll()
            if isViewLoaded { collectionView.reloadData() }
        }
    }

    public var tapZoneLayout: TapZoneLayout = .leftRight
    public var customBrightness: CGFloat = 1.0 {
        didSet {
            guard oldValue != customBrightness else { return }
            brightnessOverlay.alpha = max(0, min(0.9, 1.0 - customBrightness))
        }
    }
    public var isInvertColorsEnabled: Bool = false {
        didSet {
            guard oldValue != isInvertColorsEnabled, isViewLoaded else { return }
            applyInvertColors()
        }
    }

    public internal(set) var currentPageIndex: Int = 0
    public var source: (any SourceProtocol)?

    var collectionView: UICollectionView!
    let brightnessOverlay = UIView()
    var pageImages: [Int: UIImage] = [:]
    var pageAspectRatios: [Int: CGFloat] = [:]
    var loadingIndices: Set<Int> = []
    var failedIndices: Set<Int> = []
    var inFlightTasks: [Int: Task<Void, Never>] = [:]
    var isTransitioningSize: Bool = false
    var pendingScrollIndex: Int?
    var loadGeneration: Int = 0
    var singleTapGesture: UITapGestureRecognizer?

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setupCollectionView()
        setupBrightnessOverlay()
        setupGestures()
        applyInvertColors()
        brightnessOverlay.alpha = max(0, min(0.9, 1.0 - customBrightness))
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let pending = pendingScrollIndex,
           !pages.isEmpty,
           collectionView.bounds.width > 0,
           collectionView.bounds.height > 0 {
            pendingScrollIndex = nil
            scrollToPage(index: min(pending, pages.count - 1), animated: false)
        }
    }

    public override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil {
            cancelAllInFlightLoads()
        }
    }

    var isVerticalLayout: Bool {
        viewer == .webtoon || viewer == .vertical || viewer == .defaultViewer
    }

    var resolvedViewportSize: CGSize {
        if isViewLoaded && collectionView != nil && collectionView.bounds.width > 0 && collectionView.bounds.height > 0 {
            return collectionView.bounds.size
        }
        if isViewLoaded && view.bounds.width > 0 && view.bounds.height > 0 {
            return view.bounds.size
        }
        if let screenBounds = view.window?.windowScene?.screen.bounds, screenBounds.width > 0 {
            return screenBounds.size
        }
        return CGSize(width: 390, height: 844)
    }

    var resolvedDisplayScale: CGFloat {
        if let scale = view.window?.windowScene?.screen.scale, scale > 0 {
            return scale
        }
        return max(1.0, traitCollection.displayScale)
    }

    func cancelAllInFlightLoads() {
        for task in inFlightTasks.values { task.cancel() }
        inFlightTasks.removeAll()
    }

    private func applyInvertColors() {
        collectionView.layer.compositingFilter = isInvertColorsEnabled ? "differenceBlendMode" : nil
    }

    private func setupCollectionView() {
        let layout = UICollectionViewFlowLayout()
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        layout.sectionInset = .zero

        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .black
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.showsVerticalScrollIndicator = false
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.register(ReaderCollectionViewCell.self, forCellWithReuseIdentifier: ReaderCollectionViewCell.reuseIdentifier)
        view.addSubview(collectionView)
        configureLayout()
    }

    private func setupBrightnessOverlay() {
        brightnessOverlay.frame = view.bounds
        brightnessOverlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        brightnessOverlay.backgroundColor = .black
        brightnessOverlay.alpha = 0.0
        brightnessOverlay.isUserInteractionEnabled = false
        view.addSubview(brightnessOverlay)
    }

    public func configureLayout() {
        guard let layout = collectionView.collectionViewLayout as? UICollectionViewFlowLayout else { return }
        let targetPage = currentPageIndex

        switch viewer {
        case .webtoon:
            layout.scrollDirection = .vertical
            collectionView.isPagingEnabled = false
            collectionView.semanticContentAttribute = .unspecified
        case .rightToLeft:
            layout.scrollDirection = .horizontal
            collectionView.isPagingEnabled = true
            collectionView.semanticContentAttribute = .forceRightToLeft
        case .leftToRight:
            layout.scrollDirection = .horizontal
            collectionView.isPagingEnabled = true
            collectionView.semanticContentAttribute = .forceLeftToRight
        case .continuousHorizontal:
            layout.scrollDirection = .horizontal
            collectionView.isPagingEnabled = false
            collectionView.semanticContentAttribute = .unspecified
        case .defaultViewer, .vertical:
            layout.scrollDirection = .vertical
            collectionView.isPagingEnabled = true
            collectionView.semanticContentAttribute = .unspecified
        }

        layout.invalidateLayout()
        collectionView.reloadData()
        if !pages.isEmpty {
            scrollToPage(index: min(targetPage, pages.count - 1), animated: false)
        }
    }

    public override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        let current = currentPageIndex
        pageImages = pageImages.filter { $0.key == current }
        for (idx, task) in inFlightTasks where idx != current {
            task.cancel()
            inFlightTasks.removeValue(forKey: idx)
            loadingIndices.remove(idx)
        }
        ImageDownsampler.shared.purgeMemory()
    }

    public override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        let targetPage = currentPageIndex
        isTransitioningSize = true
        coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self, self.isViewLoaded, let cv = self.collectionView else { return }
            cv.collectionViewLayout.invalidateLayout()
        }) { [weak self] _ in
            guard let self else { return }
            self.isTransitioningSize = false
            guard self.isViewLoaded else { return }
            self.scrollToPage(index: targetPage, animated: false)
        }
    }
}
#endif
