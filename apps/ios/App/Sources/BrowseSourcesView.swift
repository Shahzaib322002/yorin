// swiftlint:disable file_length type_body_length function_body_length
import MangaCore
import SourceRuntime
import SwiftUI

/// Browse › Sources: the installed sources of one mode (search and view options, the updates strip, Last used,
/// Pinned, languages or one A to Z list, add-ons, servers), then Get more per repository, with a floating Add.
/// Manga, Anime, Movies & TV and Books each list only their own; "Show every type as tabs" adds kind chips.
struct BrowseSourcesView: View {
    let mode: MediaMode

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    @Environment(\.navigate) private var navigate
    @Environment(\.openURL) private var openURL
    @Environment(\.sourcesAccountSetup) private var accountSetup
    @State private var kind: MediaMode
    @State private var query = ""
    @State private var showingOptions = false
    @State private var addRequest: AddRequest?
    @State private var detail: SourceListItem?
    @State private var uninstalling: SourceItem?
    @State private var pendingUnverified: AvailableItem?
    @State private var editingServer: BookServer?
    @State private var removingServer: ServerRemovalTarget?
    @State private var removingRepo: CloudStreamRepoTarget?
    @AppStorage(BrowseSourcesKeys.lastUsed) private var showLastUsed = true
    @AppStorage(BrowseSourcesKeys.pinned) private var showPinned = true
    @AppStorage(BrowseSourcesKeys.groupByLanguage) private var groupByLanguage = true
    @AppStorage(BrowseSourcesKeys.getMore) private var showGetMore = true
    @AppStorage(BrowseSourcesKeys.everyTypeAsTabs) private var everyTypeAsTabs = false
    @AppStorage(BrowseLastUsed.mediaKey) private var lastMedia = -1
    @AppStorage(BrowseLastUsed.novelKey) private var lastNovel = -1
    private let model = SourcesPageModel.shared
    private var queue = SourceInstallQueue.shared
    private var modes = MediaModeStore.shared

    struct AddRequest: Identifiable {
        let id = UUID()
        let link: String
    }

    init(mode: MediaMode) {
        self.mode = mode
        _kind = State(initialValue: mode)
    }

    private var tab: ExtensionsTab {
        ExtensionsTab(mode: kind)
    }

    private var options: BrowseSourcesOptions {
        BrowseSourcesOptions(
            showLastUsed: showLastUsed,
            showPinned: showPinned,
            groupByLanguage: groupByLanguage,
            showGetMore: showGetMore
        )
    }

    // MARK: Data

    /// The installed sources of the kind, as the list groups them.
    private func installedSources() -> [SourceItem] {
        switch kind {
        case .manga:
            app.sources.map(SourceItem.init)
        case .anime, .moviesTV:
            app.media.sources(for: kind).map { source in
                // An Aniyomi extension on this iPhone lists its language and kind like a Mihon one, and has Latest.
                let onDevice = app.localExtensions.sourceIDs.contains(source.id)
                return SourceItem(
                    id: source.id, name: source.name, lang: source.lang,
                    supportsLatest: onDevice && app.localExtensions.supportsLatest(sourceID: source.id),
                    iconURL: source.iconURL,
                    runtime: onDevice ? "Aniyomi on this iPhone" : nil
                )
            }
        case .novels:
            app.novels.installed.filter { NovelSourceState.shared.isShownInBrowse($0.id) }.map {
                SourceItem(
                    id: $0.id, name: $0.name, lang: $0.lang, supportsLatest: false,
                    iconURL: $0.iconURL.flatMap(URL.init(string:))
                )
            }
        }
    }

    private var lastUsedID: Int64 {
        switch kind {
        case .manga: preferences.lastUsedSource
        case .anime, .moviesTV: Int64(lastMedia)
        case .novels: Int64(lastNovel)
        }
    }

    private func matches(_ name: String) -> Bool {
        let text = query.trimmingCharacters(in: .whitespaces)
        return text.isEmpty || name.localizedCaseInsensitiveContains(text)
    }

