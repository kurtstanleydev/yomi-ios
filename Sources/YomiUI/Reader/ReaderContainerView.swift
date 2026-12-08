import SwiftUI
import YomiCore
import YomiDatabase
import YomiDownload
import YomiExtensions
import YomiReader
import YomiSync

#if canImport(UIKit)
import UIKit

public struct ReaderContainerView: View {
    public let manga: Manga
    @State public var chapter: Chapter
    @Environment(\.dismiss) private var dismiss

    @State private var pages: [ReaderPage] = []
    @State private var currentPage: Int = 0
    @State private var isHUDVisible: Bool = true
    @State private var viewer: MangaViewer = .defaultViewer
    @State private var isAutocropEnabled: Bool = false
    @State private var isInvertColorsEnabled: Bool = false
    @State private var customBrightness: CGFloat = 1.0
    @State private var tapZoneLayout: TapZoneLayout = .leftRight
    @State private var isLoading: Bool = true
    @State private var errorMessage: String? = nil
    @State private var localSource: (any SourceProtocol)? = nil
    /// Set after an in-reader source migration. The immutable `manga` value still carries the
    /// old source ID, so page loading and chapter navigation must prefer this live source.
    @State private var sourceOverride: (any SourceProtocol)? = nil
    @State private var migratedManga: Manga? = nil
    @State private var allChapters: [Chapter] = []
    @State private var isBookmarked: Bool = false
    @State private var pageLoadGeneration: Int = 0
    @State private var pageLoadTask: Task<Void, Never>?
    @State private var completedChapterID: Int64?
    @State private var hasInitialized: Bool = false
    @State private var boundaryNotice: String?

    private let chapterRepo = ChapterRepository()
    private let trackRepo = TrackRepository()
    private let downloadManager = DownloadManager.shared
    private let extensionManager = ExtensionManager.shared
    private let cloudSync = CloudSyncCoordinator.shared
    private let privacyManager = PrivacyManager.shared

    public init(manga: Manga, chapter: Chapter) {
        self.manga = manga
        self._chapter = State(initialValue: chapter)

        let defaults = UserDefaults.standard
        let savedViewer = defaults.object(forKey: "yomi.reader.defaultViewer") as? Int
        let resolvedViewer: MangaViewer = manga.viewer != .defaultViewer
            ? manga.viewer
            : (savedViewer.flatMap(MangaViewer.init(rawValue:)) ?? .defaultViewer)

        let savedTapZone = defaults.object(forKey: "yomi.reader.tapZones") as? Int
        let resolvedTapZone = savedTapZone.flatMap(TapZoneLayout.init(rawValue:)) ?? .leftRight

        self._viewer = State(initialValue: resolvedViewer)
        self._isAutocropEnabled = State(initialValue: defaults.bool(forKey: "yomi.reader.autocrop"))
        self._isInvertColorsEnabled = State(initialValue: defaults.bool(forKey: "yomi.reader.invert"))
        self._customBrightness = State(
            initialValue: CGFloat(defaults.object(forKey: "yomi.reader.brightness") as? Double ?? 1.0)
        )
        self._tapZoneLayout = State(initialValue: resolvedTapZone)
        self._isBookmarked = State(initialValue: chapter.bookmark)
    }

