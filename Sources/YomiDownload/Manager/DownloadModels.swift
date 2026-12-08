import Foundation
import YomiCore

public enum DownloadStatus: Sendable, Equatable {
    case queued
    case downloading(progress: Float, current: Int, total: Int)
    case completed(path: String)
    case failed(error: String)
    case paused
}

/// A completed chapter archive discovered on disk.
public struct DownloadedChapterFile: Identifiable, Hashable, Sendable {
    public var id: String { "\(mangaId)_\(chapterId)" }
    public let mangaId: Int64
    public let chapterId: Int64
    public let fileURL: URL
    public let byteCount: Int64

    public init(mangaId: Int64, chapterId: Int64, fileURL: URL, byteCount: Int64) {
        self.mangaId = mangaId
        self.chapterId = chapterId
        self.fileURL = fileURL
        self.byteCount = byteCount
    }
}

public struct DownloadJob: Identifiable, Sendable {
    public let id: UUID
    public let manga: Manga
    public let chapter: Chapter
    public let source: any SourceProtocol
    public var status: DownloadStatus

    public init(
        id: UUID = UUID(),
        manga: Manga,
        chapter: Chapter,
        source: any SourceProtocol,
        status: DownloadStatus = .queued
    ) {
        self.id = id
        self.manga = manga
        self.chapter = chapter
        self.source = source
        self.status = status
    }
}
