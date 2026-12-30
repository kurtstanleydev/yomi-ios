<div align="center">

<img src="design/logo/renders/concept-a-v2.png" alt="Yomi (読み) Mark" width="140" />

<h1>Yomi &middot; 読み</h1>

<p><strong>Native iOS 17+ &amp; iPadOS manga reader engineered for zero-OOM 120Hz scrolling, sandboxed JavaScriptCore extensions, and full Tachiyomi backup compatibility.</strong></p>

<p>
  <a href="#zero-oom-reader-engine">Reader Engine</a>
  &nbsp;&middot;&nbsp;
  <a href="#sandboxed-extension-runtime">Extensions</a>
  &nbsp;&middot;&nbsp;
  <a href="#sync-downloads--privacy">Sync &amp; Privacy</a>
  &nbsp;&middot;&nbsp;
  <a href="#module-map">Modules</a>
  &nbsp;&middot;&nbsp;
  <a href="#build--sideload">Build</a>
</p>

</div>

---

**Yomi** (`com.yomiapp.reader`) is a native Swift 5.10 / Swift 6 manga and comic reader designed around Apple's OLED True Black aesthetic (`#000000`), strict memory invariants, and clean architectural separation: out of the box it works as a fast offline `.cbz`/`.cbr`/`.zip` reader, while optionally running community JavaScript scrapers inside an isolated `JavaScriptCore` VM.

## Zero-OOM Reader Engine

Long-strip 4K webtoons routinely crash naive `UIImage` readers on iOS. `YomiReader` avoids memory spikes at every stage:

- **Hybrid UIKit + `CATiledLayer` Viewport (`ReaderViewController`, `TiledImageView`)** — Smooth 120Hz ProMotion scrolling for continuous webtoons, RTL Japanese manga, LTR, continuous horizontal, and dual-page spreads.
- **Pre-Decode Sub-Sampling (`ImageDownsampler`)** — Downsamples image bytes through `CGImageSourceCreateThumbnailAtIndex` before allocating full pixel buffers, backed by a hard-capped **150 MB / 60-object `NSCache`** that flushes dequeued cells.
- **Reading Polish** — Automatic whitespace/letterbox border autocropping (`AutocropProcessor`), 5 customizable tap-zone layouts, hardware volume-key paging, brightness/contrast controls, and OLED color inversion.

## Sandboxed Extension Runtime

`YomiExtensions` runs third-party scrapers natively without bundling Node.js:

| Component | Details |
| :--- | :--- |
| **VM & Native Bridges** | Isolated `JavaScriptCore` execution (`JSExtension`) wired to native `SwiftSoup` DOM parsing (`HTMLBridge`), `URLSession` networking (`NetworkBridge`), and hashing helpers (`CryptoBridge`) |
| **Built-In Connectors & Multi-Engine Scrapers** | Native MangaDex v5 & MangaPill support plus multi-engine scraper templates (`MadaraScraper`, `MangaKakalotScraper`, `MangaKatanaScraper`, `UniversalScraper`) and user-added `index.json` repositories (`RepoManager`) |
| **Cloudflare Handling** | Automated headless `WKWebView` cookie solver (`CloudflareSolver`, `CloudflareHostPolicy`) with an interactive in-app fallback sheet (`CloudflareSolverSheet`) when manual verification is required |

See [`EXTENSIONS_SPEC.md`](EXTENSIONS_SPEC.md) for the complete JavaScript extension contract.

## Sync, Downloads & Privacy

- **Tachiyomi / Mihon `.tachibk` Parity (`YomiSync`)** — Import and export standard Protobuf `.tachibk` backups (powered by `apple/swift-protobuf`) to move your entire library, categories, and reading history from Android to iOS.
- **iCloud, Trackers & Migration** — Real-time cross-device progress via iCloud (`CloudSyncCoordinator`), AniList OAuth2 tracking (`AniListClient`), and batch cross-source migration (`SourceMigrationTool`).
- **Background CBZ Daemon & Dynamic Island (`YomiDownload`)** — Out-of-process `URLSession` downloads archived to portable `.cbz` files (`ZIPFoundation`) with `ComicInfo.xml`, live Lock Screen / Dynamic Island progress (`ActivityKit`), and local Files/AirDrop comic import.
- **Biometrics & Incognito (`YomiCore/Security`)** — Face ID / Touch ID app & category locks, Incognito reading mode (no history/tracker writes), and automatic App Switcher blur protection.

## Module Map

8 Swift Package Manager targets + 4 test targets, with strict `Sendable` / `@MainActor` concurrency and GRDB SQLite WAL + FTS5 persistence:

```text
Sources/
├── YomiCore/         # Domain models (Manga, Chapter, YomiCategory, Track), Biometrics, Privacy
├── YomiDatabase/     # GRDB.swift SQLite WAL, additive SchemaMigrations, FTS5 search, repositories
├── YomiExtensions/   # JavaScriptCore VM, SwiftSoup HTMLBridge, CloudflareSolver, Multi-Engine scrapers
├── YomiReader/       # Hybrid UICollectionView + CATiledLayer, ImageDownsampler, Autocrop, TapZones
├── YomiDownload/     # Background URLSession daemon, CBZArchiver, LocalComicImporter, Live Activities
├── YomiSync/         # .tachibk Protobuf backup manager, iCloud sync, AniList tracker, SourceMigration
├── YomiUI/           # SwiftUI views (Library, Browse, ExtensionStore, Downloads, History, Settings)
└── YomiApp/          # @main entry point, AppDelegate, BGTaskScheduler library updates
```

## Build & Sideload

### Requirements
- macOS with **Xcode 16+** (`iOS 17.0+` / `iPadOS 17.0+`)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)

### Build from Source

```bash
git clone https://github.com/kurtstanleydev/yomi-ios.git
cd yomi-ios

# Run SPM test suites (Core, Database, Extensions, Downloads)
swift test

# Generate Xcode project from project.yml
xcodegen generate
open Yomi.xcodeproj
```

### Sideloading
Unsigned `.ipa` artifacts built by [`.github/workflows/build-and-test.yml`](.github/workflows/build-and-test.yml) install cleanly via **AltStore**, **SideStore**, **Sideloadly**, or **TrollStore**.

---

<div align="center">
  <sub>MIT License &middot; Brand assets &amp; typography documented in <a href="BRAND_GUIDELINES.md">BRAND_GUIDELINES.md</a>.</sub>
</div>
