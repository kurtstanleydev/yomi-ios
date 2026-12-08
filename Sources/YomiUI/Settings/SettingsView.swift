import SwiftUI
import YomiCore
import YomiReader
import YomiSync
import YomiDownload
import YomiExtensions
import YomiDatabase

/// Unified application settings hub on True OLED Black canvas.
public struct SettingsView: View {
    @State private var biometricManager = BiometricSecurityManager.shared
    @State private var privacyManager = PrivacyManager.shared
    @State private var extensionManager = ExtensionManager.shared

    @AppStorage("yomi.reader.defaultViewer") private var defaultViewerRaw: Int = MangaViewer.defaultViewer.rawValue
    @AppStorage("yomi.reader.autocrop") private var isAutocropEnabled: Bool = false
    @AppStorage("yomi.reader.invert") private var isInvertColorsEnabled: Bool = false
    @AppStorage("yomi.reader.tapZones") private var tapZoneRaw: Int = TapZoneLayout.leftRight.rawValue
    @AppStorage("yomi.reader.brightness") private var readerBrightness: Double = 1.0
    @AppStorage("yomi.download.wifiOnly") private var downloadOnlyOnWifi: Bool = true
    @AppStorage("yomi.download.autoNext") private var autoDownloadNextChapters: Bool = false
    @AppStorage("yomi.library.layout") private var libraryLayout: String = "grid"

    @State private var isShowingFileImporter: Bool = false
    @State private var isShowingAniListAlert: Bool = false
    @State private var aniListTokenInput: String = ""
    @State private var isAniListConnected: Bool = AniListClient.shared.isLoggedIn
    @State private var statusToast: String?
    @State private var exportedBackupURL: URL?
    @State private var isShowingClearCacheAlert: Bool = false
    @State private var isShowingRebuildFTSAlert: Bool = false
    @State private var isShowingResetWebDataAlert: Bool = false
    @State private var storageUsed: Int64 = 0
    @State private var downloadedCount: Int = 0

    private let downloadManager = DownloadManager.shared

    public init() {}

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    private var viewerBinding: Binding<MangaViewer> {
        Binding(
            get: { MangaViewer(rawValue: defaultViewerRaw) ?? .defaultViewer },
            set: { defaultViewerRaw = $0.rawValue }
        )
    }

