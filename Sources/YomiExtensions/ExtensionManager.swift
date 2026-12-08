import Foundation
import Observation
import YomiCore

/// Central registry managing all active built-in and JavaScript community sources.
@Observable
public final class ExtensionManager: @unchecked Sendable {
    public static let shared = ExtensionManager()

    public private(set) var installedSources: [any SourceProtocol] = []

    private init() {
        reloadInstalledSources()
    }

    /// Reloads all installed sources from disk and registers the built-in native connectors.
    public func reloadInstalledSources() {
        var sources: [any SourceProtocol] = [
            MangaPillSource(),
            MangaDexSource()
        ]

        do {
            let fileManager = FileManager.default
            let appSupport = try fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let extDir = appSupport.appendingPathComponent("Yomi/extensions", isDirectory: true)

            if fileManager.fileExists(atPath: extDir.path) {
                let fileURLs = try fileManager.contentsOfDirectory(at: extDir, includingPropertiesForKeys: nil)
                let jsFiles = fileURLs.filter { $0.pathExtension == "js" }

                var loadedJS: [JSExtension] = []
                for jsURL in jsFiles {
                    let sourceIdString = jsURL.deletingPathExtension().lastPathComponent
                    let metaURL = extDir.appendingPathComponent("\(sourceIdString).json")

                    guard fileManager.fileExists(atPath: metaURL.path),
                          let metaData = try? Data(contentsOf: metaURL),
                          let manifest = try? JSONDecoder().decode(SourceManifest.self, from: metaData),
                          var scriptContent = try? String(contentsOf: jsURL, encoding: .utf8) else {
                        continue
                    }

                    let updatedManifest = Self.canonicalizeManifest(manifest, metaURL: metaURL)

                    // Only auto-upgrade scripts that were produced by Yomi's own ScraperScriptGenerator.
                    // Never overwrite custom third-party .js extension scripts downloaded by the user.
                    if ScraperScriptGenerator.isGeneratedScript(scriptContent) {
                        let pkg = RemoteExtensionPackage(
                            id: updatedManifest.id,
                            name: updatedManifest.name,
                            lang: updatedManifest.lang,
                            baseUrl: updatedManifest.baseUrl,
                            iconUrl: updatedManifest.iconUrl,
                            version: updatedManifest.version,
                            scriptUrl: ""
                        )
                        let freshScript = ScraperScriptGenerator.generateScraperScript(for: pkg)
                        if freshScript != scriptContent {
                            try? freshScript.write(to: jsURL, atomically: true, encoding: .utf8)
                            scriptContent = freshScript
                        }
                    }

                    loadedJS.append(JSExtension(manifest: updatedManifest, scriptContent: scriptContent))
                }

                loadedJS.sort { $0.manifest.name.localizedCaseInsensitiveCompare($1.manifest.name) == .orderedAscending }
                sources.append(contentsOf: loadedJS)
            }
        } catch {
            print("[ExtensionManager] Failed to read local extensions directory: \(error)")
        }

        self.installedSources = sources
    }

    private static func canonicalizeManifest(_ manifest: SourceManifest, metaURL: URL) -> SourceManifest {
        var updated = manifest
        let nameLower = manifest.name.lowercased()
        let baseLower = manifest.baseUrl.lowercased()

        if baseLower.contains("mangakakalot") || baseLower.contains("mangagoku") || nameLower.contains("mangakakalot") {
            updated.baseUrl = "https://www.mangakakalove.com"
        } else if baseLower.contains("mangakatana") || nameLower.contains("mangakatana") {
            updated.baseUrl = "https://mangakatana.com"
        } else if baseLower.contains("asuracomic.net") {
            updated.baseUrl = "https://asurascans.com"
        }

        if updated.baseUrl != manifest.baseUrl, let updatedData = try? JSONEncoder().encode(updated) {
            try? updatedData.write(to: metaURL, options: .atomic)
        }
        return updated
    }

    /// Finds a source by its unique 64-bit integer ID.
    public func getSource(id: Int64) -> (any SourceProtocol)? {
        installedSources.first { $0.manifest.id == id }
    }

    /// Uninstalls and removes a third-party extension from disk.
    public func uninstallExtension(sourceId: Int64) throws {
        guard sourceId != MangaDexSource.sourceId && sourceId != MangaPillSource.sourceId else {
            throw YomiError.storageError("Built-in native connectors cannot be uninstalled.")
        }

        let fileManager = FileManager.default
        let appSupport = try fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        let extDir = appSupport.appendingPathComponent("Yomi/extensions", isDirectory: true)

        let scriptURL = extDir.appendingPathComponent("\(sourceId).js")
        let metaURL = extDir.appendingPathComponent("\(sourceId).json")

        if fileManager.fileExists(atPath: scriptURL.path) {
            try fileManager.removeItem(at: scriptURL)
        }
        if fileManager.fileExists(atPath: metaURL.path) {
            try fileManager.removeItem(at: metaURL)
        }

        reloadInstalledSources()
    }
}
