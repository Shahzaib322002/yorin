import MangaData
import SwiftUI

/// Lets at most `limit` shelves load at once, so opening Browse doesn't fire every source together; each source's
/// own rate limits still apply underneath.
actor ShelfLoadLimiter {
    private let limit: Int
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) {
        self.limit = limit
    }

    func run<T: Sendable>(_ work: @Sendable () async -> T) async -> T {
        await acquire()
        let result = await work()
        release()
        return result
    }

    private func acquire() async {
        if running < limit {
            running += 1
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func release() {
        if waiting.isEmpty {
            running -= 1
        } else {
            waiting.removeFirst().resume()
        }
    }
}

/// Manga shelves for Modern Browse: a source's first page of Popular or Latest, loaded through the source listing's
/// own model (so health, the library link and rate limits are the same as opening the source), three at a time,
/// and kept for 20 minutes across mode switches and tab changes.
@MainActor
@Observable
final class MangaShelfStore {
    static let shared = MangaShelfStore()
    static let freshFor: TimeInterval = 20 * 60

    private(set) var shelves: [String: Loadable<[ShelfItem]>] = [:]
    private(set) var continueReading: [ShelfItem] = []
    /// The chapter each Continue reading title was last read in, by item id.
    private(set) var continueChapters: [String: Int64] = [:]
    @ObservationIgnored private var loadedAt: [String: Date] = [:]
    @ObservationIgnored private var running: Set<String> = []
    @ObservationIgnored private let limiter = ShelfLoadLimiter(limit: 3)

    static func key(_ sourceID: Int64, latest: Bool) -> String {
        "\(sourceID):\(latest ? "latest" : "popular")"
    }

    func state(_ sourceID: Int64, latest: Bool) -> Loadable<[ShelfItem]> {
        shelves[Self.key(sourceID, latest: latest)] ?? .loading
    }

    /// Loads a shelf unless a fresh copy is here or it's already loading. A refresh keeps the old items on screen.
    func load(_ sourceID: Int64, latest: Bool, app: AppModel, force: Bool = false) async {
        let key = Self.key(sourceID, latest: latest)
        if running.contains(key) {
            return
        }
        if !force, shelves[key]?.value != nil, let date = loadedAt[key],
           Date().timeIntervalSince(date) < Self.freshFor {
            return
        }
        running.insert(key)
        defer { running.remove(key) }
        if shelves[key]?.value == nil {
            shelves[key] = .loading
        }
        let referer = app.referer(sourceID: sourceID)
        let result: Loadable<[ShelfItem]> = await limiter.run { @MainActor in
            let model = BrowseSourceModel(sourceID: sourceID, listing: latest ? .latest : .popular)
            await model.loadNextPage(app: app)
            if model.items.isEmpty, let error = model.error {
                return .failed(error)
            }
            return .ready(model.items.prefix(20).map { Self.item($0.manga, referer: referer) })
        }
        shelves[key] = result
        loadedAt[key] = Date()
    }

    /// The most recently read series, newest first.
    func loadContinue(app: AppModel) async {
        let entries = await (try? app.database.recentHistory(limit: 15)) ?? []
        continueChapters = Dictionary(
            entries.compactMap { entry in
                guard let mangaID = entry.manga.id, let chapterID = entry.chapter.id else { return nil }
                return (String(mangaID), chapterID)
            },
            uniquingKeysWith: { first, _ in first }
        )
        continueReading = entries.compactMap { entry in
            guard let id = entry.manga.id else { return nil }
            var item = Self.item(entry.manga, referer: app.referer(sourceID: entry.manga.source))
            item.subtitle = entry.chapter.name
            let pages = entry.chapter.lastPageRead + entry.chapter.pagesLeft
            if !entry.chapter.read, pages > 0 {
                item.progress = Double(entry.chapter.lastPageRead) / Double(pages)
            }
            return ShelfItem(
                id: String(id),
                title: item.title,
                subtitle: item.subtitle,
                cover: item.cover,
                referer: item.referer,
                inLibrary: false,
                progress: item.progress
            )
        }
    }

    /// Marks a title in or out of the library on every shelf showing it.
    func setInLibrary(_ itemID: String, _ inLibrary: Bool) {
        for (key, state) in shelves {
            guard var items = state.value, let index = items.firstIndex(where: { $0.id == itemID }) else { continue }
            items[index].inLibrary = inLibrary
            shelves[key] = .ready(items)
        }
    }

    static func item(_ manga: MangaRecord, referer: String?) -> ShelfItem {
        ShelfItem(
            id: String(manga.id ?? 0),
            title: manga.title,
            subtitle: manga.author,
            cover: manga.thumbnailURL,
            referer: referer,
            inLibrary: manga.favorite
        )
    }
}

/// Modern Browse for manga: search, the featured carousel from the first shelf, Continue reading, the pinned sources
/// strip, a shelf per chosen source, then every source in a grid.
struct ModernMangaBrowseView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.navigate) private var navigate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingExtensions = false
    @State private var customizing = false
    @State private var heroCurrent: String?
    private var store = BrowseStyleStore.shared
    private var shelves = MangaShelfStore.shared

    private var layout: BrowseLayout {
        store.layout(for: .manga)
    }

    /// Installed sources the user hasn't hidden, in a language they read, by name.
    private var sources: [SourceItem] {
        app.sources.map(SourceItem.init)
            .filter {
                !preferences.hiddenSources.contains(String($0.id))
                    && $0.isVisible(languages: preferences.enabledLanguages)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var defaultShelves: Set<String> {
        Set(BrowseLayoutLogic.defaultMangaShelves(
            sources: sources.map(\.id),
            pinned: preferences.pinnedSources,
            lastUsed: preferences.lastUsedSource
        ).map(BrowseSection.sourceShelf))
    }

    private var sectionIDs: [String] {
        let defaults = defaultShelves
        return BrowseLayoutLogic.visible(
            layout: layout,
            available: BrowseSection.fixed(for: .manga) + sources.map { BrowseSection.sourceShelf($0.id) },
            defaults: BrowseSection.defaultOrder(for: .manga)
        ) { id in
            BrowseSection.sourceID(of: id) == nil || defaults.contains(id)
        }
    }

    private var shelfSources: [Int64] {
        sectionIDs.compactMap(BrowseSection.sourceID(of:))
    }

    var body: some View {
        let ids = sectionIDs
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: ModernMetrics.sectionSpacing) {
                    // The search field is always first.
                    section(BrowseSection.search).id(BrowseSection.search)
                    if layout.showsHero {
                        hero
                    }
                    ForEach(ids, id: \.self) { id in
                        section(id).id(id)
                    }
                    CustomizeBrowseFooter { customizing = true }
                }
                .padding(.top, 8)
                .padding(.bottom, 32)
                .background(alignment: .top) {
                    if layout.showsHero, heroItem != nil {
                        ModernBackdrop(url: heroItem?.cover, referer: heroItem?.referer)
                            .frame(height: 640)
                            .offset(y: -220)
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: heroItem?.id)
                    }
                }
            }
            .task { await BrowseDebugScroll.run(proxy) }
        }
        .themedBackground()
        .refreshable { await reload(force: true) }
        .task(id: shelfSources.map { MangaShelfStore.key(
            $0,
            latest: layout.latestShelves.contains(BrowseSection.sourceShelf($0))
        ) }) {
            // Shelves load as they scroll in (each shelf's task); the hero needs the first one now.
            await shelves.loadContinue(app: app)
            if let first = shelfSources.first {
                await shelves.load(
                    first,
                    latest: layout.latestShelves.contains(BrowseSection.sourceShelf(first)),
                    app: app
                )
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingExtensions = true } label: { Label("Extensions", systemImage: "puzzlepiece.extension") }
                    .accessibilityIdentifier("browse-extensions")
            }
            ToolbarItem(placement: .topBarTrailing) {
                BrowseOptionsMenu(mode: .manga, customize: { customizing = true }, extra: {
                    NavigationLink(value: Route.manageSources(.manga)) {
                        Label("Manage sources", systemImage: "slider.horizontal.3")
                    }
                    NavigationLink {
                        MigrationSourcesView()
                    } label: {
                        Label("Migration", systemImage: "arrow.left.arrow.right")
                    }
                    NavigationLink(value: Route.sourceHealth) {
                        Label(
                            app.health
                                .problemCount > 0 ? "Source health (\(app.health.problemCount))" : "Source health",
                            systemImage: "stethoscope"
                        )
                    }
                })
            }
        }
        .pushesSources($showingExtensions, route: .extensions(.manga))
        .sheet(isPresented: $customizing) {
            CustomizeBrowseSheet(mode: .manga)
        }
        .task { await ExtensionIcons.refreshOnce(app: app, repositories: preferences.extensionRepositories) }
        .accessibilityIdentifier("browse.modern")
    }

    /// Pull to refresh: every shown shelf again, three at a time.
    private func reload(force: Bool) async {
        let store = shelves
        let app = app
        await store.loadContinue(app: app)
        let requests = shelfSources.map { ($0, layout.latestShelves.contains(BrowseSection.sourceShelf($0))) }
        await withTaskGroup(of: Void.self) { group in
            for (sourceID, latest) in requests {
                group.addTask { await store.load(sourceID, latest: latest, app: app, force: force) }
            }
        }
    }

    // MARK: Hero

    /// The first shelf's titles.
    private var heroSource: SourceItem? {
        shelfSources.first.flatMap { id in sources.first { $0.id == id } }
    }

    private var heroState: Loadable<[ShelfItem]> {
        guard let heroSource else { return .ready([]) }
        let latest = layout.latestShelves.contains(BrowseSection.sourceShelf(heroSource.id))
        return shelves.state(heroSource.id, latest: latest)
    }

    private var heroItems: [ShelfItem] {
        Array((heroState.value ?? []).filter { $0.cover != nil }.prefix(6))
    }

    /// "Jump back in" first when there's reading history, then the popular picks.
    private var heroEntries: [HeroEntry] {
        var entries: [HeroEntry] = []
        if let last = shelves.continueReading.first {
            entries.append(jumpBackEntry(last))
        }
        return entries + heroItems.map(heroEntry)
    }

    private var heroItem: ShelfItem? {
        let entries = heroEntries
        return (entries.first { $0.id == heroCurrent } ?? entries.first)?.item
    }

    @ViewBuilder
    private var hero: some View {
        let entries = heroEntries
        if !entries.isEmpty {
            ModernHero(entries: entries, current: $heroCurrent)
        } else if heroState.isLoading {
            ModernHeroSkeleton()
        }
    }

    /// The title read last: its chapter and progress, and Continue, which opens the reader there.
    private func jumpBackEntry(_ last: ShelfItem) -> HeroEntry {
        let item = ShelfItem(
            id: "jump:\(last.id)",
            title: last.title,
            subtitle: last.subtitle,
            cover: last.cover,
            referer: last.referer,
            progress: last.progress
        )
        return HeroEntry(
            item: item,
            eyebrow: "Jump back in",
            primaryTitle: "Continue",
            primaryImage: "book.fill",
            primary: {
                if let mangaID = Int64(last.id), let chapterID = shelves.continueChapters[last.id] {
                    navigate(.reader(mangaID: mangaID, chapterID: chapterID))
                } else {
                    open(last)
                }
            },
            secondaryImage: "info",
            secondaryLabel: "Details",
            secondary: { open(last) }
        )
    }

    private func heroEntry(_ item: ShelfItem) -> HeroEntry {
        HeroEntry(
            item: item,
            eyebrow: heroSource.map { "Popular on \($0.name)" },
            primaryTitle: "Read",
            primaryImage: "book.fill",
            primary: { open(item) },
            secondaryImage: item.inLibrary ? "checkmark" : "plus",
            secondaryLabel: item.inLibrary ? "Remove from library" : "Add to library",
            secondary: { toggleLibrary(item) }
        )
    }

    // MARK: Sections

    @ViewBuilder
    private func section(_ id: String) -> some View {
        switch id {
        case BrowseSection.search:
            ModernSearchField(prompt: "Search all sources", history: preferences.searchHistory) { query in
                preferences.recordSearch(query)
                navigate(.globalSearch(query: query))
            }
        case BrowseSection.continueReading:
            if !shelves.continueReading.isEmpty {
                ModernShelf(
                    title: "Continue reading",
                    state: .ready(shelves.continueReading),
                    style: layout.cardStyle == .wide ? .wide : .coverTitle,
                    size: layout.coverSize == .large ? .regular : .compact,
                    retry: {},
                    open: open,
                    header: { ModernSectionHeader(title: "Continue reading") },
                    itemMenu: { item in Button("Details", systemImage: "info.circle") { open(item) } }
                )
            }
        case BrowseSection.pinnedSources:
            if !quickSources.isEmpty {
                SourceQuickStrip(
                    title: preferences.pinnedSources.isEmpty ? "Your sources" : "Pinned sources",
                    sources: quickSources,
                    open: { navigate(.source(id: Int64($0.id) ?? 0, listing: .popular)) },
                    manage: { showingExtensions = true },
                    itemMenu: sourceMenu
                )
            }
        case BrowseSection.allSources:
            // Each Suwayomi server's sources under the server's name, then the installed ones.
            ForEach(SourceSections.servers(sources), id: \.server) { group in
                SourcesGridSection(
                    title: SourceSections.title(server: group.server),
                    sources: group.sources.map(tile),
                    open: { navigate(.source(id: Int64($0.id) ?? 0, listing: .popular)) },
                    itemMenu: sourceMenu
                )
            }
            SourcesGridSection(
                title: "All sources",
                sources: [tile(SourceItem(app.localSource))] + sources.filter { $0.server == nil }.map(tile),
                open: { navigate(.source(id: Int64($0.id) ?? 0, listing: .popular)) },
                itemMenu: sourceMenu
            )
        default:
            if let sourceID = BrowseSection.sourceID(of: id), let source = sources.first(where: { $0.id == sourceID }) {
                sourceShelf(source)
            }
        }
    }

    private func sourceShelf(_ source: SourceItem) -> some View {
        let id = BrowseSection.sourceShelf(source.id)
        let latest = layout.latestShelves.contains(id)
        let title = latest ? "Latest on \(source.name)" : "Popular on \(source.name)"
        return ModernShelf(
            title: title,
            state: shelves.state(source.id, latest: latest),
            style: layout.cardStyle,
            size: layout.coverSize,
            retry: { Task { await shelves.load(source.id, latest: latest, app: app, force: true) } },
            open: open,
            header: {
                ModernSectionHeader(
                    title: source.name,
                    caption: [latest ? "Latest updates" : "Popular", SourceSections.languageName(source.lang)]
                        .joined(separator: " · "),
                    seeAll: { navigate(.source(id: source.id, listing: latest ? .latest : .popular)) },
                    icon: { SourceIcon(name: source.name, url: source.iconURL, size: 30) },
                    menu: {
                        if source.supportsLatest {
                            Button(latest ? "Show popular" : "Show latest", systemImage: latest ? "flame" : "clock") {
                                store.update(.manga) { layout in
                                    if latest {
                                        layout.latestShelves.remove(id)
                                    } else {
                                        layout.latestShelves.insert(id)
                                    }
                                }
                            }
                        }
                        Button("Hide shelf", systemImage: "eye.slash") {
                            store.update(.manga) { $0.visibility[id] = false }
                        }
                        Button("Customize Browse", systemImage: "slider.horizontal.3") { customizing = true }
                    }
                )
            },
            itemMenu: { item in
                Button("Details", systemImage: "info.circle") { open(item) }
                Button(
                    item.inLibrary ? "Remove from library" : "Add to library",
                    systemImage: item.inLibrary ? "heart.slash" : "heart"
                ) { toggleLibrary(item) }
            }
        )
        .task(id: MangaShelfStore.key(source.id, latest: latest)) {
            await shelves.load(source.id, latest: latest, app: app)
        }
        .accessibilityIdentifier("browse.modern.shelf.\(source.id)")
    }

    // MARK: Sources

    /// Last used, then pinned sources; the first few when there are neither.
    private var quickSources: [SourceTileItem] {
        let pinned = sources.filter { preferences.pinnedSources.contains(String($0.id)) }
        var list: [SourceItem] = []
        if let last = sources.first(where: { $0.id == preferences.lastUsedSource }), !pinned.contains(last) {
            list.append(last)
        }
        list += pinned
        if list.isEmpty {
            list = Array(sources.prefix(6))
        }
        return list.map { source in
            var tile = tile(source)
            if source.id == preferences.lastUsedSource {
                tile.badge = "Last used"
            }
            return tile
        }
    }

    private func tile(_ source: SourceItem) -> SourceTileItem {
        SourceTileItem(
            id: String(source.id),
            name: source.name,
            iconURL: source.iconURL,
            subtitle: [SourceSections.languageName(source.lang), source.runtime].compactMap(\.self)
                .joined(separator: " · "),
            lang: source.lang,
            pinned: preferences.pinnedSources.contains(String(source.id)),
            isNSFW: source.isNSFW
        )
    }

    @ViewBuilder
    private func sourceMenu(_ tile: SourceTileItem) -> some View {
        if let id = Int64(tile.id) {
            let source = sources.first { $0.id == id }
            if source?.supportsLatest == true {
                Button("Latest", systemImage: "clock") { navigate(.source(id: id, listing: .latest)) }
            }
            if id != app.localSource.id {
                Button(tile.pinned ? "Unpin" : "Pin", systemImage: tile.pinned ? "pin.slash" : "pin") {
                    preferences.togglePinned(id)
                }
                let shelf = BrowseSection.sourceShelf(id)
                let shown = sectionIDs.contains(shelf)
                Button(
                    shown ? "Remove shelf" : "Add shelf",
                    systemImage: shown ? "rectangle.stack.badge.minus" : "rectangle.stack.badge.plus"
                ) {
                    store.update(.manga) { $0.visibility[shelf] = !shown }
                }
                NavigationLink(value: Route.sourceSettings(id: id)) {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
    }

    // MARK: Actions

    private func open(_ item: ShelfItem) {
        guard let id = Int64(item.id) else { return }
        navigate(.manga(id: id))
    }

    private func toggleLibrary(_ item: ShelfItem) {
        guard let id = Int64(item.id) else { return }
        let favorite = !item.inLibrary
        Task {
            try? await app.database.setFavorite(mangaID: id, favorite)
            Haptics.play(.success)
            shelves.setInLibrary(item.id, favorite)
        }
    }
}
