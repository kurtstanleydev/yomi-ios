import Foundation
import ZIPFoundation
import YomiCore

/// Incrementally writes a .cbz so downloads never retain every page image in memory.
public final class CBZWriter {
    private var archive: Archive?
    private let destinationURL: URL
    private let manga: Manga
    private let chapter: Chapter
    private var pageCount: Int = 0

    public init(destinationURL: URL, manga: Manga, chapter: Chapter) throws {
        self.destinationURL = destinationURL
        self.manga = manga
        self.chapter = chapter

        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        do {
            // Explicitly type as non-optional Archive so Swift resolves the throwing initializer.
            let created: Archive = try Archive(url: destinationURL, accessMode: .create)
            self.archive = created
        } catch {
            throw YomiError.storageError("Failed to initialize CBZ archive at \(destinationURL.path): \(error.localizedDescription)")
        }
    }

    public func appendImageData(_ data: Data) throws {
        guard let archive else {
            throw YomiError.storageError("CBZ writer is already closed")
        }
        let ext = CBZArchiver.detectImageExtension(for: data)
        let fileName = String(format: "%03d.%@", pageCount, ext)
        try CBZArchiver.addDataEntry(to: archive, name: fileName, data: data, compressionMethod: .none)
        pageCount += 1
    }

    /// Adds ComicInfo.xml last (so it can report the final page count) and closes the archive.
    public func finish() throws {
        guard let archive else { return }
        let comicInfoXML = CBZArchiver.makeComicInfoXML(
            manga: manga,
            chapter: chapter,
            pageCount: pageCount
        )
        if let xmlData = comicInfoXML.data(using: .utf8) {
            try CBZArchiver.addDataEntry(to: archive, name: "ComicInfo.xml", data: xmlData, compressionMethod: .deflate)
        }
        self.archive = nil
    }
}

/// Packages downloaded chapter images and ComicInfo.xml metadata into standard .cbz zip archives.
public enum CBZArchiver {

    /// Creates a .cbz archive at destinationURL containing image pages and metadata.
    public static func createCBZ(
        at destinationURL: URL,
        manga: Manga,
        chapter: Chapter,
        pageDataList: [Data]
    ) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }

        let archive: Archive
        do {
            archive = try Archive(url: destinationURL, accessMode: .create)
        } catch {
            throw YomiError.storageError("Failed to initialize CBZ archive at \(destinationURL.path): \(error.localizedDescription)")
        }

        let comicInfoXML = makeComicInfoXML(
            manga: manga,
            chapter: chapter,
            pageCount: pageDataList.count
        )

        if let xmlData = comicInfoXML.data(using: .utf8) {
            try addDataEntry(to: archive, name: "ComicInfo.xml", data: xmlData, compressionMethod: .deflate)
        }

        for (index, data) in pageDataList.enumerated() {
            let ext = detectImageExtension(for: data)
            let fileName = String(format: "%03d.%@", index, ext)
            try addDataEntry(to: archive, name: fileName, data: data, compressionMethod: .none)
        }
    }

    /// Reads all page image entries from an existing .cbz archive in natural numeric order.
    public static func readCBZPages(from archiveURL: URL) throws -> [ReaderPage] {
        let archive: Archive
        do {
            archive = try Archive(url: archiveURL, accessMode: .read)
        } catch {
            throw YomiError.storageError("Failed to open CBZ archive at \(archiveURL.path): \(error.localizedDescription)")
        }

        let imageEntries = archive.filter { entry in
            guard entry.type == .file else { return false }
            let path = entry.path
            if path.hasPrefix("__MACOSX/") || path.contains("/__MACOSX/") { return false }
            let fileName = (path as NSString).lastPathComponent
            if fileName.hasPrefix("._") || fileName.hasPrefix(".") { return false }
            let ext = (fileName as NSString).pathExtension.lowercased()
            return ["jpg", "jpeg", "png", "webp", "gif", "avif", "heic"].contains(ext)
        }.sorted {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }

        return imageEntries.enumerated().map { index, entry in
            ReaderPage(
                index: index,
                url: "\(archiveURL.path)#\(entry.path)",
                imageUrl: "\(archiveURL.path)#\(entry.path)",
                localPath: nil,
                archiveEntry: entry.path
            )
        }
    }

    /// Extracts raw image data for a specific entry path inside a .cbz archive.
    public static func extractData(from archiveURL: URL, entryPath: String) throws -> Data {
        let archive: Archive
        do {
            archive = try Archive(url: archiveURL, accessMode: .read)
        } catch {
            throw YomiError.storageError("Failed to read CBZ archive: \(error.localizedDescription)")
        }

        guard let entry = archive[entryPath] else {
            throw YomiError.storageError("Entry not found in CBZ: \(entryPath)")
        }

        var data = Data()
        _ = try archive.extract(entry) { chunk in
            data.append(chunk)
        }
        return data
    }

    static func addDataEntry(
        to archive: Archive,
        name: String,
        data: Data,
        compressionMethod: CompressionMethod
    ) throws {
        try archive.addEntry(
            with: name,
            type: .file,
            uncompressedSize: Int64(data.count),
            compressionMethod: compressionMethod,
            provider: { (position: Int64, size: Int) -> Data in
                let start = Int(position)
                let end = min(start + size, data.count)
                guard start < end else { return Data() }
                return data.subdata(in: start..<end)
            }
        )
    }

    static func detectImageExtension(for data: Data) -> String {
        guard data.count >= 12 else { return "jpg" }
        let bytes = [UInt8](data.prefix(12))
        if bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 {
            return "png"
        }
        if bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46
            && bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50 {
            return "webp"
        }
        if bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 {
            return "gif"
        }
        return "jpg"
    }

    static func makeComicInfoXML(manga: Manga, chapter: Chapter, pageCount: Int) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <ComicInfo xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">
            <Title>\(escapeXML(chapter.name))</Title>
            <Series>\(escapeXML(manga.title))</Series>
            <Number>\(chapter.chapterNumber)</Number>
            <Writer>\(escapeXML(manga.author ?? ""))</Writer>
            <Penciller>\(escapeXML(manga.artist ?? ""))</Penciller>
            <Summary>\(escapeXML(manga.description ?? ""))</Summary>
            <PageCount>\(pageCount)</PageCount>
        </ComicInfo>
        """
    }

    private static func escapeXML(_ str: String) -> String {
        str
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
