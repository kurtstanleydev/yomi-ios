<div align="center">

<img src="design/logo/renders/concept-a-v2.png" alt="Yomi (読み)" width="132" />

<h1>Yomi &middot; 読み</h1>

<p><em>"Built so a 4K vertical webtoon scrolls at 120Hz without ever waking iOS's jetsam memory killer."</em></p>

<p>
  <a href="#zero-oom-reading-pipeline">Reader Engine</a>
  &nbsp;&middot;&nbsp;
  <a href="#two-modes-one-binary">Dual Architecture</a>
  &nbsp;&middot;&nbsp;
  <a href="#sync-downloads--privacy">Sync &amp; Privacy</a>
  &nbsp;&middot;&nbsp;
  <a href="#module-colophon">Modules</a>
  &nbsp;&middot;&nbsp;
  <a href="#build--sideload">Build</a>
</p>

</div>

---

**Yomi** (`com.yomiapp.reader`) is a native **Swift 5.10 / Swift 6** manga and comic reader for **iOS 17+** and **iPadOS 17+**. Styled around OLED True Black (`#000000`) and quiet Apple HIG restraint, it pairs a hybrid UIKit `CATiledLayer` viewport with a sandboxed `JavaScriptCore` extension engine, GRDB SQLite WAL + FTS5 search, and full Tachiyomi/Mihon `.tachibk` backup portability.

## Zero-OOM Reading Pipeline

Naive iOS readers decode entire 4K webtoon strips into raw `UIImage` bitmaps and crash mid-chapter. `YomiReader` keeps memory flat:

```mermaid
flowchart LR
  Bytes["Chapter Page Bytes<br/>(Local CBZ or Stream)"] --> Down["ImageDownsampler<br/>CGImageSourceCreateThumbnailAtIndex"]
  Down --> Crop["AutocropProcessor<br/>Strip Margins & Letterboxes"]
  Crop --> Cache["NSCache Ceiling<br/>Hard Cap: 150 MB / 60 Objects"]
  Cache --> Tile["Hybrid UICollectionView<br/>+ CATiledLayer (120Hz ProMotion)"]
```

- **Five Reading Modes:** Continuous vertical Webtoon, Right-to-Left manga, Left-to-Right, continuous horizontal, and dual-page iPad spreads.
- **Tactile Controls:** 5 customizable tap-zone layouts, hardware volume-button paging, independent brightness/contrast tuning, and OLED color inversion.

## Two Modes, One Binary

| Mode | How It Works |
| :--- | :--- |
| **Clean Offline Comic Library** *(Core Binary)* | Zero hardcoded third-party piracy URLs. Drop `.cbz`, `.cbr`, or `.zip` archives via iOS Files or AirDrop with full `ComicInfo.xml` parsing, local categories, and reading history. |
| **Sandboxed JS Extensions** *(Optional User Repos)* | User-added `index.json` repositories execute inside an isolated `JavaScriptCore` VM wired to native `SwiftSoup` DOM parsing (`HTMLBridge`), `URLSession` (`NetworkBridge`), and `CryptoBridge` — plus built-in MangaDex v5, MangaPill, multi-engine scrapers (`Madara`, `MangaKakalot`, `MangaKatana`, `Universal`), and an automated headless `WKWebView` Cloudflare solver with interactive fallback sheet. |

Extension authoring contract: [`EXTENSIONS_SPEC.md`](EXTENSIONS_SPEC.md).

## Sync, Downloads & Privacy

- **Tachiyomi / Mihon `.tachibk` Import & Export (`YomiSync`)** — Full Protobuf backup compatibility (`apple/swift-protobuf`) to migrate your entire Android library, categories, and read state to iOS in one step.
- **iCloud, AniList & Source Migration** — Cross-device iPhone/iPad sync (`CloudSyncCoordinator`), AniList OAuth2 chapter tracking (`AniListClient`), and batch domain migration (`SourceMigrationTool`).
- **Background CBZ Daemon & Dynamic Island (`YomiDownload`)** — Out-of-process `URLSession` chapter downloads packed into portable `.cbz` archives (`ZIPFoundation`), displayed live on Lock Screen & Dynamic Island via `ActivityKit`.
- **Biometrics & Stealth (`YomiCore/Security`)** — Face ID / Touch ID app and per-category locks, Incognito mode (zero history or tracker writes), and automatic App Switcher blur privacy shield.

## Module Colophon

8 Swift Package Manager modules + 4 test suites, enforcing strict `Sendable` / `@MainActor` concurrency and additive `GRDB.swift` SQLite WAL migrations:

```text
Sources/
├── YomiCore/         # Manga, Chapter, YomiCategory, Track, Biometrics & Privacy
├── YomiDatabase/     # GRDB SQLite WAL, additive SchemaMigrations, FTS5 instant search
├── YomiExtensions/   # JavaScriptCore VM, SwiftSoup HTMLBridge, CloudflareSolver, Scrapers
├── YomiReader/       # Hybrid UICollectionView + CATiledLayer, ImageDownsampler, Autocrop
├── YomiDownload/     # Background URLSession daemon, CBZArchiver, Live Activities
├── YomiSync/         # .tachibk Protobuf backups, iCloud sync, AniList, SourceMigration
├── YomiUI/           # SwiftUI Library, Browse, ExtensionStore, Downloads, Settings
└── YomiApp/          # @main entry point, AppDelegate, BGTaskScheduler updates
```

## Build & Sideload

Requires macOS, **Xcode 16+** (`iOS 17.0+`), and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
git clone https://github.com/kurtstanleydev/yomi-ios.git
cd yomi-ios

swift test           # Run Core, Database, Extensions & Download test suites
xcodegen generate    # Generate Yomi.xcodeproj from project.yml
open Yomi.xcodeproj
```

Unsigned `.ipa` builds from [`.github/workflows/build-and-test.yml`](.github/workflows/build-and-test.yml) install cleanly via **AltStore**, **SideStore**, **Sideloadly**, or **TrollStore**.

---

<div align="center">
  <sub>MIT License &middot; Visual identity &amp; mark specs in <a href="BRAND_GUIDELINES.md">BRAND_GUIDELINES.md</a>.</sub>
</div>
