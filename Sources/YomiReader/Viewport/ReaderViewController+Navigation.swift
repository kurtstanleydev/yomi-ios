import Foundation
import CoreGraphics
import YomiCore

#if canImport(UIKit)
import UIKit

// MARK: - Gestures & Page Navigation

extension ReaderViewController: UIGestureRecognizerDelegate {
    func setupGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.numberOfTapsRequired = 1
        tap.cancelsTouchesInView = false
        tap.delegate = self
        view.addGestureRecognizer(tap)
        singleTapGesture = tap
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Never intercept UIControl taps (such as the cell's Retry button)
        !(touch.view is UIControl)
    }

    public func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === singleTapGesture
            && (otherGestureRecognizer as? UITapGestureRecognizer)?.numberOfTapsRequired == 2
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        let location = gesture.location(in: view)
        let action = TapZoneDetector.action(
            for: location,
            in: view.bounds,
            layout: tapZoneLayout,
            isRTL: viewer == .rightToLeft
        )
        switch action {
        case .previousPage:
            goToPreviousPage()
        case .nextPage:
            goToNextPage()
        case .toggleMenu:
            delegate?.readerViewControllerDidToggleHUD(self)
        }
    }

    public func goToNextPage() {
        if currentPageIndex < pages.count - 1 {
            scrollToPage(index: currentPageIndex + 1, animated: true)
        } else {
            delegate?.readerViewControllerRequestsNextChapter(self)
        }
    }

    public func goToPreviousPage() {
        if currentPageIndex > 0 {
            scrollToPage(index: currentPageIndex - 1, animated: true)
        } else {
            delegate?.readerViewControllerRequestsPreviousChapter(self)
        }
    }

    public func scrollToPage(index: Int, animated: Bool) {
        guard index >= 0 && index < pages.count else { return }
        let didChange = currentPageIndex != index
        currentPageIndex = index
        guard isViewLoaded, let cv = collectionView else {
            pendingScrollIndex = index
            return
        }

        let scrollPosition: UICollectionView.ScrollPosition = isVerticalLayout ? .top : .centeredHorizontally
        guard cv.bounds.width > 0, cv.bounds.height > 0,
              cv.numberOfSections > 0, cv.numberOfItems(inSection: 0) > index else {
            pendingScrollIndex = index
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isViewLoaded, let cv = self.collectionView else { return }
                if cv.bounds.width > 0, cv.bounds.height > 0,
                   cv.numberOfSections > 0, cv.numberOfItems(inSection: 0) > index {
                    self.pendingScrollIndex = nil
                    cv.scrollToItem(at: IndexPath(item: index, section: 0), at: scrollPosition, animated: animated)
                }
            }
            return
        }

        pendingScrollIndex = nil
        cv.scrollToItem(at: IndexPath(item: index, section: 0), at: scrollPosition, animated: animated)
        if didChange {
            delegate?.readerViewController(self, didChangePage: currentPageIndex, totalPages: pages.count)
        }
    }
}
#endif
