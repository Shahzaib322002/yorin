import MangaData
import MediaCore
import Observation
import SwiftUI

/// Loads one mode's library: Continue watching, the category tabs and their entries.
@MainActor
@Observable
final class MediaLibraryModel {
    var continueWatching: [MediaHistoryItem] = []
    var tabs: [MediaLibraryTab] = []
    var items: [MediaLibraryItem] = []
    var loaded = false
    /// Tracker status dots by media id.
    var badges: [Int64: MediaTrackBadge] = [:]

    func load(database: AppDatabase, mode: MediaMode) async {
        do {
            var categories = try await database.mediaCategories()
            let missing = MediaLibraryGrouping.missingDefaults(in: categories)
            // First visit: the five status categories, in order.
            if !missing.isEmpty, categories.allSatisfy({ MediaStatus(rawValue: $0.name) == nil }) {
                for status in missing {
                    _ = try await database.createMediaCategory(named: status.rawValue)
                }
                categories = try await database.mediaCategories()
            }
            var library = try await database.mediaLibrary(kinds: mode.kinds).map(MediaLibraryItem.init)
            if mode == .anime, AnimeSeasonGrouping.isOn {
                let anilistIDs = try await database.externalIDs(provider: MediaExternalProvider.anilist)
                library = AnimeSeasonGrouping.group(
                    library,
                    memberships: AnimeSeasonGrouping.memberships(anilistIDs: anilistIDs)
                )
                Task {
                    if await AnimeSeasonGrouping.fill(anilistIDs: anilistIDs) {
                        MediaModeStore.shared.libraryChanged()
                    }
                }
            }
            items = library
            tabs = MediaLibraryGrouping.tabs(categories: categories, items: library)
            continueWatching = try await database.continueWatching(limit: 20, kinds: mode.kinds)
        } catch {
            items = []
            tabs = []
        }
        loaded = true
        // The Home Screen widget shows the same Continue Watching, all modes (its own query).
        await WidgetDataPublisher.shared.publishContinueWatching(database: database)
    }
}

/// The Anime or Movies & TV library: Continue watching, then capsule category tabs over a poster grid. A long press
/// starts multi-select with a bottom bar (Categories · Watched · Unwatched · Remove); the tune button opens Display.
struct MediaLibraryView: View {
    let mode: MediaMode

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @State private var model = MediaLibraryModel()
    @State private var selectedTab: Int64 = 0
    @State private var shelf: MediaShelf = .all
    @State private var playback: PresentedPlayback?
    @State private var error: String?
    @State private var selection: Set<Int64> = []
    @State private var selecting = false
    @State private var categorizing: [MediaLibraryItem]?
    @State private var showingDisplay = false
    @AppStorage private var sourceFilter: String
    private let display: MediaLibraryDisplayPrefs
    private var store = MediaModeStore.shared

    private static var displayDetents: Set<PresentationDetent> {
        #if DEBUG
            // `-uitest-media-display` opens it tall, for screenshots.
            if ProcessInfo.processInfo.arguments.contains("-uitest-media-display") {
                return [.large]
            }
        #endif
        return [.medium, .large]
    }

    init(mode: MediaMode) {
        self.mode = mode
        display = MediaLibraryDisplayPrefs(mode: mode)
        _sourceFilter = AppStorage(wrappedValue: LibrarySourceFilter.all.rawValue, MediaLibraryDisplayKeys.source(mode))
    }

    /// Servers and shares, for the strip, the Source filter and the poster badges (empty for most people).
    private var servers: [LibraryServer] {
        app.media.libraryServers
    }

    /// The Source chips: only with servers, and in Anime only with a Jellyfin or Emby server (whose chip shows its
    /// anime) or once a title from a server is in it.
    private var sourceOptions: [(filter: LibrarySourceFilter, title: String)] {
        let servers = servers
        let ids = Set(servers.map(\.sourceID))
        let hasMediaServer = servers.contains { !$0.kind.isShare }
        guard mode == .moviesTV || hasMediaServer || model.items.contains(where: { ids.contains($0.sourceID) })
        else { return [] }
        return LibrarySourceFilter.options(servers: servers)
    }

    /// The Jellyfin or Emby server whose chip is picked: its own library replaces the saved titles.
    private var chipServer: LibraryServer? {
        guard !sourceOptions.isEmpty, !selecting else { return nil }
        return LibraryServers.libraryServer(LibrarySourceFilter(rawValue: sourceFilter), servers: servers)
    }

