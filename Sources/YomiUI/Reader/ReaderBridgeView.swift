import SwiftUI
import YomiCore
import YomiReader

#if canImport(UIKit)
import UIKit

// MARK: - UIViewControllerRepresentable Bridge

struct ReaderBridgeView: UIViewControllerRepresentable {
    let pages: [ReaderPage]
    let loadGeneration: Int
    let source: (any SourceProtocol)?
    let viewer: MangaViewer
    let isAutocropEnabled: Bool
    let isInvertColorsEnabled: Bool
    let customBrightness: CGFloat
    let tapZoneLayout: TapZoneLayout
    @Binding var currentPageIndex: Int

    let onToggleHUD: () -> Void
    let onRequestNextChapter: () -> Void
    let onRequestPreviousChapter: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> ReaderViewController {
        let vc = ReaderViewController()
        vc.source = source
        vc.delegate = context.coordinator
        vc.pages = pages
        vc.viewer = viewer
        vc.isAutocropEnabled = isAutocropEnabled
        vc.isInvertColorsEnabled = isInvertColorsEnabled
        vc.customBrightness = customBrightness
        vc.tapZoneLayout = tapZoneLayout

        let clampedInitial = pages.isEmpty ? 0 : max(0, min(currentPageIndex, pages.count - 1))
        context.coordinator.appliedGeneration = loadGeneration
        context.coordinator.lastReportedPageIndex = clampedInitial
        if clampedInitial > 0 {
            context.coordinator.pendingInitialPage = clampedInitial
            vc.scrollToPage(index: clampedInitial, animated: false)
            DispatchQueue.main.async {
                guard let pending = context.coordinator.pendingInitialPage else { return }
                context.coordinator.pendingInitialPage = nil
                vc.scrollToPage(index: pending, animated: false)
            }
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: ReaderViewController, context: Context) {
        context.coordinator.parent = self
        uiViewController.source = source

        if uiViewController.viewer != viewer {
            uiViewController.viewer = viewer
        }
        if uiViewController.isAutocropEnabled != isAutocropEnabled {
            uiViewController.isAutocropEnabled = isAutocropEnabled
        }
        if uiViewController.isInvertColorsEnabled != isInvertColorsEnabled {
            uiViewController.isInvertColorsEnabled = isInvertColorsEnabled
        }
        if uiViewController.customBrightness != customBrightness {
            uiViewController.customBrightness = customBrightness
        }
        uiViewController.tapZoneLayout = tapZoneLayout

        // Synchronize page list in O(1) via monotonic chapter load generation.
        if context.coordinator.appliedGeneration != loadGeneration {
            context.coordinator.appliedGeneration = loadGeneration
            let targetPage = pages.isEmpty ? 0 : max(0, min(currentPageIndex, pages.count - 1))
            context.coordinator.lastReportedPageIndex = targetPage
            uiViewController.pages = pages
            if !pages.isEmpty && uiViewController.isViewLoaded {
                uiViewController.scrollToPage(index: targetPage, animated: false)
            }
            return
        }

        // Apply any deferred initial resume page once the UIKit view hierarchy finishes loading.
        if let pending = context.coordinator.pendingInitialPage, !pages.isEmpty, uiViewController.isViewLoaded {
            context.coordinator.pendingInitialPage = nil
            uiViewController.scrollToPage(index: min(pending, pages.count - 1), animated: false)
            return
        }

        // Only scroll UIKit when SwiftUI changed `currentPageIndex` externally (e.g., HUD scrubber),
        // never snapping back against in-flight UIKit scroll delegate updates.
        if currentPageIndex != context.coordinator.lastReportedPageIndex,
           uiViewController.currentPageIndex != currentPageIndex,
           !pages.isEmpty,
           uiViewController.isViewLoaded {
            let clamped = max(0, min(currentPageIndex, pages.count - 1))
            context.coordinator.lastReportedPageIndex = clamped
            uiViewController.scrollToPage(index: clamped, animated: false)
        }
    }

    final class Coordinator: NSObject, ReaderViewControllerDelegate {
        var parent: ReaderBridgeView
        var appliedGeneration: Int = -1
        var lastReportedPageIndex: Int = 0
        var pendingInitialPage: Int?

        init(_ parent: ReaderBridgeView) {
            self.parent = parent
        }

        func readerViewController(_ controller: ReaderViewController, didChangePage pageIndex: Int, totalPages: Int) {
            DispatchQueue.main.async {
                self.lastReportedPageIndex = pageIndex
                if self.parent.currentPageIndex != pageIndex {
                    self.parent.currentPageIndex = pageIndex
                }
            }
        }

        func readerViewControllerDidToggleHUD(_ controller: ReaderViewController) {
            DispatchQueue.main.async {
                self.parent.onToggleHUD()
            }
        }

        func readerViewControllerRequestsNextChapter(_ controller: ReaderViewController) {
            DispatchQueue.main.async {
                self.parent.onRequestNextChapter()
            }
        }

        func readerViewControllerRequestsPreviousChapter(_ controller: ReaderViewController) {
            DispatchQueue.main.async {
                self.parent.onRequestPreviousChapter()
            }
        }
    }
}
#endif