    private func sections(_ sources: [SourceItem]) -> [SourceSections.Section] {
        // Only manga follows the languages chosen in Settings; the other kinds list what is installed.
        let languages = kind == .manga
            ? preferences.enabledLanguages.union([app.localSource.lang])
            // Extensions installed on this iPhone were chosen one by one: their languages are shown.
            .union(sources.filter { app.localExtensions.sourceIDs.contains($0.id) }.map(\.lang))
            : Set(sources.map(\.lang))
        return SourceSections.make(
            sources: sources.filter { matches($0.name) },
            pinned: preferences.pinnedSources,
            hidden: preferences.hiddenSources,
            languages: languages,
            lastUsed: lastUsedID,
            options: options
        )
    }

    private func addons(_ items: [SourceListItem]) -> [SourceListItem] {
        items.filter {
            switch $0.target {
            case .addon, .pluginRepo, .cloudStreamRepo: $0.tabs.contains(tab) && matches($0.name)
            default: false
            }
        }
    }

    private var candidates: [SourcesLogic.Candidate] {
        model.available.map(\.candidate)
    }

    private var repos: [SourcesLogic.Repo] {
        model.repos.map { SourcesLogic.Repo(url: $0.url, name: $0.name, tab: $0.tab) }
    }

    private var cards: [SourcesLogic.Card] {
        guard showGetMore else { return [] }
        return SourcesLogic.getMore(
            candidates, repos: repos, tab: tab, languages: preferences.enabledLanguages, query: query
        )
    }

    // MARK: Body

    var body: some View {
        let sources = installedSources()
        let items = model.installedItems(app: app)
        let extras = addons(items)
        // Nothing installed and nothing to install from your repositories: the first-run card.
        let empty = sources.isEmpty && extras.isEmpty && !hasServers && query.isEmpty && cards.isEmpty
        Group {
            if empty, !model.loadedOnce {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if empty {
                BrowseSourcesEmpty(
                    mode: kind,
                    paste: pasteLink,
                    addLink: { addRequest = AddRequest(link: $0) }
                )
            } else {
                list(sources: sources, addons: extras)
            }
        }
        .themedBackground()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !empty || !model.loadedOnce {
                addButton
            }
        }
        .sheet(item: $addRequest) { request in
            SourcesAddSheet(
                initialLink: request.link,
                onChanged: { Task { await model.load(app: app, preferences: preferences) } },
                openServer: { id in
                    addRequest = nil
                    navigate(.yorinServer(id: id))
                },
                openRepo: { serverID, url in
                    addRequest = nil
                    navigate(.cloudStreamRepo(serverID: serverID, url: url))
                }
            )
        }
        .cloudStreamRepoRemoval($removingRepo)
        .sheet(isPresented: $showingOptions) { BrowseSourcesOptionsSheet() }
        .sheet(item: $detail) { item in
            SourceSheet(
                item: item,
                update: model.updates.first { $0.id == item.id },
                libraryTitles: item.sourceIDs.reduce(0) { $0 + (model.libraryCounts[$1] ?? 0) }
            ) {
                Task { await model.remove(item, app: app, preferences: preferences) }
            }
        }
        .sheet(item: $editingServer) { BookServerSheet(editing: $0) }
        .serverRemovalDialog($removingServer)
        .confirmationDialog(
            "Uninstall \(uninstalling?.name ?? "this source")?",
            isPresented: Binding { uninstalling != nil } set: {
                if !$0 {
                    uninstalling = nil
                }
            },
            titleVisibility: .visible,
            presenting: uninstalling
        ) { source in
            Button("Uninstall", role: .destructive) {
                guard let item = model.installedItems(app: app).first(where: {
                    if case .local = $0.target {
                        $0.sourceIDs.contains(source.id)
                    } else {
                        false
                    }
                }) else { return }
                Task { await model.remove(item, app: app, preferences: preferences) }
            }
        } message: { _ in
            Text("Titles in your library stay. You can install it again from its repository.")
        }
        .task { await load() }
        .task { await ExtensionIcons.refreshOnce(app: app, repositories: preferences.extensionRepositories) }
        .onChange(of: queue.finished) { Task { await model.reloadInstalled(app: app, preferences: preferences) } }
        .onChange(of: mode) { _, new in kind = new }
        .alert(
            "Install an unverified source?",
            isPresented: Binding { pendingUnverified != nil } set: {
                if !$0 {
                    pendingUnverified = nil
                }
            }
        ) {
            Button("Install") {
                if let item = pendingUnverified {
                    queue.enqueue([item], app: app)
                }
                pendingUnverified = nil
            }
            Button("Cancel", role: .cancel) { pendingUnverified = nil }
        } message: {
            Text("This source comes from a repo \(Brand.name) doesn't check. Its script runs in its own sandbox, "
                + "but only install sources you trust.")
        }
        .accessibilityIdentifier("browse.sources")
    }