    private var sourceSelection: Binding<String> {
        Binding {
            LibrarySourceFilter(rawValue: sourceFilter).resolved(servers: servers).rawValue
        } set: {
            sourceFilter = $0
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if model.loaded, !selecting {
                    // Recommendations friends sent for this mode (Yorin account); nothing when there are none.
                    FromFriendsRow(mode: mode)
                }
                if model.loaded, !selecting {
                    // Jellyfin / Emby servers and shared folders; nothing when there are none.
                    LibraryServersStrip()
                }
                if model.loaded, model.items.isEmpty, chipServer == nil {
                    MediaEmptyState(mode: mode)
                        .padding(.top, 60)
                } else {
                    if !ContinueWatchingStore.shared.visible(model.continueWatching).isEmpty, display.continueWatching,
                       !selecting {
                        continueRow
                    }
                    let sources = sourceOptions
                    if !sources.isEmpty {
                        CapsuleTabs(
                            items: sources.map { .init(id: $0.filter.rawValue, title: $0.title) },
                            selection: sourceSelection
                        )
                    }
                    if mode == .moviesTV {
                        CapsuleTabs(
                            items: MediaShelf.allCases.map { .init(id: $0, title: $0.rawValue) },
                            selection: $shelf
                        )
                    }
                    if let server = chipServer {
                        // A server chip: the server's own library for this section, saved titles marked.
                        ServerLibraryGrid(
                            server: server,
                            section: ServerLibraryBrowse.section(anime: mode == .anime, shelf: shelf.rawValue),
                            saved: Set(model.items.filter { $0.sourceID == server.sourceID }.map(\.url))
                        )
                    } else {
                        if display.categoryLayout == .tabs {
                            categoryTabs
                        }
                        grid
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .themedBackground()
        .refreshable {
            await MediaUpdateService.shared.refresh(app: app, preferences: preferences, trigger: .manual)
            await reload()
        }
        .task(id: store.libraryVersion) { await reload() }
        #if DEBUG
            // `-uitest-media-display`: opens the Display sheet for screenshots.
            .task {
                if ProcessInfo.processInfo.arguments.contains("-uitest-media-display") {
                    try? await Task.sleep(for: .seconds(1.5))
                    showingDisplay = true
                }
            }
        #endif
            .task(id: app.mediaTracking.revision) { model.badges = await app.mediaTracking.badges() }
            .mediaPlayback($playback)
            .toolbar { toolbar }
            .navigationTitle(selecting ? "\(selection.count) selected" : mode.title)
            .toolbar(selecting ? .hidden : .automatic, for: .tabBar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selecting {
                    selectionBar.transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(Motion.list, value: selecting)
            .sheet(isPresented: $showingDisplay) {
                MediaLibraryDisplaySheet(mode: mode)
                    .presentationDetents(Self.displayDetents)
                    .presentationDragIndicator(.visible)
                    .formSheetSizing()
            }
            .sheet(isPresented: Binding { categorizing != nil } set: {
                if !$0 {
                    categorizing = nil
                }
            }) {
                MediaCategoriesSheet(items: categorizing ?? []) { checks in
                    applyCategories(checks, to: categorizing ?? [])
                }
                .presentationDetents([.medium, .large])
                .formSheetSizing()
            }
            .alert("Couldn't play", isPresented: Binding { error != nil } set: {
                if !$0 {
                    error = nil
                }
            }) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if selecting {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Select all") {
                    Haptics.play(.selection)
                    selection.formUnion(currentItems.map(\.id))
                }
                Button("Done") { endSelection() }
                    .fontWeight(.semibold)
            }
        } else if !model.items.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Display", systemImage: "slider.horizontal.3") { showingDisplay = true }
            }
        }
    }

    private func reload() async {
        await model.load(database: app.database, mode: mode)
        if !model.tabs.contains(where: { $0.id == selectedTab }) {
            selectedTab = model.tabs.first { !$0.items.isEmpty }?.id ?? model.tabs.first?.id ?? 0
        }
        selection.formIntersection(Set(model.items.map(\.id)))
    }

    private var continueRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            MediaSectionHeader(title: "Continue watching", systemImage: "play.circle")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(ContinueWatchingStore.shared.visible(model.continueWatching)) { item in
                        Button {
                            resume(item)
                        } label: {
                            ContinueWatchingCard(item: item)
                        }
                        .buttonStyle(.plain)
                        .continueWatchingRemovable(item)
                        .contextMenu {
                            Button("Details", systemImage: "info.circle") {
                                navigate(.mediaDetail(item.target))
                            }
                            // Hides the card only: the history and progress stay.
                            ContinueWatchingRemoveButton(item: item)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }

    private var categoryTabs: some View {
        CapsuleTabs(
            items: model.tabs.map {
                .init(id: $0.id, title: $0.name, count: display.counts ? filtered($0.items).count : nil)
            },
            selection: $selectedTab
        )
    }

    private func filtered(_ items: [MediaLibraryItem]) -> [MediaLibraryItem] {
        let filter = sourceOptions.isEmpty ? .all : LibrarySourceFilter(rawValue: sourceFilter)
        return LibraryServers.filter(items.filter { shelf.includes($0.kind) }, filter, servers: servers) { $0.sourceID }
    }

    /// One category's titles, shown (and sorted) by the title "English titles" picks.
    private func items(in tab: MediaLibraryTab) -> [MediaLibraryItem] {
        let aliases = TitleAliases.shared
        let items = filtered(tab.items).map { item in
            var item = item
            item.title = aliases.display(item.title, kind: TitleAliases.kind(item.kind))
            return item
        }
        return display.sort.sorted(items, reversed: display.reversed) { $0.sortFields }
    }

    /// Categories with titles, for Sections.
    private var sectionTabs: [MediaLibraryTab] {
        model.tabs.filter { !filtered($0.items).isEmpty }
    }

    private var currentItems: [MediaLibraryItem] {
        if display.categoryLayout == .sections {
            var seen = Set<Int64>()
            return sectionTabs.flatMap { items(in: $0) }.filter { seen.insert($0.id).inserted }
        }
        return model.tabs.first { $0.id == selectedTab }.map(items(in:)) ?? []
    }

    @ViewBuilder
    private var grid: some View {
        if display.categoryLayout == .sections, !sectionTabs.isEmpty {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(sectionTabs) { tab in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(tab.name).font(.headline).accessibilityAddTraits(.isHeader)
                            if display.counts {
                                Text("\(items(in: tab).count)").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 16)
                        content(items(in: tab))
                    }
                }
            }
        } else {
            let items = currentItems
            if items.isEmpty {
                ContentUnavailableView(
                    "Nothing here yet",
                    systemImage: model.tabs.first { $0.id == selectedTab }?.status?.systemImage ?? "folder",
                    description: Text("Long-press a title to move it to this category.")
                )
                .padding(.top, 20)
            } else {
                content(items)
            }
        }
    }

