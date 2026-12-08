import SwiftUI
import YomiCore
import YomiDatabase
import YomiDownload
import YomiExtensions

/// Editorial manga detail view designed for instant reading and clear chapter management.
public struct MangaDetailView: View {
    @State public var manga: Manga
    @State private var chapters: [Chapter] = []
    @State private var isLoadingChapters: Bool = false
    @State private var isInLibrary: Bool = false
    @State private var activeChapterForReading: Chapter?
    @State private var isShowingTrackingSheet: Bool = false
    @State private var isShowingCategorySheet: Bool = false
    @State private var isSynopsisExpanded: Bool = false
    @State private var chapterFilter: MangaChapterFilter = .all
    @State private var chapterSort: MangaChapterSort = .newest
    @State private var chapterSearch: String = ""
    @State private var isShowingChapterSearch: Bool = false
    @State private var downloadedChapterIds: Set<Int64> = []
    @State private var errorMessage: String?
    @State private var isShowingMarkAllConfirmation: Bool = false
    @State private var isSourceAvailable: Bool = true
    @State private var downloadManager = DownloadManager.shared

    private let mangaRepo = MangaRepository()
    private let chapterRepo = ChapterRepository()
    private let extensionManager = ExtensionManager.shared

    public init(manga: Manga) {
        self._manga = State(initialValue: manga)
        self._isInLibrary = State(initialValue: manga.inLibrary)
    }

    private var visibleChapters: [Chapter] {
        var items = chapters

        switch chapterFilter {
        case .all:
            break
        case .unread:
            items = items.filter { !$0.read }
        case .bookmarked:
            items = items.filter(\.bookmark)
        case .downloaded:
            items = items.filter { chapter in
                guard let id = chapter.id else { return false }
                return downloadedChapterIds.contains(id)
            }
        }

        let query = chapterSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            items = items.filter {
                $0.displayTitle.localizedCaseInsensitiveContains(query)
                    || ($0.scanlator?.localizedCaseInsensitiveContains(query) ?? false)
            }
        }