    private func load() async {
        await app.media.start()
        if model.loadedOnce {
            await model.reloadInstalled(app: app, preferences: preferences)
        } else {
            await model.load(app: app, preferences: preferences)
        }
    }

    private var hasServers: Bool {
        switch kind {
        case .manga: false
        case .anime, .moviesTV: !app.media.jellyfin.servers.isEmpty || !app.media.shares.shares.isEmpty
        case .novels: !app.novels.servers.servers.isEmpty
        }
    }

    // MARK: List

    private func list(sources: [SourceItem], addons: [SourceListItem]) -> some View {
        let sections = sections(sources)
        let cards = cards
        return ScrollViewReader { proxy in
            List {
                Section {
                    controls
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    if everyTypeAsTabs {
                        kindChips
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    if onDeviceKind, app.localExtensions.isPaused {
                        LocalExtensionsPausedBanner()
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    updatesStrip
                    installing
                }
                let paused = onDeviceKind && app.localExtensions.isPaused ? app.localExtensions.sourceIDs : []
                ForEach(sections) { section in
                    Section {
                        ForEach(section.sources) { source in
                            BrowseSourceRow(
                                source: source,
                                pinned: preferences.pinnedSources.contains(String(source.id)),
                                open: openRoute(source.id),
                                latest: latestRoute(source),
                                manage: kind == .novels ? nil : { manage(source) },
                                uninstall: app.localExtensions.sourceIDs.contains(source.id)
                                    ? { uninstalling = source } : nil,
                                paused: paused.contains(source.id)
                            )
                        }
                    } header: {
                        sectionHeader(section)
                    }
                    .themedRows()
                }
                serverSections
                addonSections(addons)
                if !app.novels.corrupt.isEmpty, kind == .novels {
                    Section("Needs attention") {
                        ForEach(app.novels.corrupt) { plugin in
                            Label(
                                "\(plugin.name) changed on disk. Reinstall it in Settings › Sources.",
                                systemImage: "exclamationmark.triangle"
                            )
                            .font(.footnote)
                            .foregroundStyle(.orange)
                        }
                    }
                    .themedRows()
                }
                if sections.isEmpty, addons.isEmpty, !query.isEmpty {
                    Section {
                        Text("No installed sources match “\(query)”.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .themedRows()
                }
                if !cards.isEmpty {
                    getMoreSections(cards)
                }
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.interactively)
            .contentMargins(.bottom, 76, for: .scrollContent)
            .refreshable {
                Haptics.play(.press)
                await model.load(app: app, preferences: preferences, reload: true)
            }
            #if DEBUG
            // Screenshots: `-uitest-sources-scroll get-more` scrolls to Get more.
            .task {
                let arguments = ProcessInfo.processInfo.arguments
                if arguments.contains("-uitest-sources-options") {
                    try? await Task.sleep(for: .seconds(2))
                    showingOptions = true
                }
                guard let index = arguments.firstIndex(of: "-uitest-sources-scroll"), index + 1 < arguments.count
                else { return }
                for _ in 0 ..< 3 {
                    try? await Task.sleep(for: .seconds(3))
                    proxy.scrollTo(arguments[index + 1], anchor: .top)
                }
            }
            #endif
        }
    }

    private func openRoute(_ id: Int64) -> Route {
        switch kind {
        case .manga: .source(id: id, listing: .popular)
        case .anime, .moviesTV: .mediaSource(id: id)
        case .novels: .novelSource(id: id)
        }
    }

    /// Manga and Anime list the extensions that run on this iPhone.
    private var onDeviceKind: Bool {
        kind == .manga || kind == .anime
    }

    private func latestRoute(_ source: SourceItem) -> Route? {
        guard source.supportsLatest else { return nil }
        switch kind {
        case .manga: return .source(id: source.id, listing: .latest)
        case .anime: return .mediaSourceRow(sourceID: source.id, rowID: "latest", title: "Latest")
        default: return nil
        }
    }

    /// The source's own sheet: health, pin, hide, remove.
    private func manage(_ source: SourceItem) {
        detail = model.installedItems(app: app).first { $0.isSource && $0.sourceIDs.contains(source.id) }
    }

    // MARK: Header controls

    private var controls: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search \(kind.title) sources", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Button { showingOptions = true } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.readableAccent(on: palette.background))
                    .frame(width: 44, height: 44)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("View options")
            .accessibilityIdentifier("browse.sources.options")
        }
        .padding(.horizontal, 16)
    }

    /// "Show every type as tabs": the modes that are on, switching the kind inside Browse only.
    private var kindChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(modes.visibleModes) { item in
                    let selected = kind == item
                    Button {
                        Motion.animate(.easeInOut(duration: 0.2)) { kind = item }
                        Haptics.play(.selection)
                    } label: {
                        Text(item.title)
                            .font(.footnote.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Color(.systemBackground) : Color.primary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(selected ? Color.primary : Color.primary.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("browse.kind.\(item.rawValue)")
                }
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private var updatesStrip: some View {
        let updates = model.updates.filter { $0.tabs.contains(tab) }
        if !updates.isEmpty {
            SourcesUpdatesStrip(updates: updates) { queue.enqueue(updates, app: app) }
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        if !queue.failures.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(queue.failures, id: \.id) { failure in
                    Label(failure.message, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Button("Dismiss") { queue.dismissFailures() }.font(.footnote.weight(.semibold))
            }
            .listRowBackground(Color.clear)
        }
    }

    /// The run in progress, one line each with its own progress.
    @ViewBuilder
    private var installing: some View {
        let active = queue.items.filter { queue.state($0.id).isActive }
        if !active.isEmpty {
            ForEach(active) { item in
                HStack(spacing: 12) {
                    SourceIcon(name: item.name, url: item.iconURL, size: 36)
                    Text(item.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 8)
                    SourceGetControl(state: queue.state(item.id)) {}
                }
                .listRowBackground(Color.clear)
            }
        }
    }

    // MARK: Section headers

    private func headerLabel(_ title: String) -> some View {
        Text(title).modifier(SourcesHeaderStyle()).accessibilityAddTraits(.isHeader)
    }

    /// A section title, and the Hide or One list button of the sections that have one.
    @ViewBuilder
    private func sectionHeader(_ section: SourceSections.Section) -> some View {
        switch section.kind {
        case .lastUsed:
            headerWithButton(section.title, button: "Hide") { showLastUsed = false }
        case .pinned:
            headerWithButton(section.title, button: "Hide") { showPinned = false }
        case .all:
            headerLabel(section.title)
        case .server:
            headerLabel("\(section.title) · \(section.sources.count)")
        case .language:
            if section.id == firstLanguageID {
                headerWithButton(section.title, button: "One list") { groupByLanguage = false }
            } else {
                headerLabel(section.title)
            }
        }
    }

    private var firstLanguageID: String? {
        sections(installedSources()).first {
            if case .language = $0.kind {
                true
            } else {
                false
            }
        }?.id
    }

    private func headerWithButton(_ title: String, button: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title).modifier(SourcesHeaderStyle()).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button(action: action) {
                Label(button, systemImage: "eye.slash")
                    .labelStyle(.titleAndIcon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(nil)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(button) \(title)")
        }
    }

    // MARK: Servers and add-ons

    @ViewBuilder
    private var serverSections: some View {
        switch kind {
        case .anime, .moviesTV:
            MediaServersBrowseSection(removing: $removingServer)
            MediaSharesBrowseSection(removing: $removingServer)
        case .novels:
            Section {
                NavigationLink(value: Route.gutenberg) {
                    BookServerRow(
                        symbol: "text.book.closed.fill", name: "Project Gutenberg",
                        subtitle: "Free public-domain books"
                    )
                }
                ForEach(app.novels.servers.servers) { server in
                    NavigationLink(value: Route.bookServer(sourceID: server.sourceID)) {
                        BookServerRow(symbol: server.preset.symbol, name: server.name, subtitle: server.preset.title)
                    }
                    .swipeActions {
                        Button("Remove", role: .destructive) {
                            removingServer = ServerRemovalTarget(kind: .book(server.sourceID), name: server.name)
                        }
                        Button("Edit") { editingServer = server }.tint(.blue)
                    }
                    .removeServerMenu(
                        ServerRemovalTarget(kind: .book(server.sourceID), name: server.name),
                        request: $removingServer
                    )
                }
            } header: {
                headerLabel("Catalogs")
            }
            .themedRows()
        case .manga:
            EmptyView()
        }
    }

    /// Sources first (add-ons, CloudStream ones under their repository's name), then the repositories apart.
    @ViewBuilder
    private func addonSections(_ addons: [SourceListItem]) -> some View {
        let split = CloudStreamRepoLogic.grouped(
            addons.filter { !$0.isRepository }, group: \.group, isLead: { _ in false }
        )
        let repos = addons.filter(\.isRepository)
        if !split.plain.isEmpty {
            Section {
                ForEach(split.plain) { addonRow($0) }
            } header: {
                headerLabel("Add-ons")
            }
            .themedRows()
        }
        ForEach(split.groups, id: \.name) { group in
            Section {
                ForEach(group.items) { addonRow($0) }
            } header: {
                headerLabel(group.name)
            }
            .themedRows()
        }
        if !repos.isEmpty {
            Section {
                ForEach(repos) { addonRow($0) }
            } header: {
                headerLabel("Repositories")
            }
            .themedRows()
        }
    }

    private func addonRow(_ item: SourceListItem) -> some View {
        let route: Route? = switch item.target {
        case let .addon(key): addonBrowses(key) ? .stremioAddonBrowse(key: key) : .stremioAddon(key: key)
        case .pluginRepo: .mediaPlugins
        case let .cloudStreamRepo(serverID, url): .cloudStreamRepo(serverID: serverID, url: url)
        default: nil
        }
        return Group {
            if let route {
                Button { navigate(route) } label: {
                    HStack(spacing: 12) {
                        SourceMark(name: item.name, url: item.iconURL, tone: item.health.tone)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(.body).lineLimit(1)
                            HStack(spacing: 6) {
                                SourceKindBadge(text: item.badge)
                                Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                .contextMenu {
                    if case let .addon(key) = item.target {
                        Button("Add-on settings", systemImage: "gearshape") { navigate(.stremioAddon(key: key)) }
                    }
                    if case let .cloudStreamRepo(serverID, url) = item.target {
                        Button("Remove repository", systemImage: "trash", role: .destructive) {
                            removingRepo = CloudStreamRepoTarget(serverID: serverID, url: url, name: item.name)
                        }
                    }
                }
            }
        }
    }

    /// An add-on with catalogs opens its titles; a stream-only one has nothing to browse and opens its settings.
    private func addonBrowses(_ key: String) -> Bool {
        app.media.stremio.addons.first { $0.key == key }?.manifest.catalogs.isEmpty == false
    }

    // MARK: Get more

    @ViewBuilder
    private func getMoreSections(_ cards: [SourcesLogic.Card]) -> some View {
        Section {} header: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Get more").font(.title2.weight(.bold)).foregroundStyle(.primary).textCase(nil)
                Text("\(kind.title) sources from your repositories")
                    .font(.subheadline).textCase(nil)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
        .id("get-more")
        let byID = Dictionary(model.available.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        ForEach(Array(cards.enumerated()), id: \.element.url) { index, card in
            let items = card.ids.compactMap { byID[$0] }
            Section {
                if index == 0 {
                    cardHeader(card, items: items)
                    ForEach(items.prefix(SourcesLogic.cardPreview)) { item in
                        availableRow(item)
                    }
                    if items.count > SourcesLogic.cardPreview {
                        NavigationLink {
                            RepositoryPage(url: card.url, tab: tab)
                        } label: {
                            Text("Show all \(items.count)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.readableAccent(on: palette.background))
                                .frame(maxWidth: .infinity)
                        }
                    }
                } else {
                    NavigationLink {
                        RepositoryPage(url: card.url, tab: tab)
                    } label: {
                        HStack(spacing: 12) {
                            SourceIcon(name: card.name, size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(card.name).font(.subheadline.weight(.bold)).lineLimit(1)
                                Text(SourcesLogic.cardLine(count: card.ids.count, languages: card.languages))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
            }
            .themedRows()
        }
    }

    private func cardHeader(_ card: SourcesLogic.Card, items: [AvailableItem]) -> some View {
        HStack(spacing: 12) {
            SourceIcon(name: card.name, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(card.name).font(.subheadline.weight(.bold)).lineLimit(1)
                Text(SourcesLogic.cardLine(count: card.ids.count, languages: card.languages))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            Button("Install all") { installAll(items) }
                .buttonStyle(.plain)
                .font(.footnote.weight(.bold))
                .foregroundStyle(palette.readableAccent(on: palette.background))
                .frame(minHeight: 44)
                .accessibilityLabel("Install all \(items.count) from \(card.name)")
        }
    }

    private func availableRow(_ item: AvailableItem) -> some View {
        HStack(spacing: 12) {
            SourceIcon(name: item.name, url: item.iconURL, size: 36).opacity(0.9)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.body).lineLimit(1)
                Text(SourceSections.languageName(item.lang) + (item.unverified ? " · Unverified repo" : ""))
                    .font(.caption)
                    .foregroundStyle(item.unverified ? Color.orange : Color.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            SourceGetControl(state: queue.state(item.id), title: "Install") { install(item) }
        }
    }

    private func install(_ item: AvailableItem) {
        if item.unverified {
            pendingUnverified = item
        } else {
            queue.enqueue([item], app: app)
        }
    }

    /// Install all of a card: sources of a repo Yorin does not check are left to be installed one by one.
    private func installAll(_ items: [AvailableItem]) {
        queue.enqueue(items.filter { !$0.unverified }, app: app)
        if items.contains(where: \.unverified) {
            Haptics.play(.warning)
        }
    }

    // MARK: Add

    private var addButton: some View {
        HStack {
            Spacer()
            Button { addRequest = AddRequest(link: "") } label: {
                Label("Add", systemImage: "plus")
                    .labelStyle(.titleAndIcon)
                    .font(.body.weight(.bold))
                    .foregroundStyle(palette.onPrimary)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 52)
                    .background(palette.primary, in: Capsule())
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("browse.sources.add")
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private func looksLikeLink(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !trimmed.contains(" ")
            && (trimmed.contains("://") || trimmed.hasPrefix("stremio:") || trimmed.hasPrefix("cloudstreamrepo:"))
    }

    private func pasteLink() {
        let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        addRequest = AddRequest(link: looksLikeLink(text) ? text : "")
    }
}

/// The small spaced caps above a card.
private struct SourcesHeaderStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.caption.weight(.semibold))
            .tracking(0.7)
            .textCase(.uppercase)
            .foregroundStyle(.secondary)
    }
}

// MARK: - Row

/// One source: tap to browse popular, "Latest" for latest updates, swipe to pin or hide.
private struct BrowseSourceRow: View {
    let source: SourceItem
    let pinned: Bool
    let open: Route
    let latest: Route?
    /// Opens the source's sheet; nil where there is none.
    let manage: (() -> Void)?
    /// Uninstalls the extension on this iPhone the source belongs to; nil for every other source.
    var uninstall: (() -> Void)?
    /// An extension on this iPhone waiting for its runtime (board ios-ExtPaused): dimmed, "Paused", not opened.
    var paused = false

    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    @Environment(\.navigate) private var navigate

    /// "English · Aidoku", as Aidoku's source list shows language and kind.
    private var subtitle: String {
        [SourceSections.languageName(source.lang), source.runtime].compactMap(\.self).joined(separator: " · ")
    }

    var body: some View {
        Button {
            // A paused source waits for its runtime (the banner above offers Try again).
            if !paused {
                navigate(open)
            }
        } label: {
            HStack(spacing: 12) {
                SourceIcon(name: source.name, url: source.iconURL, size: 40)
                    .overlay(alignment: .bottomTrailing) { SourceHealthDotView(sourceID: source.id).offset(x: 3, y: 3) }
                    .opacity(paused ? 0.5 : 1)
                // The Latest button goes under the name at accessibility text sizes.
                AdaptiveStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        SourceTitle(name: source.name, isNSFW: source.isNSFW)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .adaptiveLineLimit(1)
                    }
                    // Dimmed, but the "Paused" label stays readable.
                    .opacity(paused ? 0.6 : 1)
                    Spacer(minLength: 0)
                    if pinned {
                        Image(systemName: "pin.fill")
                            .font(.caption)
                            .foregroundStyle(palette.primary)
                            .accessibilityLabel("Pinned")
                    }
                    if paused {
                        Text("Paused")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    } else if let latest {
                        Button { navigate(latest) } label: {
                            Text("Latest")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.readableAccent(on: palette.background))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(palette.primary.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.borderless)
                        .fixedSize()
                        .accessibilityHidden(true)
                    }
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
        .accessibilityActions {
            if let latest {
                Button("Latest") { navigate(latest) }
            }
            Button(pinned ? "Unpin" : "Pin") { preferences.togglePinned(source.id) }
            Button("Hide") { preferences.hiddenSources.insert(String(source.id)) }
        }
        .swipeActions(edge: .trailing) {
            Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin") {
                preferences.togglePinned(source.id)
            }
            .tint(palette.primary)
            Button("Hide", systemImage: "eye.slash") {
                preferences.hiddenSources.insert(String(source.id))
            }
            .tint(.gray)
            if let uninstall {
                Button("Uninstall", systemImage: "trash", action: uninstall)
                    .tint(.red)
            }
        }
        .contextMenu {
            Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin") {
                preferences.togglePinned(source.id)
            }
            if let manage {
                Button("Details and remove…", systemImage: "info.circle", action: manage)
            }
            if let uninstall {
                Button("Uninstall", systemImage: "trash", role: .destructive, action: uninstall)
            }
            if open == .source(id: source.id, listing: .popular) {
                Button("Settings", systemImage: "gearshape") { navigate(.sourceSettings(id: source.id)) }
            }
        }
    }
}

// MARK: - Updates strip

/// "2 updates · Kumo Anime, Sakura Subs · Update all".
struct SourcesUpdatesStrip: View {
    let updates: [AvailableItem]
    let updateAll: () -> Void

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let card = palette.card(dark: colorScheme == .dark)
        HStack(spacing: 12) {
            // Up to three logos, overlapping, each ringed in the card colour.
            HStack(spacing: -8) {
                ForEach(Array(updates.prefix(3).enumerated()), id: \.element.id) { index, item in
                    SourceIcon(name: item.name, url: item.iconURL, size: 28)
                        .padding(2)
                        .background(card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .zIndex(Double(3 - index))
                }
            }
            .padding(.leading, 2)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(updates.count) update\(updates.count == 1 ? "" : "s")")
                    .font(.subheadline.weight(.bold))
                Text(updates.map(\.name).joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button("Update all", action: updateAll)
                .buttonStyle(.plain)
                .font(.footnote.weight(.bold))
                .foregroundStyle(palette.onPrimary)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(palette.primary, in: Capsule())
                .fixedSize()
                .accessibilityIdentifier("sources-update-all")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .sourcesCard()
    }
}

// MARK: - View options

/// "Show in Sources": the four sections' switches. The same settings the section headers' Hide buttons flip.
struct BrowseSourcesOptionsSheet: View {
    @AppStorage(BrowseSourcesKeys.lastUsed) private var showLastUsed = true
    @AppStorage(BrowseSourcesKeys.pinned) private var showPinned = true
    @AppStorage(BrowseSourcesKeys.groupByLanguage) private var groupByLanguage = true
    @AppStorage(BrowseSourcesKeys.getMore) private var showGetMore = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("Last used", "Your most recent source on top", $showLastUsed)
                    row("Pinned", "Sources you pinned", $showPinned)
                    row("Group by language", "Off: one list, A to Z", $groupByLanguage)
                    row("Get more", "Sources you can install, per repository", $showGetMore)
                } footer: {
                    Text("All on by default. Each section header also has a Hide button.")
                }
                .themedRows()
            }
            .themedBackground()
            .navigationTitle("Show in Sources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }

    private func row(_ title: String, _ subtitle: String, _ binding: Binding<Bool>) -> some View {
        Toggle(isOn: binding) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .tint(palette.primary)
        .accessibilityIdentifier("browse.sources.option.\(title)")
    }
}

// MARK: - Empty

/// A mode with no sources: paste a link, copy from the account, and what a repository is.
struct BrowseSourcesEmpty: View {
    let mode: MediaMode
    let paste: () -> Void
    let addLink: (String) -> Void

    @Environment(\.sourcesAccountSetup) private var setup
    @Environment(\.openURL) private var openURL
    @Environment(\.palette) private var palette

    private var cardTitle: String {
        switch mode {
        case .manga: "Add a repository or server"
        case .anime, .moviesTV: "Add a repository or add-on"
        case .novels: "Add a plugin repository or catalog"
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(palette.readableAccent(on: palette.background))
                    Text("No \(mode.title) sources yet").font(.title3.weight(.bold))
                    Text("Yorin comes without sources. Add one link, then install what you want from the list "
                        + "that appears here.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 28)
                VStack(spacing: 10) {
                    pasteCard
                    accountCard
                }
                .padding(.horizontal, 16)
                Button("What is a repository?") { openURL(Brand.sourcesGuide) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.readableAccent(on: palette.background))
                    .frame(minHeight: 44)
                    .padding(.top, 14)
            }
        }
    }

    private var pasteCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(cardTitle).font(.subheadline.weight(.bold))
                Text("Paste its link. Yorin works out what it is and shows the \(mode.title) sources in it, "
                    + "ready to install.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button { addLink("") } label: {
                    HStack {
                        Image(systemName: "link").foregroundStyle(.secondary)
                        Text("https://…").foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Type or paste a link")
                Button("Paste", action: paste)
                    .buttonStyle(.plain)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(palette.onPrimary)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(palette.primary, in: Capsule())
                    .accessibilityIdentifier("browse.sources.paste")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sourcesCard()
    }

    @ViewBuilder
    private var accountCard: some View {
        if let setup, let summary = setup.summary() {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .foregroundStyle(palette.readableAccent(on: palette.background))
                    .frame(width: 34, height: 34)
                    .background(palette.primary.opacity(0.16), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("Copy from your other devices").font(.subheadline.weight(.semibold))
                    Text("\(summary.count) sources in your Yorin account")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("Copy") { setup.open() }
                    .buttonStyle(.plain)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(palette.readableAccent(on: palette.background))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 34)
                    .background(palette.primary.opacity(0.16), in: Capsule())
            }
            .padding(14)
            .sourcesCard()
        }
    }
}

// MARK: - Candidates and last used

extension AvailableItem {
    /// What `SourcesLogic` reads.
    var candidate: SourcesLogic.Candidate {
        var installable = true
        if case .provider = origin {
            installable = false
        }
        return SourcesLogic.Candidate(
            id: id, repository: repository, name: name, lang: lang, tabs: tabs,
            installed: installed, hasUpdate: hasUpdate, runnable: runnable, installable: installable
        )
    }
}

/// The last source opened in Anime and Movies & TV, and in Books (manga keeps `AppPreferences.lastUsedSource`).
enum BrowseLastUsed {
    static let mediaKey = "browse_last_used_media_source"
    static let novelKey = "browse_last_used_novel_source"

    static func recordMedia(_ id: Int64, defaults: UserDefaults = .standard) {
        defaults.set(Int(id), forKey: mediaKey)
    }

    static func recordNovel(_ id: Int64, defaults: UserDefaults = .standard) {
        defaults.set(Int(id), forKey: novelKey)
    }
}