    public var body: some View {
        readerContent
            .statusBarHidden(!isHUDVisible)
            .onAppear {
                guard !hasInitialized else { return }
                hasInitialized = true
                loadChapters()
                loadPages()
            }
            .onDisappear {
                pageLoadTask?.cancel()
            }
            .onChange(of: currentPage) { _, newPage in
                handlePageChanged(to: newPage)
            }
            .task(id: boundaryNotice) {
                guard boundaryNotice != nil else { return }
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) { boundaryNotice = nil }
            }
    }

    // MARK: - Persisted Preferences

    private var viewerPreference: Binding<MangaViewer> {
        Binding(
            get: { self.viewer },
            set: { self.viewer = $0; UserDefaults.standard.set($0.rawValue, forKey: "yomi.reader.defaultViewer") }
        )
    }

    private var autocropPreference: Binding<Bool> {
        Binding(
            get: { self.isAutocropEnabled },
            set: { self.isAutocropEnabled = $0; UserDefaults.standard.set($0, forKey: "yomi.reader.autocrop") }
        )
    }

    private var invertPreference: Binding<Bool> {
        Binding(
            get: { self.isInvertColorsEnabled },
            set: { self.isInvertColorsEnabled = $0; UserDefaults.standard.set($0, forKey: "yomi.reader.invert") }
        )
    }

    private var brightnessPreference: Binding<CGFloat> {
        Binding(
            get: { self.customBrightness },
            set: { self.customBrightness = $0; UserDefaults.standard.set(Double($0), forKey: "yomi.reader.brightness") }
        )
    }

    private var tapZonePreference: Binding<TapZoneLayout> {
        Binding(
            get: { self.tapZoneLayout },
            set: { self.tapZoneLayout = $0; UserDefaults.standard.set($0.rawValue, forKey: "yomi.reader.tapZones") }
        )
    }

    private var hasNextChapter: Bool {
        guard let idx = allChapters.firstIndex(where: { $0.id == chapter.id || $0.url == chapter.url }) else {
            return false
        }
        return idx > 0
    }

    // MARK: - Content

    @ViewBuilder
    private var readerContent: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if isLoading {
                ReaderLoadingStateView(
                    chapterTitle: chapter.displayTitle,
                    onClose: { dismiss() }
                )
            } else if !pages.isEmpty {
                readerSurface
                readerOverlay
            } else {
                ReaderEmptyStateView(
                    chapterTitle: chapter.displayTitle,
                    errorMessage: errorMessage,
                    isMangaDexSource: (migratedManga?.sourceId ?? manga.sourceId) == MangaDexSource.sourceId,
                    hasNextChapter: hasNextChapter,
                    onRetry: { loadPages() },
                    onNextChapter: { goToNextChapter() },
                    onSwitchSource: { switchSourceToMangaPill() },
                    onClose: { dismiss() }
                )
            }

            if let boundaryNotice {
                VStack {
                    Spacer()
                    Text(boundaryNotice)
                        .font(YomiFont.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.5))
                        .padding(.bottom, 120)
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
    }

    private var effectiveViewer: MangaViewer {
        guard viewer == .defaultViewer else { return viewer }
        return manga.viewer == .defaultViewer ? .vertical : manga.viewer
    }

    private var readerSurface: some View {
        ReaderBridgeView(
            pages: pages,
            loadGeneration: pageLoadGeneration,
            source: sourceOverride ?? localSource ?? extensionManager.getSource(id: manga.sourceId),
            viewer: effectiveViewer,
            isAutocropEnabled: isAutocropEnabled,
            isInvertColorsEnabled: isInvertColorsEnabled,
            customBrightness: customBrightness,
            tapZoneLayout: tapZoneLayout,
            currentPageIndex: $currentPage,
            onToggleHUD: {
                withAnimation(.easeInOut(duration: 0.18)) { isHUDVisible.toggle() }
            },
            onRequestNextChapter: { goToNextChapter() },
            onRequestPreviousChapter: { goToPreviousChapter() }
        )
        .ignoresSafeArea()
    }

    private var readerOverlay: some View {
        ReaderOverlayView(
            chapterTitle: chapter.displayTitle,
            mangaTitle: migratedManga?.title ?? manga.title,
            currentPage: $currentPage,
            totalPages: pages.count,
            isHUDVisible: $isHUDVisible,
            viewer: viewerPreference,
            isAutocropEnabled: autocropPreference,
            isInvertColorsEnabled: invertPreference,
            customBrightness: brightnessPreference,
            tapZoneLayout: tapZonePreference,
            isBookmarked: $isBookmarked,
            chapters: allChapters,
            currentChapterId: chapter.id,
            onSelectChapter: { selectChapter($0) },
            onToggleBookmark: { toggleBookmark() },
            onDismiss: { dismiss() },
            onNextChapter: { goToNextChapter() },
            onPreviousChapter: { goToPreviousChapter() }
        )
    }

    // MARK: - Page & Chapter Loading

    private func loadPages() {
        pageLoadTask?.cancel()
        pageLoadGeneration += 1
        let generation = pageLoadGeneration
        let originalUrl = chapter.url
        let requestedChapter = ReaderSessionHelper.canonicalizedChapter(chapter)
        let activeManga = migratedManga ?? manga

        isLoading = true
        localSource = nil
        pages = []
        errorMessage = nil

        pageLoadTask = Task { @MainActor in
            @MainActor func isCurrent() -> Bool {
                generation == pageLoadGeneration
                    && !Task.isCancelled
                    && (chapter.id == requestedChapter.id || chapter.url == originalUrl)
            }

            if let cbzURL = ReaderSessionHelper.resolveLocalCBZURL(
                manga: activeManga,
                chapter: requestedChapter,
                downloadManager: downloadManager
            ), let local = try? LocalCBZSource(archiveURL: cbzURL), !local.pages.isEmpty {
                guard isCurrent() else { return }
                self.localSource = local
                self.pages = local.pages
                self.currentPage = ReaderSessionHelper.initialPageIndex(
                    for: requestedChapter,
                    pageCount: local.pages.count
                )
                self.errorMessage = nil
                self.isLoading = false
                self.handlePageChanged(to: self.currentPage)
                return
            }

            do {
                if let src = sourceOverride ?? extensionManager.getSource(id: activeManga.sourceId) {
                    let fetchedPages = try await src.getPageList(chapter: requestedChapter)
                    guard isCurrent() else { return }
                    if !fetchedPages.isEmpty {
                        self.pages = fetchedPages
                        self.currentPage = ReaderSessionHelper.initialPageIndex(
                            for: requestedChapter,
                            pageCount: fetchedPages.count
                        )
                        self.errorMessage = nil
                    } else {
                        self.pages = []
                        self.errorMessage = "This chapter contains no hosted images on \(src.manifest.name)."
                    }
                } else {
                    guard isCurrent() else { return }
                    self.pages = []
                    self.errorMessage = "Source not found or uninstalled."
                }
            } catch {
                guard isCurrent() else { return }
                self.pages = []
                self.errorMessage = error.localizedDescription
            }
            self.isLoading = false
            self.handlePageChanged(to: self.currentPage)
        }
    }

    private func handlePageChanged(to newPage: Int) {
        guard !isLoading, !pages.isEmpty, let chId = chapter.id else { return }
        let isComplete = newPage >= pages.count - 1
        let effectiveRead = chapter.read || isComplete

        if isComplete {
            guard completedChapterID != chId else { return }
            completedChapterID = chId
            chapter.read = true
            if let idx = allChapters.firstIndex(where: { $0.id == chId }) {
                allChapters[idx].read = true
                allChapters[idx].lastPageRead = newPage
            }
        } else {
            chapter.lastPageRead = newPage
            if let idx = allChapters.firstIndex(where: { $0.id == chId }) {
                allChapters[idx].lastPageRead = newPage
            }
        }

        let chapterUrl = chapter.url
        let chapterNumber = chapter.chapterNumber
        let mangaUrl = migratedManga?.url ?? manga.url
        let mangaId = manga.id

        Task {
            guard !privacyManager.isIncognitoMode else { return }
            try? await chapterRepo.updateProgress(
                chapterId: chId,
                lastPageRead: newPage,
                isRead: effectiveRead
            )
            cloudSync.recordProgress(
                mangaUrl: mangaUrl,
                chapterUrl: chapterUrl,
                page: newPage,
                isRead: effectiveRead
            )

            if isComplete {
                await MainActor.run {
                    if chapter.id == chId {
                        autoDownloadNextChapter(completedChapterId: chId)
                    }
                }
                if let mangaId {
                    await ReaderSessionHelper.syncAniListIfLinked(
                        mangaId: mangaId,
                        chapterNumber: chapterNumber,
                        trackRepo: trackRepo
                    )
                }
            }
        }
    }

    private func loadChapters() {
        guard let mangaId = manga.id else { return }
        Task { @MainActor in
            allChapters = (try? await chapterRepo.getChapters(forMangaId: mangaId)) ?? []
            if let refreshed = allChapters.first(where: { $0.id == chapter.id }) {
                chapter = refreshed
                isBookmarked = refreshed.bookmark
            }
        }
    }

    /// Honors Settings -> Downloads -> "Auto-download next chapter" using the remote source (never a local CBZ).
    private func autoDownloadNextChapter(completedChapterId: Int64) {
        let activeManga = migratedManga ?? manga
        guard chapter.id == completedChapterId,
              UserDefaults.standard.bool(forKey: "yomi.download.autoNext"),
              let mangaId = activeManga.id,
              let source = sourceOverride ?? extensionManager.getSource(id: activeManga.sourceId),
              let index = allChapters.firstIndex(where: { $0.id == chapter.id || $0.url == chapter.url }),
              index > 0 else {
            return
        }

        let nextChapter = allChapters[index - 1]
        guard !nextChapter.read,
              let chapterId = nextChapter.id,
              !downloadManager.isChapterDownloaded(chapterId: chapterId, mangaId: mangaId) else {
            return
        }
        downloadManager.enqueue(manga: activeManga, chapters: [nextChapter], source: source)
    }

    // MARK: - Chapter Navigation & Actions

    private func selectChapter(_ selected: Chapter) {
        chapter = selected
        isBookmarked = selected.bookmark
        completedChapterID = nil
        currentPage = 0
        loadPages()
        if !allChapters.contains(where: { $0.id == selected.id }) {
            loadChapters()
        }
    }

    private func toggleBookmark() {
        guard let chapterId = chapter.id else { return }
        let newValue = !isBookmarked
        isBookmarked = newValue
        chapter.bookmark = newValue
        if let index = allChapters.firstIndex(where: { $0.id == chapterId }) {
            allChapters[index].bookmark = newValue
        }

        Task {
            try? await chapterRepo.setBookmark(chapterId: chapterId, isBookmarked: newValue)
        }
    }

    private func goToNextChapter() {
        navigateChapter(delta: -1, boundaryText: "You are on the latest chapter")
    }

    private func goToPreviousChapter() {
        navigateChapter(delta: 1, boundaryText: "You are on the first chapter")
    }

    private func navigateChapter(delta: Int, boundaryText: String) {
        Task { @MainActor in
            if allChapters.isEmpty, let mangaId = manga.id {
                allChapters = (try? await chapterRepo.getChapters(forMangaId: mangaId)) ?? []
            }
            guard let currentIdx = allChapters.firstIndex(where: { $0.id == chapter.id || $0.url == chapter.url }) else {
                return
            }
            let targetIdx = currentIdx + delta
            guard allChapters.indices.contains(targetIdx) else {
                withAnimation(.easeOut(duration: 0.18)) { boundaryNotice = boundaryText }
                return
            }
            selectChapter(allChapters[targetIdx])
        }
    }

    private func switchSourceToMangaPill() {
        isLoading = true
        let snapshotChapter = chapter
        Task {
            do {
                if let outcome = try await ReaderSessionHelper.migrateToMangaPill(
                    manga: manga,
                    currentChapter: snapshotChapter,
                    chapterRepo: chapterRepo
                ) {
                    await MainActor.run {
                        self.migratedManga = outcome.migratedManga
                        self.sourceOverride = outcome.source
                        self.allChapters = outcome.chapters
                        self.chapter = outcome.targetChapter
                        self.isBookmarked = outcome.targetChapter.bookmark
                        self.completedChapterID = nil
                        self.currentPage = 0
                        self.loadPages()
                    }
                    return
                }
                await MainActor.run {
                    self.errorMessage = "Could not locate matching manga on MangaPill. Try searching in Sources."
                    self.isLoading = false
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = "Failed to switch source: \(error.localizedDescription)"
                    self.isLoading = false
                }
            }
        }
    }
}
#else
public struct ReaderContainerView: View {
    public init(manga: Manga, chapter: Chapter) {}
    public var body: some View {
        Text("Reader is only supported on iOS")
    }
}
#endif