    private func tap(_ item: MediaLibraryItem) {
        guard selecting else {
            navigate(.mediaDetail(item.target))
            return
        }
        toggle(item)
    }

    private func longPress(_ item: MediaLibraryItem) {
        Haptics.play(.press)
        if selecting {
            toggle(item)
        } else {
            selecting = true
            selection = [item.id]
        }
    }

    private func toggle(_ item: MediaLibraryItem) {
        Haptics.play(.selection)
        if selection.contains(item.id) {
            selection.remove(item.id)
        } else {
            selection.insert(item.id)
        }
        if selection.isEmpty {
            endSelection()
        }
    }

    private func endSelection() {
        selecting = false
        selection = []
    }

    private var selectedItems: [MediaLibraryItem] {
        model.items.filter { selection.contains($0.id) }
    }

    // MARK: Selection bar

    private var selectionBar: some View {
        HStack(spacing: 0) {
            barButton("Categories", systemImage: "folder") { categorizing = selectedItems }
            barButton("Watched", systemImage: "checkmark.circle") { markSeen(true) }
            barButton("Unwatched", systemImage: "circle") { markSeen(false) }
            barButton("Remove", systemImage: "trash", destructive: true) { removeSelected() }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(palette.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) {
            Rectangle().fill(.primary.opacity(0.1)).frame(height: 0.5)
        }
    }

    private func barButton(
        _ title: String,
        systemImage: String,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage).font(.system(size: 19))
                Text(title).font(.caption2.weight(.medium))
            }
            .foregroundStyle(destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func markSeen(_ seen: Bool) {
        let ids = Array(selection)
        Task {
            try? await app.database.setAllSeen(mediaIDs: ids, seen)
            Haptics.play(.success)
            endSelection()
            store.libraryChanged()
        }
    }

    private func removeSelected() {
        let ids = Array(selection)
        Task {
            for id in ids {
                try? await app.database.setMediaFavorite(mediaID: id, false)
            }
            Haptics.play(.success)
            endSelection()
            store.libraryChanged()
        }
    }

    private func applyCategories(_ checks: [Int64: MediaCategoryCheck], to items: [MediaLibraryItem]) {
        let changes = MediaCategorySelection.apply(checks, to: items)
        Task {
            for (id, categories) in changes {
                try? await app.database.setMediaCategories(mediaID: id, categories)
            }
            endSelection()
            store.libraryChanged()
        }
    }

    private func resume(_ item: MediaHistoryItem) {
        Task {
            do {
                try await CardPlay.resume(
                    item, app: app, incognito: preferences.incognitoMode, navigate: navigate
                ) { playback = $0 }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: Layout and badges

private extension MediaLibraryView {
    /// Downloaded episodes by title, when the badge is on.
    var downloadCounts: [Int64: Int] {
        guard display.downloadedBadge else { return [:] }
        return Dictionary(grouping: MediaDownloadCenter.shared.downloaded, by: \.mediaID).mapValues(\.count)
    }

    func downloaded(_ item: MediaLibraryItem, in counts: [Int64: Int]) -> Int {
        (item.groupedIDs.isEmpty ? [item.id] : item.groupedIDs).reduce(0) { $0 + (counts[$1] ?? 0) }
    }

    func language(_ item: MediaLibraryItem) -> String? {
        guard display.languageBadge, let lang = app.media.source(id: item.sourceID)?.lang, !lang.isEmpty else {
            return nil
        }
        return lang.uppercased()
    }

    func content(_ items: [MediaLibraryItem]) -> some View {
        Group {
            if display.layout == .list {
                listRows(items)
            } else {
                posterGrid(items)
            }
        }
        .padding(.horizontal, 16)
        .animation(Motion.list, value: items.map(\.id))
    }

    func listRows(_ items: [MediaLibraryItem]) -> some View {
        let servers = servers
        let counts = downloadCounts
        return LazyVStack(spacing: 8) {
            ForEach(items) { item in
                MediaListRow(
                    title: item.title,
                    coverURL: item.coverURL,
                    progress: item.progress,
                    subtitle: item.seasonBadge ?? (item.total > 0 ? "\(item.seen)/\(item.total) watched" : nil),
                    badges: CoverBadges(
                        unread: display.unwatchedBadge ? item.newEpisodes : 0,
                        showUnread: .count,
                        downloaded: downloaded(item, in: counts),
                        language: language(item)
                    ),
                    trackBadge: model.badges[item.id],
                    serverBadge: LibraryServers.badge(sourceID: item.sourceID, servers: servers),
                    selected: selecting ? selection.contains(item.id) : nil
                )
                .onTapGesture { tap(item) }
                .onLongPressGesture { longPress(item) }
                .accessibilityAction(named: selecting ? "Toggle selection" : "Select") { longPress(item) }
            }
        }
    }

    func posterGrid(_ items: [MediaLibraryItem]) -> some View {
        let servers = servers
        let counts = downloadCounts
        return LazyVGrid(columns: gridColumns(size: display.gridSize), spacing: 14) {
            ForEach(items) { item in
                MediaPosterCell(
                    title: item.title,
                    coverURL: item.coverURL,
                    progress: item.progress,
                    newEpisodes: item.newEpisodes,
                    subtitle: item.seasonBadge ?? (item.total > 0 ? "\(item.seen)/\(item.total) watched" : nil),
                    trackBadge: model.badges[item.id],
                    serverBadge: LibraryServers.badge(sourceID: item.sourceID, servers: servers),
                    selected: selecting ? selection.contains(item.id) : nil,
                    layout: display.layout,
                    showsNewBadge: display.unwatchedBadge,
                    downloaded: downloaded(item, in: counts),
                    language: language(item)
                )
                .onTapGesture { tap(item) }
                .onLongPressGesture { longPress(item) }
                .accessibilityAction(named: selecting ? "Toggle selection" : "Select") { longPress(item) }
            }
        }
    }
}

/// The empty library: what the mode is for and where to start.
struct MediaEmptyState: View {
    let mode: MediaMode

    @Environment(\.navigate) private var navigate

    var body: some View {
        ContentUnavailableView {
            Label(mode == .anime ? "No anime yet" : "No shows or movies yet", systemImage: mode.libraryTabImage)
        } description: {
            Text(mode == .anime
                ? "Find a series in Browse and add it to your library. It shows up here with your progress."
                : "Find movies and shows in Browse › Discover. Titles you add show up here.")
        } actions: {
            if mode == .anime {
                Button("Browse sources") { MediaTabSwitch.request(.browse) }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
            }
        }
    }
}

/// Lets a page ask the shell for another tab (the empty library's "Browse sources").
@MainActor
@Observable
final class MediaTabSwitch {
    static let shared = MediaTabSwitch()
    var requested: RootView.Tab?
    /// A page to push on the current tab.
    var requestedRoute: Route?

    static func request(_ tab: RootView.Tab) {
        shared.requested = tab
    }
}
