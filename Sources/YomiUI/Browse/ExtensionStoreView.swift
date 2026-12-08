import SwiftUI
import YomiCore
import YomiDatabase
import YomiExtensions

/// Sleek, minimalist, high-performance extension store with cached filtering and 120 FPS pagination.
public struct ExtensionStoreView: View {
    @State private var repos: [ExtensionRepo] = []
    @State private var availablePackages: [RemoteExtensionPackage] = []
    @State private var cachedGroups: [ExtensionCatalogGroup] = []
    @State private var availableLanguages: [String] = ["all"]
    @State private var filteredGroups: [ExtensionCatalogGroup] = []
    @State private var updateGroups: [ExtensionCatalogGroup] = []
    @State private var installedSourceIds: Set<Int64> = []
    @State private var installedVersions: [Int64: String] = [:]

    @State private var selectedLanguages: [String: String] = [:]
    @State private var installingPackageIds: Set<Int64> = []
    @State private var searchQuery: String = ""
    @State private var languageFilter: String = "all"
    @State private var storeFilter: StoreFilter = .all
    @State private var displayLimit: Int = 60
    @State private var isLoading: Bool = true
    @State private var isRefreshing: Bool = false
    @State private var errorMessage: String?
    @State private var isShowingRepositories: Bool = false
    @State private var isShowingInstalledSources: Bool = false
    @State private var filterDebounceTask: Task<Void, Never>?

    @State private var extensionManager = ExtensionManager.shared
    private let repoRepo = ExtensionRepoRepository()
    private let repoManager = RepoManager.shared
    public let embedded: Bool

    public init(embedded: Bool = false) {
        self.embedded = embedded
    }

