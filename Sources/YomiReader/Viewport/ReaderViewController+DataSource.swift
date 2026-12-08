import Foundation
import CoreGraphics
import YomiCore

#if canImport(UIKit)
import UIKit

// MARK: - UICollectionViewDataSource & FlowLayout

extension ReaderViewController: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        pages.count
    }

    public func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: ReaderCollectionViewCell.reuseIdentifier,
            for: indexPath
        ) as! ReaderCollectionViewCell

        guard indexPath.item < pages.count else { return cell }

        let index = indexPath.item
        let page = pages[index]
        let isWebtoon = viewer == .webtoon

        var resolvedImage = pageImages[index]
        if resolvedImage == nil {
            let key = ReaderImagePipeline.cacheKey(for: page, autocrop: isAutocropEnabled)
            if let cached = ImageDownsampler.shared.cachedImage(
                forKey: key,
                pointSize: resolvedViewportSize,
                scale: resolvedDisplayScale
            ) {
                pageImages[index] = cached
                if cached.size.width > 0 {
                    pageAspectRatios[index] = cached.size.height / cached.size.width
                }
                resolvedImage = cached
            }
        }

        // Start loading BEFORE configuring the cell so newly dequeued pages show a spinner, not "Tap to Retry".
        if resolvedImage == nil && !loadingIndices.contains(index) && !failedIndices.contains(index) {
            loadPageImage(at: index, forceRetry: false)
        }

        let isLoading = resolvedImage == nil && loadingIndices.contains(index)
        cell.configure(
            page: page,
            image: resolvedImage,
            isLoading: isLoading,
            isWebtoon: isWebtoon,
            autocrop: isAutocropEnabled
        )

        cell.onRetry = { [weak self] in
            self?.retryPageImage(at: index)
        }

        prefetchAdjacentPages(around: index)
        return cell
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let viewport = resolvedViewportSize
        let width = max(viewport.width, 1)
        let height = max(viewport.height, 1)

        guard indexPath.item < pages.count else {
            return CGSize(width: width, height: height)
        }

        if viewer == .webtoon {
            if let aspect = pageAspectRatios[indexPath.item], aspect > 0 {
                return CGSize(width: width, height: max(1, width * aspect))
            }
            if let image = pageImages[indexPath.item], image.size.width > 0 {
                let aspect = image.size.height / image.size.width
                return CGSize(width: width, height: max(1, width * aspect))
            }
            return CGSize(width: width, height: max(1, height * 0.8))
        }

        return CGSize(width: width, height: height)
    }

    // MARK: - Prefetching & Image Loading

    private func retryPageImage(at index: Int) {
        guard index >= 0 && index < pages.count else { return }
        failedIndices.remove(index)
        if let cell = collectionView.cellForItem(at: IndexPath(item: index, section: 0)) as? ReaderCollectionViewCell {
            cell.configure(
                page: pages[index],
                image: nil,
                isLoading: true,
                isWebtoon: viewer == .webtoon,
                autocrop: isAutocropEnabled
            )
        }
        loadPageImage(at: index, forceRetry: true)
    }

    func loadPageImage(at index: Int, forceRetry: Bool = false) {
        guard index >= 0 && index < pages.count else { return }
        if !forceRetry && (loadingIndices.contains(index) || pageImages[index] != nil) {
            return
        }

        let page = pages[index]
        let hasLocalFile = page.localPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
        guard hasLocalFile || source != nil else {
            failedIndices.insert(index)
            return
        }

        inFlightTasks[index]?.cancel()
        failedIndices.remove(index)
        loadingIndices.insert(index)

        let generation = loadGeneration
        let src = source
        let targetSize = resolvedViewportSize
        let displayScale = resolvedDisplayScale
        let shouldAutocrop = isAutocropEnabled

        let task = Task { [weak self] in
            let decoded = await ReaderImagePipeline.fetchAndProcessImage(
                page: page,
                source: src,
                targetSize: targetSize,
                displayScale: displayScale,
                shouldAutocrop: shouldAutocrop
            )

            guard let self, self.loadGeneration == generation, !Task.isCancelled else { return }
            self.inFlightTasks.removeValue(forKey: index)
            self.loadingIndices.remove(index)

            let oldHeight = self.currentWebtoonHeight(for: index, width: max(self.resolvedViewportSize.width, 1))
            if let decoded {
                self.pageImages[index] = decoded
                self.failedIndices.remove(index)
                if decoded.size.width > 0 {
                    self.pageAspectRatios[index] = decoded.size.height / decoded.size.width
                }
            } else {
                self.failedIndices.insert(index)
            }

            self.applyLoadedPage(at: index, previousWebtoonHeight: oldHeight)
        }
        inFlightTasks[index] = task
    }

    private func applyLoadedPage(at index: Int, previousWebtoonHeight: CGFloat) {
        guard isViewLoaded, let cv = collectionView,
              cv.numberOfSections > 0, cv.numberOfItems(inSection: 0) > index,
              index < pages.count else {
            return
        }

        if let cell = cv.cellForItem(at: IndexPath(item: index, section: 0)) as? ReaderCollectionViewCell {
            cell.configure(
                page: pages[index],
                image: pageImages[index],
                isLoading: false,
                isWebtoon: viewer == .webtoon,
                autocrop: isAutocropEnabled
            )
        }

        guard viewer == .webtoon else { return }
        let width = max(resolvedViewportSize.width, 1)
        let newHeight = currentWebtoonHeight(for: index, width: width)
        let delta = newHeight - previousWebtoonHeight
        guard abs(delta) > 0.5 else { return }

        if index < currentPageIndex {
            UIView.performWithoutAnimation {
                cv.collectionViewLayout.invalidateLayout()
                cv.layoutIfNeeded()
                let adjustedY = max(0, cv.contentOffset.y + delta)
                cv.setContentOffset(CGPoint(x: cv.contentOffset.x, y: adjustedY), animated: false)
            }
        } else {
            cv.collectionViewLayout.invalidateLayout()
        }
    }

    private func currentWebtoonHeight(for index: Int, width: CGFloat) -> CGFloat {
        if let aspect = pageAspectRatios[index], aspect > 0 {
            return max(1, width * aspect)
        }
        return max(1, resolvedViewportSize.height * 0.8)
    }

    func prefetchAdjacentPages(around index: Int) {
        let prefetchIndices = [index + 1, index + 2, index + 3, index - 1]
        for idx in prefetchIndices {
            guard idx >= 0 && idx < pages.count else { continue }
            if pageImages[idx] == nil && !loadingIndices.contains(idx) && !failedIndices.contains(idx) {
                loadPageImage(at: idx, forceRetry: false)
            }
        }
    }

    // MARK: - UIScrollViewDelegate

    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isTransitioningSize, !pages.isEmpty,
              collectionView.bounds.width > 0, collectionView.bounds.height > 0 else {
            return
        }
        let visibleRect = CGRect(origin: collectionView.contentOffset, size: collectionView.bounds.size)
        let visiblePoint = CGPoint(x: visibleRect.midX, y: visibleRect.midY)
        if let indexPath = collectionView.indexPathForItem(at: visiblePoint), indexPath.item != currentPageIndex {
            currentPageIndex = indexPath.item
            pruneDistantPages(around: currentPageIndex)
            prefetchAdjacentPages(around: currentPageIndex)
            delegate?.readerViewController(self, didChangePage: currentPageIndex, totalPages: pages.count)
        }
    }

    /// Releases decoded images and cancels stale tasks outside the active window (±4 pages).
    func pruneDistantPages(around currentIndex: Int) {
        let keepWindow = 4
        let minIndex = max(0, currentIndex - keepWindow)
        let maxIndex = min(pages.count - 1, currentIndex + keepWindow)

        for key in pageImages.keys where key < minIndex || key > maxIndex {
            pageImages.removeValue(forKey: key)
        }
        for (idx, task) in inFlightTasks where idx < minIndex || idx > maxIndex {
            task.cancel()
            inFlightTasks.removeValue(forKey: idx)
            loadingIndices.remove(idx)
        }
    }
}
#endif
