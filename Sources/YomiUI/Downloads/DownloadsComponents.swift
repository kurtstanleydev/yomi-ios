import SwiftUI
import YomiCore
import YomiDownload

public struct DownloadedGroup: Identifiable {
    public var id: Int64 { manga.id ?? 0 }
    public let manga: Manga
    public let chapters: [DownloadedChapterItem]
    public let byteCount: Int64

    public init(manga: Manga, chapters: [DownloadedChapterItem], byteCount: Int64) {
        self.manga = manga
        self.chapters = chapters
        self.byteCount = byteCount
    }

    /// Chapters are sorted descending by number; select the lowest-numbered in-progress or unread chapter.
    public var resumeChapter: Chapter? {
        chapters.last(where: { !$0.chapter.read && $0.chapter.lastPageRead > 0 })?.chapter
            ?? chapters.last(where: { !$0.chapter.read })?.chapter
            ?? chapters.last?.chapter
    }
}

public struct DownloadedChapterItem: Identifiable {
    public var id: Int64 { chapter.id ?? 0 }
    public let chapter: Chapter
    public let byteCount: Int64
    public let fileURL: URL

    public init(chapter: Chapter, byteCount: Int64, fileURL: URL) {
        self.chapter = chapter
        self.byteCount = byteCount
        self.fileURL = fileURL
    }
}

/// Queue progress row extracted from `DownloadsView` for clean modularity.
struct DownloadQueueRow: View {
    let job: DownloadJob
    let onRetry: () -> Void
    let onCancel: () -> Void

    var body: some View {
        let state = statusPresentation

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                YomiCoverImage(
                    urlString: job.manga.effectiveThumbnailUrl,
                    title: job.manga.title,
                    cornerRadius: 6,
                    sourceId: job.manga.sourceId
                )
                .frame(width: 36, height: 50)
                .clipped()

                VStack(alignment: .leading, spacing: 2) {
                    Text(job.manga.title)
                        .font(YomiFont.cardTitle)
                        .foregroundStyle(YomiTheme.textPrimary)
                        .lineLimit(1)
                    Text(job.chapter.displayTitle)
                        .font(YomiFont.caption)
                        .foregroundStyle(YomiTheme.textSecondary)
                        .lineLimit(1)
                    Text(state.text)
                        .font(YomiFont.micro)
                        .foregroundStyle(state.tint)
                }

                Spacer(minLength: 2)

                if case .failed = job.status {
                    Button(action: onRetry) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(YomiTheme.accentStrong)
                            .frame(width: 28, height: 28)
                            .background(YomiTheme.accentSoft)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Retry download")
                }

                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(YomiTheme.textTertiary)
                        .frame(width: 28, height: 28)
                        .background(YomiTheme.elevatedSurface)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel download")
            }

            if let progress = state.progress {
                YomiProgressBar(value: Double(progress), tint: YomiTheme.accentStrong, height: 2)
            }
        }
        .padding(10)
        .background(YomiTheme.surface)
        .overlay(
            RoundedRectangle(cornerRadius: YomiTheme.cornerRadiusSmall, style: .continuous)
                .stroke(YomiTheme.border, lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: YomiTheme.cornerRadiusSmall, style: .continuous))
    }

    private var statusPresentation: (text: String, tint: Color, progress: Float?) {
        switch job.status {
        case .queued:
            return ("Queued", YomiTheme.warning, nil)
        case .downloading(let value, let current, let total):
            let label = total > 0 ? "\(current)/\(total) pages" : "Starting"
            return (label, YomiTheme.accentStrong, value)
        case .completed:
            return ("Completed", YomiTheme.success, nil)
        case .failed:
            return ("Failed", YomiTheme.danger, nil)
        case .paused:
            return ("Paused", YomiTheme.textSecondary, nil)
        }
    }
}