    private var showsDedicatedUpdateSection: Bool {
        storeFilter == .all && !updateGroups.isEmpty && searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var mainListGroups: [ExtensionCatalogGroup] {
        guard showsDedicatedUpdateSection else { return filteredGroups }
        let updateIds = Set(updateGroups.map(\.id))
        return filteredGroups.filter { !updateIds.contains($0.id) }
    }

    private var displayedGroups: [ExtensionCatalogGroup] {
        Array(mainListGroups.prefix(displayLimit))
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                topControls
                    .padding(.bottom, 4)
                filtersBar
                    .padding(.bottom, 6)

                if let errorMessage {
                    errorBanner(errorMessage)
                }

                if isLoading && availablePackages.isEmpty {
                    StoreSkeletonView()
                        .padding(.top, 8)
                } else if filteredGroups.isEmpty {
                    emptyState
                } else {
                    if showsDedicatedUpdateSection {
                        YomiSectionHeader("Updates Available", subtitle: "\(updateGroups.count) pending")
                        ForEach(updateGroups) { group in
                            makeRow(for: group)
                                .id("update-\(group.id)")
                        }
                    }

                    YomiSectionHeader(
                        storeFilter == .installed ? "Installed Extensions" : "Available Extensions",
                        subtitle: "\(mainListGroups.count) package\(mainListGroups.count == 1 ? "" : "s")"
                    )

                    ForEach(displayedGroups) { group in
                        makeRow(for: group)
                    }

                    if displayedGroups.count < mainListGroups.count {
                        HStack {
                            Spacer()
                            ProgressView()
                                .tint(YomiTheme.accentStrong)
                                .scaleEffect(0.8)
                                .padding(.vertical, 16)
                            Spacer()
                        }
                        .onAppear {
                            displayLimit += 60
                        }
                    }
                }
            }
            .padding(.horizontal, YomiTheme.contentPadding)
            .padding(.top, 10)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .refreshable { await loadStore(forceRefresh: true) }
        .background(YomiBackground(showsGlow: false))
        .navigationTitle(embedded ? "" : "Extensions")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .yomiNavigationBarHidden(embedded)
        .sheet(isPresented: $isShowingRepositories) {
            ExtensionRepositorySheet {
                Task { await loadStore(forceRefresh: true) }
            }
        }
        .sheet(isPresented: $isShowingInstalledSources) {
            SourceManagementSheet {
                extensionManager.reloadInstalledSources()
                refreshInstalledCache()
                recomputeFilteredCatalog()
            }
        }
        .task {
            refreshInstalledCache()
            await loadStore()
        }
        .onDisappear {
            filterDebounceTask?.cancel()
        }
        .onChange(of: searchQuery) { _, newValue in
            filterDebounceTask?.cancel()
            displayLimit = 60
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                recomputeFilteredCatalog()
            } else {
                filterDebounceTask = Task {
                    try? await Task.sleep(nanoseconds: 140_000_000)
                    guard !Task.isCancelled else { return }
                    recomputeFilteredCatalog()
                }
            }
        }
        .onChange(of: languageFilter) { _, _ in
            displayLimit = 60
            recomputeFilteredCatalog()
        }
        .onChange(of: storeFilter) { _, _ in
            displayLimit = 60
            recomputeFilteredCatalog()
        }
    }

    // MARK: - Subviews

    private var topControls: some View {
        HStack(spacing: 8) {
            YomiSearchField(text: $searchQuery, placeholder: "Search extensions")

            Button {
                isShowingRepositories = true
            } label: {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(YomiTheme.textSecondary)
                    .frame(width: 42, height: 42)
                    .background(YomiTheme.surface)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(YomiTheme.border, lineWidth: 0.5))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Manage repositories")

            Button {
                Task { await loadStore(forceRefresh: true) }
            } label: {
                if isRefreshing {
                    ProgressView()
                        .tint(YomiTheme.accentStrong)
                        .scaleEffect(0.65)
                        .frame(width: 42, height: 42)
                        .background(YomiTheme.surface)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(YomiTheme.border, lineWidth: 0.5))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(YomiTheme.textSecondary)
                        .frame(width: 42, height: 42)
                        .background(YomiTheme.surface)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(YomiTheme.border, lineWidth: 0.5))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .buttonStyle(.plain)
            .disabled(isRefreshing)
            .accessibilityLabel("Refresh extension catalog")
        }
    }

    private var filtersBar: some View {
        HStack(spacing: 8) {
            Menu {
                Button("All languages") { languageFilter = "all" }
                ForEach(availableLanguages.filter { $0 != "all" }, id: \.self) { language in
                    Button(language.uppercased()) { languageFilter = language }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "globe")
                        .font(.system(size: 10, weight: .bold))
                    Text(languageFilter == "all" ? "All" : languageFilter.uppercased())
                        .font(YomiFont.caption.weight(.semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .foregroundStyle(YomiTheme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(YomiTheme.surface)
                .overlay(Capsule().stroke(YomiTheme.border, lineWidth: 0.5))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(StoreFilter.allCases, id: \.self) { option in
                        YomiFilterChip(
                            title: option.title,
                            isSelected: storeFilter == option,
                            icon: option.icon
                        ) {
                            withAnimation(.easeOut(duration: 0.16)) { storeFilter = option }
                        }
                    }
                }
            }
        }
    }

    private func makeRow(for group: ExtensionCatalogGroup) -> some View {
        let variant = selectedVariant(for: group)
        let isInstalled = variant.map { installedSourceIds.contains($0.id) } ?? false
        let hasOther = group.variants.contains { installedSourceIds.contains($0.id) } && !isInstalled
        let hasUpdate = group.variants.contains { v in
            if let cur = installedVersions[v.id] { return cur != v.version }
            return false
        }
        let isInstalling = variant.map { installingPackageIds.contains($0.id) } ?? false

        return ExtensionRowView(
            group: group,
            selectedVariant: variant,
            isInstalled: isInstalled,
            hasOtherLanguageInstalled: hasOther,
            isUpdateAvailable: hasUpdate,
            isInstalling: isInstalling,
            onSelectLanguage: { selectedLanguages[group.packageKey] = $0 },
            onInstall: { install($0) },
            onManageInstalled: { isShowingInstalledSources = true }
        )
    }

    private var emptyState: some View {
        let hasActiveQueryOrFilter = !searchQuery.isEmpty || languageFilter != "all" || storeFilter != .all
        return YomiEmptyState(
            icon: "puzzlepiece.extension",
            title: "No Extensions Found",
            message: hasActiveQueryOrFilter
                ? "No extension matches your current search or filters."
                : "Add a repository index URL or pull down to refresh sources.",
            actionTitle: hasActiveQueryOrFilter ? "Clear Filters" : "Manage Repositories"
        ) {
            if hasActiveQueryOrFilter {
                searchQuery = ""
                languageFilter = "all"
                storeFilter = .all
            } else {
                isShowingRepositories = true
            }
        }
        .padding(.top, 24)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(YomiTheme.warning)
            Text(message)
                .font(YomiFont.caption)
                .foregroundStyle(YomiTheme.textSecondary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button {
                errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(YomiTheme.textTertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(YomiTheme.warning.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - State Helpers

    private func refreshInstalledCache() {
        let sources = extensionManager.installedSources
        installedSourceIds = Set(sources.map { $0.manifest.id })
        var versions: [Int64: String] = [:]
        for s in sources {
            versions[s.manifest.id] = s.manifest.version
        }
        installedVersions = versions
    }

    private func recomputeFilteredCatalog() {
        var result = cachedGroups
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            result = result.filter { group in
                group.name.localizedCaseInsensitiveContains(query)
                    || group.packageKey.localizedCaseInsensitiveContains(query)
                    || group.variants.contains {
                        $0.baseUrl.localizedCaseInsensitiveContains(query)
                            || $0.lang.localizedCaseInsensitiveContains(query)
                    }
            }
        }

        if languageFilter != "all" {
            let targetLang = languageFilter.lowercased()
            result = result.filter { group in
                group.variants.contains { $0.lang.lowercased() == targetLang }
            }
        }

        switch storeFilter {
        case .all: break
        case .installed:
            result = result.filter { group in
                group.variants.contains { installedSourceIds.contains($0.id) }
            }
        case .updates:
            result = result.filter { group in
                group.variants.contains { variant in
                    if let cur = installedVersions[variant.id] { return cur != variant.version }
                    return false
                }
            }
        case .nsfw:
            result = result.filter(\.isNsfw)
        }

        filteredGroups = result
        updateGroups = cachedGroups.filter { group in
            group.variants.contains { variant in
                if let cur = installedVersions[variant.id] { return cur != variant.version }
                return false
            }
        }
    }

    private func selectedVariant(for group: ExtensionCatalogGroup) -> RemoteExtensionPackage? {
        guard let defaultVariant = group.defaultVariant else { return nil }
        if let language = selectedLanguages[group.packageKey],
           let chosen = group.variants.first(where: { $0.lang == language }) {
            return chosen
        }
        if let installed = group.variants.first(where: { installedSourceIds.contains($0.id) }) {
            return installed
        }
        return defaultVariant
    }

    // MARK: - Data Loading

    private func loadStore(forceRefresh: Bool = false) async {
        if availablePackages.isEmpty { isLoading = true }
        isRefreshing = true
        errorMessage = nil

        do {
            repos = try await repoRepo.getAllRepos()
            var collected: [Int64: RemoteExtensionPackage] = [:]
            var failures = 0

            await withTaskGroup(of: [RemoteExtensionPackage].self) { group in
                for repo in repos {
                    group.addTask {
                        do {
                            let index = try await RepoManager.shared.fetchRepoIndex(
                                from: repo.url,
                                forceRefresh: forceRefresh
                            )
                            return index.extensions
                        } catch {
                            return []
                        }
                    }
                }

                for await packages in group {
                    if packages.isEmpty { failures += 1 }
                    for package in packages {
                        collected[package.id] = package
                    }
                }
            }

            let packages = Array(collected.values)
            availablePackages = packages
            cachedGroups = ExtensionCatalog.group(packages)
            availableLanguages = ["all"] + Set(packages.map { $0.lang.lowercased() }).sorted()
            refreshInstalledCache()
            recomputeFilteredCatalog()

            if packages.isEmpty && !repos.isEmpty {
                errorMessage = "Could not reach repository servers. Check network connection."
            } else if failures > 0 {
                errorMessage = "\(failures) \(failures == 1 ? "repository" : "repositories") could not be loaded."
            }
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoading = false
        isRefreshing = false
    }

    private func install(_ package: RemoteExtensionPackage) {
        guard !installingPackageIds.contains(package.id) else { return }
        installingPackageIds.insert(package.id)

        Task {
            do {
                _ = try await repoManager.installExtension(package: package)
                extensionManager.reloadInstalledSources()
                refreshInstalledCache()
                recomputeFilteredCatalog()
            } catch {
                errorMessage = "Install failed: \(error.localizedDescription)"
            }
            installingPackageIds.remove(package.id)
        }
    }
}