    private var tapZoneBinding: Binding<TapZoneLayout> {
        Binding(
            get: { TapZoneLayout(rawValue: tapZoneRaw) ?? .leftRight },
            set: { tapZoneRaw = $0.rawValue }
        )
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                YomiBackground(showsGlow: false)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        SettingsAppearanceAndReaderSections(
                            libraryLayout: $libraryLayout,
                            viewer: viewerBinding,
                            tapZone: tapZoneBinding,
                            isAutocropEnabled: $isAutocropEnabled,
                            isInvertColorsEnabled: $isInvertColorsEnabled,
                            readerBrightness: $readerBrightness
                        )
                        librarySection
                        sourcesSection
                        downloadsSection
                        trackingSection
                        securitySection
                        backupSection
                        advancedSection
                        aboutSection
                    }
                    .padding(.horizontal, YomiTheme.contentPadding)
                    .padding(.top, 10)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .onAppear {
                refreshStorage()
                isAniListConnected = AniListClient.shared.isLoggedIn
            }
            .onChange(of: downloadOnlyOnWifi) { _, isEnabled in
                if !isEnabled { downloadManager.processQueuedJobs() }
            }
            .task(id: statusToast) {
                guard statusToast != nil else { return }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) { statusToast = nil }
            }
            .fileImporter(
                isPresented: $isShowingFileImporter,
                allowedContentTypes: [.item],
                allowsMultipleSelection: false
            ) { result in
                handleBackupImport(result: result)
            }
            .alert("Connect AniList", isPresented: $isShowingAniListAlert) {
                TextField("Paste AniList access token", text: $aniListTokenInput)
                Button("Save") {
                    let trimmed = aniListTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    AniListClient.shared.accessToken = trimmed.isEmpty ? nil : trimmed
                    aniListTokenInput = ""
                    isAniListConnected = AniListClient.shared.isLoggedIn
                    showToast(isAniListConnected ? "AniList connected." : "Token was empty.")
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Generate an access token in your AniList settings, then paste it here.")
            }
            .alert("Purge Image Memory Cache", isPresented: $isShowingClearCacheAlert) {
                Button("Purge", role: .destructive) {
                    ImageDownsampler.shared.purgeMemory()
                    YomiImageCache.shared.clear()
                    showToast("Image caches purged.")
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Clears in-memory decoded image textures and cached network covers. Downloaded chapters remain intact.")
            }
            .alert("Rebuild Search Index", isPresented: $isShowingRebuildFTSAlert) {
                Button("Rebuild", role: .destructive) { rebuildFTSIndex() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Re-indexes library titles for fast local search.")
            }
            .alert("Reset Cloudflare Sessions", isPresented: $isShowingResetWebDataAlert) {
                Button("Reset", role: .destructive) {
                    CloudflareSolver.shared.resetVerification()
                    showToast("Cloudflare sessions cleared.")
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Clears cached clearance cookies so sources will re-verify on next challenge.")
            }
            .overlay(alignment: .bottom) {
                if let toast = statusToast {
                    Text(toast)
                        .font(YomiFont.caption.weight(.semibold))
                        .foregroundStyle(YomiTheme.textPrimary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial)
                        .overlay(Capsule().stroke(YomiTheme.borderStrong, lineWidth: 0.5))
                        .clipShape(Capsule())
                        .padding(.bottom, 20)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }

    // MARK: - Sections

    private var librarySection: some View {
        SettingsGroup("Library") {
            NavigationLink { CategoryManagerView() } label: {
                SettingsNavigationRow(icon: "folder.fill", tint: YomiTheme.warning, title: "Manage Categories", value: "")
            }
            divider
            NavigationLink { StatisticsView() } label: {
                SettingsNavigationRow(icon: "chart.bar.fill", tint: YomiTheme.unreadBadge, title: "Reading Statistics", value: "Local only")
            }
        }
    }

    private var sourcesSection: some View {
        SettingsGroup("Sources & Extensions") {
            NavigationLink { ExtensionStoreView() } label: {
                SettingsNavigationRow(
                    icon: "puzzlepiece.extension.fill",
                    tint: YomiTheme.accentStrong,
                    title: "Extension Catalog",
                    value: "\(extensionManager.installedSources.count) installed"
                )
            }
            divider
            actionRow(icon: "arrow.counterclockwise", tint: YomiTheme.warning, title: "Reset Cloudflare Clearance") {
                isShowingResetWebDataAlert = true
            }
        }
    }

    private var downloadsSection: some View {
        SettingsGroup("Downloads") {
            NavigationLink { DownloadsView() } label: {
                SettingsNavigationRow(
                    icon: "arrow.down.circle.fill",
                    tint: YomiTheme.success,
                    title: "Downloaded Chapters",
                    value: "\(downloadedCount) (\(YomiFormatters.byteCount(storageUsed)))"
                )
            }
            divider
            SettingsToggleRow(icon: "wifi", tint: YomiTheme.success, title: "Download Only on Wi-Fi", isOn: $downloadOnlyOnWifi)
            divider
            SettingsToggleRow(icon: "arrow.down.to.line.compact", tint: YomiTheme.unreadBadge, title: "Auto-Download Next Chapter", isOn: $autoDownloadNextChapters)
            divider
            actionRow(icon: "memorychip", tint: YomiTheme.danger, title: "Clear Image Cache") {
                isShowingClearCacheAlert = true
            }
        }
    }

    private var securitySection: some View {
        SettingsGroup("Security & Privacy") {
            SettingsToggleRow(icon: "lock.shield.fill", tint: YomiTheme.danger, title: "Biometric App Lock", isOn: $biometricManager.isAppLockEnabled)
            divider
            SettingsToggleRow(
                icon: "eye.slash.fill",
                tint: YomiTheme.accentStrong,
                title: "Incognito Mode",
                isOn: Binding(
                    get: { privacyManager.isIncognitoMode },
                    set: { _ in privacyManager.toggleIncognito() }
                )
            )
            divider
            SettingsToggleRow(icon: "square.dashed", tint: YomiTheme.textSecondary, title: "Hide App in App Switcher", isOn: $privacyManager.isSnapshotProtectionEnabled)
        }
    }

    private var trackingSection: some View {
        SettingsGroup("Tracking") {
            HStack(spacing: 12) {
                SettingsIcon("arrow.triangle.2.circlepath", tint: YomiTheme.unreadBadge)
                VStack(alignment: .leading, spacing: 2) {
                    Text("AniList")
                        .font(YomiFont.body)
                        .foregroundStyle(YomiTheme.textPrimary)
                    Text(isAniListConnected ? "Connected" : "Disconnected")
                        .font(YomiFont.caption)
                        .foregroundStyle(isAniListConnected ? YomiTheme.success : YomiTheme.textSecondary)
                }
                Spacer()
                if isAniListConnected {
                    Button("Disconnect") {
                        AniListClient.shared.accessToken = nil
                        isAniListConnected = false
                        showToast("AniList disconnected.")
                    }
                    .font(YomiFont.caption.weight(.semibold))
                    .foregroundStyle(YomiTheme.danger)
                } else {
                    Button("Connect") { isShowingAniListAlert = true }
                        .font(YomiFont.caption.weight(.semibold))
                        .foregroundStyle(YomiTheme.accentStrong)
                }
            }
            .padding(.vertical, 10)
        }
    }

    private var backupSection: some View {
        SettingsGroup("Backup & Restore") {
            actionRow(icon: "arrow.counterclockwise", tint: YomiTheme.accentStrong, title: "Restore Backup (.tachibk)", showsChevron: true) {
                isShowingFileImporter = true
            }
            divider
            actionRow(icon: "square.and.arrow.up", tint: YomiTheme.warning, title: "Export Library Backup") {
                exportTachiyomiBackup()
            }
            if let exportedBackupURL {
                divider
                ShareLink(item: exportedBackupURL) {
                    HStack(spacing: 12) {
                        SettingsIcon("doc.badge.arrow.up", tint: YomiTheme.success)
                        Text("Share Exported File")
                            .font(YomiFont.body)
                            .foregroundStyle(YomiTheme.textPrimary)
                        Spacer()
                    }
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private var advancedSection: some View {
        SettingsGroup("Advanced") {
            actionRow(icon: "magnifyingglass.circle.fill", tint: YomiTheme.warning, title: "Rebuild Full-Text Search Index") {
                isShowingRebuildFTSAlert = true
            }
        }
    }

    private var aboutSection: some View {
        SettingsGroup("About") {
            NavigationLink { AboutView() } label: {
                SettingsNavigationRow(icon: "info.circle.fill", tint: YomiTheme.textSecondary, title: "About Yomi", value: appVersion)
            }
        }
    }

    private func actionRow(
        icon: String,
        tint: Color,
        title: String,
        showsChevron: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                SettingsIcon(icon, tint: tint)
                Text(title)
                    .font(YomiFont.body)
                    .foregroundStyle(YomiTheme.textPrimary)
                Spacer()
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(YomiTheme.textTertiary)
                }
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var divider: some View {
        Rectangle().fill(YomiTheme.border).frame(height: 0.5)
    }

    // MARK: - Actions

    private func showToast(_ message: String) {
        withAnimation(.easeOut(duration: 0.18)) {
            statusToast = message
        }
    }

    private func refreshStorage() {
        let files = downloadManager.listDownloadedChapterFiles()
        downloadedCount = files.count
        storageUsed = files.reduce(0) { $0 + $1.byteCount }
    }

    private func handleBackupImport(result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let fileURL = urls.first else { return }
            Task {
                let accessed = fileURL.startAccessingSecurityScopedResource()
                defer {
                    if accessed { fileURL.stopAccessingSecurityScopedResource() }
                }
                do {
                    let counts = try await TachibkManager.shared.restoreBackup(from: fileURL)
                    showToast("Restored \(counts.restoredMangas) titles, \(counts.restoredChapters) chapters.")
                } catch {
                    showToast("Restore failed: \(error.localizedDescription)")
                }
            }
        case .failure(let error):
            showToast("File error: \(error.localizedDescription)")
        }
    }

    private func exportTachiyomiBackup() {
        Task {
            do {
                let tempDir = FileManager.default.temporaryDirectory
                let exportURL = tempDir.appendingPathComponent("yomi_\(Int(Date().timeIntervalSince1970)).tachibk")
                try await TachibkManager.shared.exportBackup(to: exportURL)
                exportedBackupURL = exportURL
                showToast("Backup ready.")
            } catch {
                showToast("Backup failed: \(error.localizedDescription)")
            }
        }
    }

    private func rebuildFTSIndex() {
        Task {
            do {
                try await MangaRepository().rebuildFTSIndex()
                showToast("Search index rebuilt.")
            } catch {
                showToast("Rebuild failed: \(error.localizedDescription)")
            }
        }
    }
}
