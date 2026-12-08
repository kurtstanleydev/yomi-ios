import Foundation
import YomiCore

/// Stateless JSON parser for MangaDex API v5 responses.
enum MangaDexParser {

    static func extractMangaId(from urlString: String) -> String {
        if let regex = try? NSRegularExpression(pattern: "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"),
           let match = regex.firstMatch(in: urlString, range: NSRange(urlString.startIndex..., in: urlString)),
           let range = Range(match.range, in: urlString) {
            return String(urlString[range])
        }
        let clean = urlString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return clean.components(separatedBy: "/").last ?? urlString
    }

    /// Resolves the best display title: `title["en"]`, then English `altTitles`, then romanized/first value.
    static func resolveTitle(from attributes: [String: Any], fallback: String = "Untitled Manga") -> String {
        let titleDict = attributes["title"] as? [String: String]
        if let en = titleDict?["en"], !en.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return en
        }
        if let altTitles = attributes["altTitles"] as? [[String: String]] {
            for alt in altTitles {
                if let en = alt["en"], !en.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return en
                }
            }
        }
        if let jaRo = titleDict?["ja-ro"], !jaRo.isEmpty { return jaRo }
        if let koRo = titleDict?["ko-ro"], !koRo.isEmpty { return koRo }
        if let first = titleDict?.values.first(where: { !$0.isEmpty }) { return first }
        if let altTitles = attributes["altTitles"] as? [[String: String]] {
            for alt in altTitles {
                if let anyVal = alt.values.first(where: { !$0.isEmpty }) {
                    return anyVal
                }
            }
        }
        return fallback
    }

    static func parseStatus(_ raw: String?) -> MangaStatus {
        switch raw?.lowercased() {
        case "ongoing": return .ongoing
        case "completed": return .completed
        case "hiatus": return .onHiatus
        case "cancelled": return .cancelled
        default: return .unknown
        }
    }

    static func parseMangaList(from data: Data, sourceId: Int64) throws -> MangaPageResult {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataList = json["data"] as? [[String: Any]] else {
            return MangaPageResult(mangas: [], hasNextPage: false)
        }

        let total = json["total"] as? Int ?? 0
        let offset = json["offset"] as? Int ?? 0
        let limit = json["limit"] as? Int ?? 24
        let hasNext = (offset + limit) < total

        let mangas: [Manga] = dataList.compactMap { item in
            guard let mangaId = item["id"] as? String,
                  let attrs = item["attributes"] as? [String: Any] else { return nil }

            let title = resolveTitle(from: attrs)
            let descDict = attrs["description"] as? [String: String]
            let description = descDict?["en"] ?? descDict?.values.first
            let status = parseStatus(attrs["status"] as? String)

            var coverUrl: String?
            var authorName: String?
            if let rels = item["relationships"] as? [[String: Any]] {
                for rel in rels {
                    let type = rel["type"] as? String
                    if type == "author" {
                        authorName = (rel["attributes"] as? [String: Any])?["name"] as? String
                    } else if type == "cover_art",
                              let coverAttrs = rel["attributes"] as? [String: Any],
                              let fileName = coverAttrs["fileName"] as? String {
                        coverUrl = "https://uploads.mangadex.org/covers/\(mangaId)/\(fileName).512.jpg"
                    }
                }
            }

            return Manga(
                sourceId: sourceId,
                url: mangaId,
                title: title,
                author: authorName,
                description: description,
                status: status,
                thumbnailUrl: coverUrl
            )
        }

        return MangaPageResult(mangas: mangas, hasNextPage: hasNext)
    }

    static func parseMangaDetails(from data: Data, existing manga: Manga, mangaId: String) throws -> Manga {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataDict = json["data"] as? [String: Any],
              let attributes = dataDict["attributes"] as? [String: Any] else {
            return manga
        }

        var updated = manga
        updated.title = resolveTitle(from: attributes, fallback: manga.title)

        if let descDict = attributes["description"] as? [String: String] {
            updated.description = descDict["en"] ?? descDict.values.first
        }
        updated.status = parseStatus(attributes["status"] as? String)

        if let tagsArray = attributes["tags"] as? [[String: Any]] {
            updated.genres = tagsArray.compactMap {
                ($0["attributes"] as? [String: Any])?["name"] as? [String: String]
            }.compactMap { $0["en"] }
        }

        if let rels = dataDict["relationships"] as? [[String: Any]] {
            for rel in rels {
                let type = rel["type"] as? String
                let relAttrs = rel["attributes"] as? [String: Any]
                if type == "author", let name = relAttrs?["name"] as? String {
                    updated.author = name
                } else if type == "artist", let name = relAttrs?["name"] as? String {
                    updated.artist = name
                } else if type == "cover_art", let fileName = relAttrs?["fileName"] as? String {
                    updated.thumbnailUrl = "https://uploads.mangadex.org/covers/\(mangaId)/\(fileName).512.jpg"
                }
            }
        }

        return updated
    }

    static func parseChaptersPage(
        from data: Data,
        mangaId: Int64,
        offset: Int,
        seenIds: inout Set<String>
    ) -> (chapters: [Chapter], total: Int, count: Int) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataList = json["data"] as? [[String: Any]] else {
            return ([], 0, 0)
        }

        let total = json["total"] as? Int ?? dataList.count
        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let standardFormatter = ISO8601DateFormatter()

        var chapters: [Chapter] = []
        for (idx, item) in dataList.enumerated() {
            guard let chId = item["id"] as? String,
                  let attrs = item["attributes"] as? [String: Any],
                  !seenIds.contains(chId) else { continue }
            seenIds.insert(chId)

            let extUrl = attrs["externalUrl"] as? String
            let pages = attrs["pages"] as? Int ?? 0
            let chString = attrs["chapter"] as? String ?? ""
            let chNum = Float(chString) ?? -1.0
            let rawTitle = (attrs["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let lang = attrs["translatedLanguage"] as? String ?? "en"

            var displayName: String
            if rawTitle.isEmpty {
                displayName = chString.isEmpty ? "Chapter" : "Chapter \(chString)"
            } else if !chString.isEmpty && !rawTitle.localizedCaseInsensitiveContains("chapter") {
                displayName = "Ch. \(chString) — \(rawTitle)"
            } else {
                displayName = rawTitle
            }

            if lang != "en" {
                displayName = "[\(lang.uppercased())] \(displayName)"
            }

            var scanlatorName: String?
            if let rels = item["relationships"] as? [[String: Any]] {
                for rel in rels {
                    if rel["type"] as? String == "scanlation_group",
                       let groupAttrs = rel["attributes"] as? [String: Any],
                       let name = groupAttrs["name"] as? String {
                        scanlatorName = name
                        break
                    }
                }
            }

            if let ext = extUrl, !ext.isEmpty, pages <= 0 {
                scanlatorName = "External (\(scanlatorName ?? "Web"))"
            }

            let uploadDateStr = attrs["publishAt"] as? String ?? ""
            let dateUpload = fractionalFormatter.date(from: uploadDateStr)
                ?? standardFormatter.date(from: uploadDateStr)
                ?? Date()

            chapters.append(Chapter(
                mangaId: mangaId,
                url: chId,
                name: displayName,
                scanlator: scanlatorName,
                chapterNumber: chNum,
                sourceOrder: offset + idx,
                dateFetch: Date(),
                dateUpload: dateUpload
            ))
        }

        return (chapters, total, dataList.count)
    }
}