        return items.sorted { lhs, rhs in
            let lhsNumber = lhs.chapterNumber >= 0 ? lhs.chapterNumber : Float(lhs.sourceOrder)
            let rhsNumber = rhs.chapterNumber >= 0 ? rhs.chapterNumber : Float(rhs.sourceOrder)
            if lhsNumber == rhsNumber {
                return chapterSort == .newest ? lhs.sourceOrder > rhs.sourceOrder : lhs.sourceOrder < rhs.sourceOrder
            }
            return chapterSort == .newest ? lhsNumber > rhsNumber : lhsNumber < rhsNumber
        }
    }

    private var readCount: Int { chapters.filter(\.read).count }
    private var progressFraction: Double {
        guard !chapters.isEmpty else { return 0 }
        return Double(readCount) / Double(chapters.count)
    }

    /// Selects the lowest-numbered in-progress chapter, else lowest-numbered unread chapter,
    /// else the first chapter so "Start Reading" never drops users onto the newest spoiler chapter.
    private var resumeChapter: Chapter? {
        MangaDetailHelper.resumeChapter(from: chapters)
    }

    private var sourceName: String {
        if manga.sourceId == LocalComicImporter.localSourceId {
            return "Local Archive"
        }
        return extensionManager.getSource(id: manga.sourceId)?.manifest.name ?? "Custom Source"
    }

    private var resumeTitle: String {
        guard let resumeChapter else { return "No Chapters" }
        if resumeChapter.lastPageRead > 0 && !resumeChapter.read {
            return "Resume Ch. \(chapterNumberText(resumeChapter))"
        }
        return readCount > 0 ? "Continue Ch. \(chapterNumberText(resumeChapter))" : "Start Reading"
    }

    private var completedDownloadJobsCount: Int {
        downloadManager.queue.filter {
            if case .completed = $0.status { return true }
            return false
        }.count
    }

    public var body: some View {
        ZStack {
            YomiBackground(showsGlow: false)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    MangaDetailHeroView(
                        manga: manga,
                        sourceName: sourceName,
                        chapterCount: chapters.count
                    )

                    MangaDetailActionRow(
                        resumeTitle: resumeTitle,
                        canRead: !chapters.isEmpty,
                        isInLibrary: isInLibrary,
                        onResume: {
                            guard let resumeChapter else { return }
                            activeChapterForReading = resumeChapter
                        },
                        onToggleLibrary: { toggleLibrary() },
                        onDownloadUnread: { downloadAllUnread() },
                        onDownloadAll: { downloadAllChapters() }
                    )

                    if !isSourceAvailable {
                        MangaDetailSourceUnavailableBanner()
                    }

                    if let errorMessage {
                        MangaDetailErrorBanner(message: errorMessage) {
                            Task { await loadChapters(forceRefresh: true) }
                        }
                    }

                    if progressFraction > 0 {
                        MangaDetailProgressView(
                            readCount: readCount,
                            totalCount: chapters.count,
                            progressFraction: progressFraction
                        )
                    }

                    if let description = manga.description, !description.isEmpty {
                        MangaDetailSynopsisView(
                            description: description,
                            genres: manga.genres,
                            isExpanded: $isSynopsisExpanded
                        )
                    }

                    chaptersSection
                }
                .padding(.horizontal, YomiTheme.contentPadding)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .refreshable { await loadChapters(forceRefresh: true) }
        }
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                MangaDetailMoreMenu(
                    currentViewer: manga.viewer,
                    isInLibrary: isInLibrary,
                    onShowCategories: { isShowingCategorySheet = true },
                    onShowTracking: { isShowingTrackingSheet = true },
                    onSelectViewer: { setViewer($0) },
                    onRemoveFromLibrary: { toggleLibrary() }
                )
            }
        }
        .task { await loadChapters() }
        .onChange(of: completedDownloadJobsCount) { _, _ in
            downloadedChapterIds = downloadManager.downloadedChapterIDs()
        }
        .onChange(of: downloadManager.isProcessing) { _, isProcessing in
            if !isProcessing {
                downloadedChapterIds = downloadManager.downloadedChapterIDs()
            }
        }
        .sheet(isPresented: $isShowingCategorySheet) {
            if let mangaId = manga.id {
                MangaCategorySheet(mangaId: mangaId) {
                    Task { await loadChapters(forceRefresh: false) }
                }
            }
        }
        .sheet(isPresented: $isShowingTrackingSheet) {
            MangaTrackingSheet(manga: manga) {
                Task { await loadChapters(forceRefresh: false) }
            }
        }
        .confirmationDialog(
            "Mark all \(chapters.count) chapters as read?",
            isPresented: $isShowingMarkAllConfirmation,
            titleVisibility: .visible
        ) {
            Button("Mark All Read", role: .destructive) { markAllRead() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This changes reading progress flags only. Downloaded archives remain intact.")
        }
        .yomiFullScreenCover(item: $activeChapterForReading, onDismiss: {
            Task { await loadChapters(forceRefresh: false) }
        }) { chapter in
            ReaderContainerView(manga: manga, chapter: chapter)
        }
    }

    // MARK: - Subviews

    private var chaptersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Text("Chapters (\(chapters.count))")
                    .font(YomiFont.sectionTitle)
                    .foregroundStyle(YomiTheme.textPrimary)

                Spacer()

                if chapters.count > 10 {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            isShowingChapterSearch.toggle()
                            if !isShowingChapterSearch { chapterSearch = "" }
                        }
                    } label: {
                        Image(systemName: isShowingChapterSearch ? "xmark.circle.fill" : "magnifyingglass")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(isShowingChapterSearch ? YomiTheme.accentStrong : YomiTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Search chapters")
                }

                if !chapters.isEmpty {
                    Button {
                        isShowingMarkAllConfirmation = true
                    } label: {
                        Text("Mark All")
                            .font(YomiFont.caption.weight(.semibold))
                            .foregroundStyle(YomiTheme.accentStrong)
                    }
                }
            }
            .padding(.top, 8)

            if isShowingChapterSearch {
                YomiSearchField(text: $chapterSearch, placeholder: "Filter by chapter number or title")
            }

            if !chapters.isEmpty {
                MangaChapterFilterBar(filter: $chapterFilter, sort: $chapterSort)
            }

            if isLoadingChapters && chapters.isEmpty {
                VStack(spacing: 10) {
                    ForEach(0..<6, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(YomiTheme.surface)
                            .frame(height: 46)
                    }
                }
            } else if chapters.isEmpty {
                YomiEmptyState(
                    icon: "books.vertical",
                    title: "No Chapters Available",
                    message: "Pull down to refresh or check your network connection.",
                    actionTitle: "Refresh"
                ) {
                    Task { await loadChapters(forceRefresh: true) }
                }
            } else if visibleChapters.isEmpty {
                YomiEmptyState(
                    icon: "magnifyingglass",
                    title: "No Matching Chapters",
                    message: "Try clearing the search or switching filters.",
                    actionTitle: "Clear Filters"
                ) {
                    chapterFilter = .all
                    chapterSearch = ""
                }
            } else {
                let activeQueueStatuses = chapterDownloadStatuses()
                LazyVStack(spacing: 0) {
                    ForEach(visibleChapters, id: \.stableId) { chapter in
                        DetailChapterRow(
                            chapter: chapter,
                            isDownloaded: chapter.id.map { downloadedChapterIds.contains($0) } ?? false,
                            downloadStatus: chapter.id.flatMap { activeQueueStatuses[$0] },
                            onTap: { activeChapterForReading = chapter },
                            onToggleRead: { toggleChapterRead(chapter) },
                            onToggleBookmark: { toggleChapterBookmark(chapter) },
                            onDownload: { downloadChapter(chapter) }
                        )
                    }
                }
            }
        }
    }

    private func chapterDownloadStatuses() -> [Int64: DownloadStatus] {
        var result: [Int64: DownloadStatus] = [:]
        for job in downloadManager.queue where job.manga.id == manga.id {
            if let chapterId = job.chapter.id {
                result[chapterId] = job.status
            }
        }
        return result
    }

    // MARK: - Data Operations

    private func loadChapters(forceRefresh: Bool = true) async {
        if chapters.isEmpty { isLoadingChapters = true }

        var current = manga
        do {
            if let existing = try await mangaRepo.getManga(sourceId: current.sourceId, url: current.url) {
                current = existing
                manga = existing
                isInLibrary = existing.inLibrary
            } else if current.id == nil {
                let saved = try await mangaRepo.upsert(current)
                current = saved
                manga = saved
                isInLibrary = saved.inLibrary
            }
        } catch {
            errorMessage = error.localizedDescription
        }

        guard let mangaId = current.id else {
            isLoadingChapters = false
            return
        }

        if let local = try? await chapterRepo.getChapters(forMangaId: mangaId) {
            chapters = local
        }
        downloadedChapterIds = downloadManager.downloadedChapterIDs()
        if !chapters.isEmpty { isLoadingChapters = false }

        if current.sourceId == LocalComicImporter.localSourceId {
            isSourceAvailable = true
            isLoadingChapters = false
            return
        }

        guard forceRefresh, let source = extensionManager.getSource(id: current.sourceId) else {
            isSourceAvailable = extensionManager.getSource(id: current.sourceId) != nil
            isLoadingChapters = false
            return
        }

        isSourceAvailable = true
        errorMessage = nil

        do {
            if let freshDetails = try? await source.getMangaDetails(manga: current) {
                var merged = freshDetails
                merged.id = current.id
                merged.inLibrary = current.inLibrary
                merged.viewer = current.viewer
                merged.customThumbnailUrl = current.customThumbnailUrl
                if merged.thumbnailUrl?.isEmpty ?? true { merged.thumbnailUrl = current.thumbnailUrl }
                if merged.author?.isEmpty ?? true { merged.author = current.author }
                if merged.artist?.isEmpty ?? true { merged.artist = current.artist }
                if merged.description?.isEmpty ?? true { merged.description = current.description }
                if merged.genres.isEmpty { merged.genres = current.genres }
                if let saved = try? await mangaRepo.upsert(merged) {
                    manga = saved
                    current = saved
                }
            }

            let freshChapters = try await source.getChapterList(manga: current)
            if !freshChapters.isEmpty {
                _ = try await chapterRepo.syncChapters(freshChapters, forMangaId: mangaId)
                chapters = (try? await chapterRepo.getChapters(forMangaId: mangaId)) ?? freshChapters
            } else if chapters.isEmpty {
                errorMessage = "Source returned no chapters."
            }
        } catch {
            if !(error is CancellationError) {
                errorMessage = error.localizedDescription
            }
        }

        downloadedChapterIds = downloadManager.downloadedChapterIDs()
        isLoadingChapters = false
    }

    private func toggleLibrary() {
        let newValue = !isInLibrary
        isInLibrary = newValue
        manga.inLibrary = newValue
        Task {
            if manga.id == nil, let saved = try? await mangaRepo.upsert(manga) {
                manga = saved
            }
            guard let mangaId = manga.id else { return }
            try? await mangaRepo.setInLibrary(mangaId: mangaId, inLibrary: newValue)
        }
    }

    private func toggleChapterRead(_ chapter: Chapter) {
        guard let chapterId = chapter.id else { return }
        let newStatus = !chapter.read
        if let index = chapters.firstIndex(where: { $0.id == chapterId }) {
            chapters[index].read = newStatus
        }
        Task {
            try? await chapterRepo.updateProgress(
                chapterId: chapterId,
                lastPageRead: chapter.lastPageRead,
                isRead: newStatus,
                logHistory: false
            )
        }
    }

    private func toggleChapterBookmark(_ chapter: Chapter) {
        guard let chapterId = chapter.id else { return }
        let newBookmark = !chapter.bookmark
        if let index = chapters.firstIndex(where: { $0.id == chapterId }) {
            chapters[index].bookmark = newBookmark
        }
        Task {
            try? await chapterRepo.setBookmark(chapterId: chapterId, isBookmarked: newBookmark)
        }
    }

    private func markAllRead() {
        guard let mangaId = manga.id else { return }
        Task {
            try? await chapterRepo.markAllChaptersRead(forMangaId: mangaId)
            await loadChapters(forceRefresh: false)
        }
    }

    private func setViewer(_ viewer: MangaViewer) {
        manga.viewer = viewer
        guard let mangaId = manga.id else { return }
        Task {
            try? await mangaRepo.updateViewer(mangaId: mangaId, viewer: viewer)
        }
    }

    private func downloadChapter(_ chapter: Chapter) {
        guard let source = extensionManager.getSource(id: manga.sourceId) else { return }
        downloadManager.enqueue(manga: manga, chapters: [chapter], source: source)
    }

    private func downloadAllUnread() {
        guard let source = extensionManager.getSource(id: manga.sourceId) else { return }
        let unread = chapters.filter { !$0.read && !($0.id.map { downloadedChapterIds.contains($0) } ?? false) }
        guard !unread.isEmpty else { return }
        downloadManager.enqueue(manga: manga, chapters: unread, source: source)
    }

    private func downloadAllChapters() {
        guard let source = extensionManager.getSource(id: manga.sourceId) else { return }
        downloadManager.enqueue(manga: manga, chapters: chapters, source: source)
    }

    private func chapterNumberText(_ chapter: Chapter) -> String {
        guard chapter.chapterNumber >= 0 else { return "?" }
        return chapter.chapterNumber.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0f", chapter.chapterNumber)
            : String(format: "%.1f", chapter.chapterNumber)
    }
}
