import SwiftUI
import YomiCore
import YomiDownload

/// Minimalist, high-performance chapter row with live download status and cached relative dates.
public struct DetailChapterRow: View {
    public let chapter: Chapter
    public let isDownloaded: Bool
    public let downloadStatus: DownloadStatus?
    public let onTap: () -> Void
    public let onToggleRead: () -> Void
    public let onToggleBookmark: () -> Void
    public let onDownload: () -> Void

    public init(
        chapter: Chapter,
        isDownloaded: Bool,
        downloadStatus: DownloadStatus? = nil,
        onTap: @escaping () -> Void,
        onToggleRead: @escaping () -> Void,
        onToggleBookmark: @escaping () -> Void,
        onDownload: @escaping () -> Void
    ) {
        self.chapter = chapter
        self.isDownloaded = isDownloaded
        self.downloadStatus = downloadStatus
        self.onTap = onTap
        self.onToggleRead = onToggleRead
        self.onToggleBookmark = onToggleBookmark
        self.onDownload = onDownload
    }

    public var body: some View {
        HStack(spacing: 12) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(chapter.displayTitle)
                            .font(YomiFont.body.weight(chapter.read ? .regular : .semibold))
                            .foregroundStyle(chapter.read ? YomiTheme.textTertiary : YomiTheme.textPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        HStack(spacing: 6) {
                            Text(relativeDate)
                                .font(YomiFont.micro)
                                .foregroundStyle(YomiTheme.textTertiary)

                            if let scanlator = chapter.scanlator, !scanlator.isEmpty {
                                Text("·")
                                    .font(YomiFont.micro)
                                    .foregroundStyle(YomiTheme.textTertiary)
                                Text(scanlator)
                                    .font(YomiFont.micro)
                                    .foregroundStyle(YomiTheme.textTertiary)
                                    .lineLimit(1)
                            }

                            if chapter.lastPageRead > 0 && !chapter.read {
                                Text("· p.\(chapter.lastPageRead + 1)")
                                    .font(YomiFont.micro)
                                    .foregroundStyle(YomiTheme.accentStrong)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onToggleBookmark) {
                Image(systemName: chapter.bookmark ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(chapter.bookmark ? YomiTheme.warning : YomiTheme.textTertiary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(chapter.bookmark ? "Remove bookmark" : "Bookmark chapter")

            downloadAccessory
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            Rectangle().fill(YomiTheme.border).frame(height: 0.5)
        }
        .contextMenu {
            Button(action: onToggleRead) {
                Label(
                    chapter.read ? "Mark as Unread" : "Mark as Read",
                    systemImage: chapter.read ? "envelope.badge" : "checkmark.circle"
                )
            }
            Button(action: onToggleBookmark) {
                Label(chapter.bookmark ? "Remove Bookmark" : "Bookmark", systemImage: "bookmark")
            }
            if !isDownloaded {
                Button(action: onDownload) {
                    Label("Download Chapter", systemImage: "arrow.down.circle")
                }
            }
            Button(action: onTap) {
                Label("Read Chapter", systemImage: "book.fill")
            }
        }
    }

    @ViewBuilder
    private var downloadAccessory: some View {
        switch downloadStatus {
        case .queued, .downloading:
            ProgressView()
                .tint(YomiTheme.accentStrong)
                .scaleEffect(0.65)
                .frame(width: 28, height: 28)
        case .failed:
            Button(action: onDownload) {
                Image(systemName: "exclamationmark.arrow.circlepath")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(YomiTheme.danger)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Retry download")
        default:
            Button(action: isDownloaded ? onTap : onDownload) {
                Image(systemName: isDownloaded ? "arrow.down.circle.fill" : "arrow.down.circle")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(isDownloaded ? YomiTheme.success : YomiTheme.textTertiary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isDownloaded ? "Read downloaded chapter" : "Download chapter")
        }
    }

    private var relativeDate: String {
        guard chapter.dateUpload > Date(timeIntervalSince1970: 86_400) else {
            return chapter.dateFetch.formatted(date: .abbreviated, time: .omitted)
        }
        return YomiFormatters.relativeDate(from: chapter.dateUpload)
    }
}

public enum MangaChapterFilter: String, CaseIterable {
    case all = "All"
    case unread = "Unread"
    case bookmarked = "Bookmarked"
    case downloaded = "Offline"

    public var title: String { rawValue }

    public var icon: String {
        switch self {
        case .all: return "list.bullet"
        case .unread: return "circle.fill"
        case .bookmarked: return "bookmark.fill"
        case .downloaded: return "arrow.down.circle.fill"
        }
    }
}

public enum MangaChapterSort: String, CaseIterable {
    case newest = "Newest First"
    case oldest = "Oldest First"

    public var title: String { rawValue }
}

public struct MangaChapterFilterBar: View {
    @Binding public var filter: MangaChapterFilter
    @Binding public var sort: MangaChapterSort

    public init(filter: Binding<MangaChapterFilter>, sort: Binding<MangaChapterSort>) {
        self._filter = filter
        self._sort = sort
    }

    public var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(MangaChapterFilter.allCases, id: \.self) { option in
                        YomiFilterChip(
                            title: option.title,
                            isSelected: filter == option,
                            icon: nil
                        ) {
                            withAnimation(.easeOut(duration: 0.14)) {
                                filter = option
                            }
                        }
                    }
                }
            }

            Menu {
                ForEach(MangaChapterSort.allCases, id: \.self) { option in
                    Button {
                        sort = option
                    } label: {
                        if sort == option {
                            Label(option.title, systemImage: "checkmark")
                        } else {
                            Text(option.title)
                        }
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(YomiTheme.textSecondary)
                    .frame(width: 30, height: 30)
                    .background(YomiTheme.surface)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(YomiTheme.border, lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Sort chapters")
        }
    }
}
