import SwiftUI
import YomiCore

/// Editorial manga header without boxed card borders.
public struct MangaDetailHeroView: View {
    public let manga: Manga
    public let sourceName: String
    public let chapterCount: Int

    public init(manga: Manga, sourceName: String, chapterCount: Int) {
        self.manga = manga
        self.sourceName = sourceName
        self.chapterCount = chapterCount
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 16) {
            YomiCoverImage(
                urlString: manga.effectiveThumbnailUrl,
                title: manga.title,
                cornerRadius: 8,
                sourceId: manga.sourceId
            )
            .frame(width: 104, height: 146)
            .clipped()
            .shadow(color: .black.opacity(0.5), radius: 8, y: 4)

            VStack(alignment: .leading, spacing: 6) {
                Text(manga.title)
                    .font(YomiFont.sectionTitle)
                    .foregroundStyle(YomiTheme.textPrimary)
                    .lineLimit(3)

                if let author = manga.author, !author.isEmpty {
                    Text(author)
                        .font(YomiFont.caption)
                        .foregroundStyle(YomiTheme.textSecondary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    YomiTag(manga.status.title, tint: statusTint)
                    if chapterCount > 0 {
                        YomiTag("\(chapterCount) ch", tint: YomiTheme.accentStrong)
                    }
                }

                HStack(spacing: 4) {
                    Image(systemName: "globe")
                        .font(.system(size: 9, weight: .regular))
                    Text(sourceName)
                        .font(YomiFont.micro)
                        .lineLimit(1)
                }
                .foregroundStyle(YomiTheme.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var statusTint: Color {
        switch manga.status {
        case .ongoing: return YomiTheme.success
        case .completed, .publishingFinished: return YomiTheme.unreadBadge
        case .cancelled, .licensed: return YomiTheme.danger
        case .onHiatus: return YomiTheme.warning
        case .unknown: return YomiTheme.textSecondary
        }
    }
}

/// Primary and secondary action controls for manga detail.
public struct MangaDetailActionRow: View {
    public let resumeTitle: String
    public let canRead: Bool
    public let isInLibrary: Bool
    public let onResume: () -> Void
    public let onToggleLibrary: () -> Void
    public let onDownloadUnread: () -> Void
    public let onDownloadAll: () -> Void

    public init(
        resumeTitle: String,
        canRead: Bool,
        isInLibrary: Bool,
        onResume: @escaping () -> Void,
        onToggleLibrary: @escaping () -> Void,
        onDownloadUnread: @escaping () -> Void,
        onDownloadAll: @escaping () -> Void
    ) {
        self.resumeTitle = resumeTitle
        self.canRead = canRead
        self.isInLibrary = isInLibrary
        self.onResume = onResume
        self.onToggleLibrary = onToggleLibrary
        self.onDownloadUnread = onDownloadUnread
        self.onDownloadAll = onDownloadAll
    }

    public var body: some View {
        HStack(spacing: 10) {
            Button(action: onResume) {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text(resumeTitle)
                        .font(YomiFont.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(YomiPrimaryButtonStyle())
            .disabled(!canRead)

            Button(action: onToggleLibrary) {
                Image(systemName: isInLibrary ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isInLibrary ? YomiTheme.accentStrong : YomiTheme.textSecondary)
                    .frame(width: 40, height: 40)
                    .background(isInLibrary ? YomiTheme.accentSoft : YomiTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: YomiTheme.cornerRadiusSmall, style: .continuous)
                            .stroke(isInLibrary ? YomiTheme.accent.opacity(0.45) : YomiTheme.border, lineWidth: 0.5)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: YomiTheme.cornerRadiusSmall, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isInLibrary ? "Remove from Library" : "Add to Library")

            Menu {
                Button(action: onDownloadUnread) {
                    Label("Download Unread", systemImage: "arrow.down.circle")
                }
                Button(action: onDownloadAll) {
                    Label("Download All Chapters", systemImage: "square.and.arrow.down")
                }
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(YomiTheme.textSecondary)
                    .frame(width: 40, height: 40)
                    .background(YomiTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: YomiTheme.cornerRadiusSmall, style: .continuous)
                            .stroke(YomiTheme.border, lineWidth: 0.5)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: YomiTheme.cornerRadiusSmall, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!canRead)
            .accessibilityLabel("Download options")
        }
    }
}

public struct MangaDetailProgressView: View {
    public let readCount: Int
    public let totalCount: Int
    public let progressFraction: Double

    public init(readCount: Int, totalCount: Int, progressFraction: Double) {
        self.readCount = readCount
        self.totalCount = totalCount
        self.progressFraction = progressFraction
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(readCount) of \(totalCount) chapters read")
                    .font(YomiFont.micro)
                    .foregroundStyle(YomiTheme.textSecondary)
                Spacer()
                Text("\(Int(progressFraction * 100))%")
                    .font(YomiFont.micro)
                    .foregroundStyle(YomiTheme.accentStrong)
            }
            YomiProgressBar(value: progressFraction, tint: YomiTheme.accentStrong, height: 2.5)
        }
        .padding(.top, 2)
    }
}

public struct MangaDetailSynopsisView: View {
    public let description: String
    public let genres: [String]
    @Binding public var isExpanded: Bool

    public init(description: String, genres: [String], isExpanded: Binding<Bool>) {
        self.description = description
        self.genres = genres
        self._isExpanded = isExpanded
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(description)
                .font(YomiFont.body)
                .foregroundStyle(YomiTheme.textSecondary)
                .lineSpacing(2)
                .lineLimit(isExpanded ? nil : 3)

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    isExpanded.toggle()
                }
            } label: {
                Text(isExpanded ? "Less" : "More")
                    .font(YomiFont.caption.weight(.semibold))
                    .foregroundStyle(YomiTheme.accentStrong)
            }
            .buttonStyle(.plain)

            if !genres.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(genres, id: \.self) { genre in
                            YomiTag(genre, tint: YomiTheme.textTertiary)
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
    }
}

// MARK: - Status Banners

struct MangaDetailSourceUnavailableBanner: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(YomiTheme.warning)
            Text("Source is uninstalled. Local chapters are readable, but new chapters cannot be fetched.")
                .font(YomiFont.caption)
                .foregroundStyle(YomiTheme.textSecondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(YomiTheme.warning.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct MangaDetailErrorBanner: View {
    let message: String
    var onRetry: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .foregroundStyle(YomiTheme.danger)
            Text(message)
                .font(YomiFont.caption)
                .foregroundStyle(YomiTheme.textSecondary)
                .lineLimit(3)
            Spacer(minLength: 4)
            if let onRetry {
                Button("Retry", action: onRetry)
                    .font(YomiFont.caption.weight(.semibold))
                    .foregroundStyle(YomiTheme.accentStrong)
                    .buttonStyle(.plain)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(YomiTheme.danger.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - More Menu & Helpers

struct MangaDetailMoreMenu: View {
    let currentViewer: MangaViewer
    let isInLibrary: Bool
    let onShowCategories: () -> Void
    let onShowTracking: () -> Void
    let onSelectViewer: (MangaViewer) -> Void
    let onRemoveFromLibrary: () -> Void

    var body: some View {
        Menu {
            Button(action: onShowCategories) {
                Label("Categories", systemImage: "folder")
            }
            Button(action: onShowTracking) {
                Label("Tracking", systemImage: "arrow.triangle.2.circlepath")
            }
            Menu {
                ForEach(MangaViewer.allCases, id: \.self) { viewer in
                    Button { onSelectViewer(viewer) } label: {
                        if currentViewer == viewer {
                            Label(viewer.title, systemImage: "checkmark")
                        } else {
                            Text(viewer.title)
                        }
                    }
                }
            } label: {
                Label("Reading Direction", systemImage: "rectangle.on.rectangle")
            }

            if isInLibrary {
                Divider()
                Button(role: .destructive, action: onRemoveFromLibrary) {
                    Label("Remove from Library", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(YomiTheme.textSecondary)
        }
    }
}

enum MangaDetailHelper {
    /// Selects the lowest-numbered in-progress chapter, else lowest-numbered unread chapter, else first chapter.
    static func resumeChapter(from chapters: [Chapter]) -> Chapter? {
        let ascending = chapters.sorted { lhs, rhs in
            let lhsNumber = lhs.chapterNumber >= 0 ? lhs.chapterNumber : Float(lhs.sourceOrder)
            let rhsNumber = rhs.chapterNumber >= 0 ? rhs.chapterNumber : Float(rhs.sourceOrder)
            return lhsNumber == rhsNumber ? lhs.sourceOrder < rhs.sourceOrder : lhsNumber < rhsNumber
        }
        return ascending.first(where: { !$0.read && $0.lastPageRead > 0 })
            ?? ascending.first(where: { !$0.read })
            ?? ascending.first
    }
}

