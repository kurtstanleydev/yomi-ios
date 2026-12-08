import Foundation
import ZIPFoundation
import YomiCore

/// Handles importing local .cbz, .zip, and comic files from the iOS Files app or AirDrop.
public enum LocalComicImporter {
    public static let localSourceId: Int64 = 0

    /// Imports an external comic archive into Yomi's local storage sandbox.
    public static func importArchive(from sourceURL: URL, storageDirectory: URL? = nil) throws -> (Manga, Chapter) {
        let fileManager = FileManager.default

        let hasScopedAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if hasScopedAccess { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let localDir: URL
        if let storageDirectory {
            localDir = storageDirectory
        } else {
            let appSupport = try fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            localDir = appSupport.appendingPathComponent("Yomi/local_comics", isDirectory: true)
        }
        if !fileManager.fileExists(atPath: localDir.path) {
            try fileManager.createDirectory(at: localDir, withIntermediateDirectories: true)
        }

        let fileName = sourceURL.deletingPathExtension().lastPathComponent
        let destinationURL = localDir.appendingPathComponent("\(UUID().uuidString).cbz")
        try fileManager.copyItem(at: sourceURL, to: destinationURL)

        let pages: [ReaderPage]
        do {
            pages = try CBZArchiver.readCBZPages(from: destinationURL)
            guard !pages.isEmpty else {
                throw YomiError.storageError("Archive contains no readable image files")
            }
        } catch {
            // Avoid leaking orphaned copies on disk when an invalid or empty archive fails import.
            try? fileManager.removeItem(at: destinationURL)
            throw error
        }

        var mangaTitle = fileName
        var chapterName = "Chapter 1"
        var chapterNumber: Float = 1.0
        var author: String?
        var artist: String?
        var desc: String?

        if let xmlData = try? CBZArchiver.extractData(from: destinationURL, entryPath: "ComicInfo.xml"),
           let xmlString = String(data: xmlData, encoding: .utf8) {
            if let series = extractXMLTag(from: xmlString, tag: "Series"), !series.isEmpty { mangaTitle = series }
            if let numStr = extractXMLTag(from: xmlString, tag: "Number"), let num = Float(numStr) { chapterNumber = num }
            if let title = extractXMLTag(from: xmlString, tag: "Title"), !title.isEmpty { chapterName = title }
            author = extractXMLTag(from: xmlString, tag: "Writer").flatMap { $0.isEmpty ? nil : $0 }
            artist = extractXMLTag(from: xmlString, tag: "Penciller").flatMap { $0.isEmpty ? nil : $0 }
            desc = extractXMLTag(from: xmlString, tag: "Summary").flatMap { $0.isEmpty ? nil : $0 }
        }

        var coverPath: String?
        if let firstPage = pages.first,
           let entryPath = firstPage.archiveEntry ?? firstPage.url.components(separatedBy: "#").last,
           let coverData = try? CBZArchiver.extractData(from: destinationURL, entryPath: entryPath) {
            let ext = CBZArchiver.detectImageExtension(for: coverData)
            let coverURL = localDir.appendingPathComponent("\(UUID().uuidString)_cover.\(ext)")
            try? coverData.write(to: coverURL)
            coverPath = coverURL.path
        }

        let manga = Manga(
            sourceId: localSourceId,
            url: destinationURL.path,
            title: mangaTitle,
            author: author,
            artist: artist,
            description: desc,
            genres: ["Local"],
            status: .completed,
            thumbnailUrl: coverPath,
            customThumbnailUrl: coverPath,
            inLibrary: true
        )

        let chapter = Chapter(
            mangaId: 0,
            url: destinationURL.path,
            name: chapterName,
            chapterNumber: chapterNumber,
            sourceOrder: 0
        )

        return (manga, chapter)
    }

    static func extractXMLTag(from xml: String, tag: String) -> String? {
        let pattern = "<\(tag)>(.*?)</\(tag)>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .dotMatchesLineSeparators) else { return nil }
        let nsString = xml as NSString
        guard let match = regex.firstMatch(in: xml, options: [], range: NSRange(location: 0, length: nsString.length)) else { return nil }
        let raw = nsString.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        return unescapeXML(raw)
    }

    private static func unescapeXML(_ str: String) -> String {
        str
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
