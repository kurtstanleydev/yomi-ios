import SwiftUI
import YomiCore
import YomiDatabase
import YomiDownload

/// Minimalist offline download manager with queue controls and storage breakdown.
public struct DownloadsView: View {
    @State private var downloadManager = DownloadManager.shared
    @State private var groups: [DownloadedGroup] = []
    @State private var isLoading: Bool = true
    @State private var expandedGroups: Set<Int64> = []
    @State private var readerRequest: ReaderRequest?
    @State private var isShowingClearConfirmation: Bool = false
    @State private var errorMessage: String?

    private let mangaRepo = MangaRepository()
    private let chapterRepo = ChapterRepository()

    public init() {}

    private var activeJobs: [DownloadJob] {
        downloadManager.queue.filter { job in
            switch job.status {
            case .completed: return false
            case .queued, .downloading, .failed, .paused: return true
            }
        }
    }

    private var completedJobsCount: Int {
        downloadManager.queue.filter {
            if case .completed = $0.status { return true }
            return false
        }.count
    }

    private var totalChapters: Int { groups.reduce(0) { $0 + $1.chapters.count } }
    private var totalBytes: Int64 { groups.reduce(0) { $0 + $1.byteCount } }

    public var body: some View {
        ZStack {
            YomiBackground(showsGlow: false)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if !activeJobs.isEmpty {
                        queueSection
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(YomiFont.caption)
                            .foregroundStyle(YomiTheme.danger)
                    }

                    offlineSection

                    if totalChapters > 0 {
                        storageSummary
                    }
                }
                .padding(.horizontal, YomiTheme.contentPadding)
                .padding(.top, 10)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .refreshable { await loadDownloads() }
        }
        .navigationTitle("Downloads")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { Task { await loadDownloads() } } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    if !downloadManager.queue.isEmpty {
                        Button { downloadManager.clearFinishedJobs() } label: {
                            Label("Clear Finished Queue", systemImage: "checklist")
                        }
                    }
                    if totalChapters > 0 {
                        Button(role: .destructive) { isShowingClearConfirmation = true } label: {
                            Label("Delete All Downloads", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(YomiTheme.textSecondary)
                }
            }
        }
        .task { await loadDownloads() }
        .onChange(of: completedJobsCount) { _, _ in
            Task { await loadDownloads() }
        }
        .onChange(of: downloadManager.isProcessing) { _, processing in
            if !processing {
                Task { await loadDownloads() }
            }
        }
        .confirmationDialog(
            "Delete every downloaded chapter?",
            isPresented: $isShowingClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete All Downloads", role: .destructive) { deleteAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes \(totalChapters) offline chapters. Library entries and reading history stay on device.")
        }
        .yomiFullScreenCover(item: $readerRequest, onDismiss: {
            Task { await loadDownloads() }
        }) { request in
            ReaderContainerView(manga: request.manga, chapter: request.chapter)
        }
    }

    // MARK: - Queue

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            YomiSectionHeader(
                "Download Queue",
                subtitle: downloadManager.isWaitingForWiFi
                    ? "Waiting for Wi-Fi · \(activeJobs.count) queued"
                    : "\(activeJobs.count) active"
            )

            VStack(spacing: 6) {
                ForEach(activeJobs) { job in
                    DownloadQueueRow(
                        job: job,
                        onRetry: { downloadManager.retry(jobId: job.id) },
                        onCancel: { downloadManager.cancel(jobId: job.id) }
                    )
                }
            }
        }
    }

    // MARK: - Offline Library

    private var offlineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            YomiSectionHeader(
                "Downloaded Titles",
                subtitle: "\(groups.count) title(s) · \(YomiFormatters.byteCount(totalBytes))"
            )

            if isLoading && groups.isEmpty {
                VStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: YomiTheme.cornerRadiusSmall, style: .continuous)
                            .fill(YomiTheme.surface)
                            .frame(height: 72)
                    }
                }
            } else if groups.isEmpty {
                YomiEmptyState(
                    icon: "arrow.down.circle",
                    title: "No Downloads",
                    message: "Downloaded chapters are stored as standard CBZ archives and can be read fully offline."
                )
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(groups) { group in
                        downloadGroupCard(group)
                    }
                }
            }
        }
    }

    private func downloadGroupCard(_ group: DownloadedGroup) -> some View {
        let isExpanded = expandedGroups.contains(group.id)

        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                NavigationLink {
                    MangaDetailView(manga: group.manga)
                } label: {
                    HStack(spacing: 12) {
                        YomiCoverImage(
                            urlString: group.manga.effectiveThumbnailUrl,
                            title: group.manga.title,
                            cornerRadius: 6,
                            sourceId: group.manga.sourceId
                        )
                        .frame(width: 44, height: 62)
                        .clipped()

                        VStack(alignment: .leading, spacing: 3) {
                            Text(group.manga.title)
                                .font(YomiFont.cardTitle)
                                .foregroundStyle(YomiTheme.textPrimary)
                                .lineLimit(1)

                            Text("\(group.chapters.count) chapter(s) · \(YomiFormatters.byteCount(group.byteCount))")
                                .font(YomiFont.caption)
                                .foregroundStyle(YomiTheme.textSecondary)

                            if let resume = group.resumeChapter {
                                Text("Resume: \(resume.displayTitle)")
                                    .font(YomiFont.micro)
                                    .foregroundStyle(YomiTheme.accentStrong)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let resume = group.resumeChapter {
                    Button {
                        readerRequest = ReaderRequest(manga: group.manga, chapter: resume)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(YomiTheme.accent)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Resume offline chapter")
                }

                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        if isExpanded {
                            expandedGroups.remove(group.id)
                        } else {
                            expandedGroups.insert(group.id)
                        }
                    }
                } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(YomiTheme.textSecondary)
                        .frame(width: 28, height: 28)
                        .background(YomiTheme.elevatedSurface)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "Collapse chapters" : "Expand chapters")
            }
            .padding(10)

            if isExpanded {
                VStack(spacing: 0) {
                    Divider().overlay(YomiTheme.border)

                    ForEach(group.chapters) { item in
                        HStack(spacing: 10) {
                            Button {
                                readerRequest = ReaderRequest(manga: group.manga, chapter: item.chapter)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: item.chapter.read ? "checkmark.circle" : "circle")
                                        .font(.system(size: 11))
                                        .foregroundStyle(item.chapter.read ? YomiTheme.success : YomiTheme.textTertiary)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.chapter.displayTitle)
                                            .font(YomiFont.body)
                                            .foregroundStyle(item.chapter.read ? YomiTheme.textSecondary : YomiTheme.textPrimary)
                                            .lineLimit(1)
                                        Text(YomiFormatters.byteCount(item.byteCount))
                                            .font(YomiFont.micro)
                                            .foregroundStyle(YomiTheme.textTertiary)
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button(role: .destructive) {
                                delete(item)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 12))
                                    .foregroundStyle(YomiTheme.danger)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Delete chapter archive")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                }
                .background(YomiTheme.sunkenSurface)
            }
        }
        .background(YomiTheme.surface)
        .overlay(
            RoundedRectangle(cornerRadius: YomiTheme.cornerRadiusSmall, style: .continuous)
                .stroke(YomiTheme.border, lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: YomiTheme.cornerRadiusSmall, style: .continuous))
    }

    private var storageSummary: some View {
        HStack(spacing: 10) {
            Image(systemName: "internaldrive")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(YomiTheme.textTertiary)

            Text("\(YomiFormatters.byteCount(totalBytes)) used across \(totalChapters) chapter(s)")
                .font(YomiFont.caption)
                .foregroundStyle(YomiTheme.textSecondary)

            Spacer()

            Button("Delete All") {
                isShowingClearConfirmation = true
            }
            .font(YomiFont.caption.weight(.semibold))
            .foregroundStyle(YomiTheme.danger)
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }

    // MARK: - Actions

    private func loadDownloads() async {
        if groups.isEmpty { isLoading = true }

        let files = downloadManager.listDownloadedChapterFiles()
        let byManga = Dictionary(grouping: files, by: \.mangaId)
        var loaded: [DownloadedGroup] = []

        for (mangaId, mangaFiles) in byManga {
            guard let manga = try? await mangaRepo.getManga(id: mangaId) else { continue }
            let allChapters = (try? await chapterRepo.getChapters(forMangaId: mangaId)) ?? []
            let chapterMap = Dictionary(uniqueKeysWithValues: allChapters.compactMap { chapter in
                chapter.id.map { ($0, chapter) }
            })

            let items = mangaFiles.compactMap { file -> DownloadedChapterItem? in
                guard let chapter = chapterMap[file.chapterId] else { return nil }
                return DownloadedChapterItem(chapter: chapter, byteCount: file.byteCount, fileURL: file.fileURL)
            }
            .sorted { lhs, rhs in
                lhs.chapter.chapterNumber > rhs.chapter.chapterNumber
            }

            guard !items.isEmpty else { continue }
            loaded.append(
                DownloadedGroup(
                    manga: manga,
                    chapters: items,
                    byteCount: items.reduce(0) { $0 + $1.byteCount }
                )
            )
        }

        groups = loaded.sorted {
            $0.manga.title.localizedCaseInsensitiveCompare($1.manga.title) == .orderedAscending
        }
        isLoading = false
    }

    private func delete(_ item: DownloadedChapterItem) {
        Task {
            for group in groups {
                if group.chapters.contains(where: { $0.id == item.id }) {
                    try? downloadManager.deleteDownloadedChapter(
                        chapterId: item.chapter.id ?? -1,
                        mangaId: group.manga.id ?? -1
                    )
                    break
                }
            }
            await loadDownloads()
        }
    }

    private func deleteAll() {
        do {
            try downloadManager.deleteAllDownloadedChapters()
            groups = []
            expandedGroups = []
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
