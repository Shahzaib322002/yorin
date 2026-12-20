import SwiftUI

/// Pages any tab can push. Each tab's NavigationStack resolves them with `.appRoutes()`.
enum Route: Hashable {
    /// A source's listing.
    case source(id: Int64, listing: BrowseSourceModel.Listing)
    case sourceSettings(id: Int64)
    case globalSearch(query: String)
    case manga(id: Int64)
    case reader(mangaID: Int64, chapterID: Int64)
    case webView(URL)
    #if SHIORI_SOCIAL
        /// The Reading Arena.
        case arena
        /// The Arena's weekly recaps, and one week's (by challenge ID).
        case arenaRecaps
        case arenaRecap(Int)
        /// Shiori Cards: the album and one card.
        case cardAlbum
        /// The Shiori Cards hub (the Library's 🃏 button).
        case cardsHub
        case card(id: String)
        /// The detail pager over a list of cards (the album's order), opened at `start`.
        case cards(ids: [String], start: String)
        /// Manga suggested to and by the player.
        case suggestions
    #endif
    /// The reading stats page.
    case stats
    /// Weekly and monthly reading recaps, and one period's recap.
    case recaps
    case recap(RecapPeriod)
    /// Library update: which series it checks and why the others are skipped, and its settings.
    case libraryUpdatePreview
    case libraryUpdateCategories
    case librarySettings
    /// Each library source's recent request outcomes; a source's library series to migrate.
    case sourceHealth
    case sourceMigration(id: Int64)
    /// "Find on another source": one library series searched across the migration sources.
    case migrateManga(id: Int64)
    /// Library extras: smart categories (Settings → Library), the week's likely releases, and a
    /// random series to start.
    case smartCategories
    case upcoming
    case surpriseMe
    /// "Track your library": match library series to a tracker's entries, opened on a tracker or
    /// the first logged-in one.
    case trackLibrary(TrackerID?)
    /// Reading habits: one day's finished chapters (the heatmap, Siri), and a year in review.
    case readingDay(Date)
    case yearInReview(Int)
    /// Personal: the binge queue, top lists and one top list.
    case bingeQueue
    case topLists
    case topList(UUID)
    /// Media (anime, movies & TV): a title, a source's home, one of its rows, and its settings.
    case mediaDetail(MediaTarget)
    case mediaSource(id: Int64)
    case mediaSourceRow(sourceID: Int64, rowID: String, title: String)
    case mediaSourceSettings(id: Int64)
    /// AniList's page for a related title none of the sources has.
    case mediaAniList(id: Int64, title: String, cover: String?)
    /// Discover (Anime): an AniList title's info page, a See-all grid with its filters, and the airing schedule.
    case catalogInfo(CatalogMedia)
    case discoverGrid(title: String, query: CatalogQuery)
    case schedule
    /// Movies & TV: an add-on catalog's See-all grid, and one installed Stremio add-on's page.
    case tvCatalog(TVCatalogQuery)
    case stremioAddon(key: String)
    case stremioAddonBrowse(key: String)
    /// A personal media server (Jellyfin, Emby): its Home, libraries and search.
    case mediaServer(sourceID: Int64)
    /// A shared folder (WebDAV, SMB): one folder of it.
    case mediaShare(sourceID: Int64, path: String)
    /// Settings → Watching.
    case watchingSettings
    /// Nuvio and SkyStream plugin repositories: their providers, Update, Remove.
    case mediaPlugins
    /// A CloudStream repository's extensions (install, update, remove) on the Yorin server that hosts it.
    case cloudStreamRepo(serverID: Int64, url: String)
    /// Video downloads (`-uitest-video-downloads`).
    case videoDownloads
    /// Settings → Yorin account (What's new's Set up), and its Friends page (the library's From friends row).
    case accountSettings
    case accountFriends
    /// Settings → About (screenshots: `-uitest-about`).
    case about
    /// Settings → Discord (screenshots: `-uitest-discord`).
    case discordSettings
    /// Sources (manga: repositories and installed sources, Suwayomi servers; media: the Sources hub and one of its
    /// sections), pushed on the tab like any page so what they open stacks in front of them.
    case mangaSources
    /// The manga sources page with its search filled in (Continue on: "Install <Source>").
    case mangaSourcesSearch(String)
    case mediaSourcesHub
    case mediaSourcesSection(MediaSourcesSectionPage.Segment)
    /// A Suwayomi server's page (its sources and extensions); a Yorin server's own Suwayomi opens that server's page.
    case suwayomiServer(id: Int64)
    /// Sources › Connect a Yorin server, and a connected server's page.
    case yorinServerConnect
    case yorinServer(id: Int64)
    /// Every repository, source, add-on and server of a mode, to remove or switch off.
    case manageSources(MediaMode)
    /// The one Extensions page, on a tab: All, Manga, Anime, Movies & TV or Novels.
    case extensions(ExtensionsTab)
    /// Novels: a novel's page, a plugin's listing, the reader, and the plugin repositories and installs.
    case novel(id: Int64)
    case novelSource(id: Int64)
    case novelReader(novelID: Int64, chapterID: Int64)
    case novelSources
    /// Novels: a book server's catalog (OPDS), and Project Gutenberg.
    case bookServer(sourceID: Int64)
    case gutenberg
}

private struct RouteDestination: View {
    let route: Route

    var body: some View {
        switch route {
        case let .source(id, listing): BrowseSourceView(sourceID: id, listing: listing)
        case let .sourceSettings(id): SourceSettingsView(sourceID: id)
        case let .globalSearch(query): GlobalSearchView(initialQuery: query)
        case let .manga(id): MangaDetailsView(mangaID: id)
        case let .reader(mangaID, chapterID): ReaderView(mangaID: mangaID, chapterID: chapterID)
        case let .webView(url): WebViewScreen(url: url)
        #if SHIORI_SOCIAL
            case .arena: ArenaView()
            case .arenaRecaps: ArenaRecapsView()
            case let .arenaRecap(id): ArenaRecapDetailView(id: id)
            case .cardAlbum: CardAlbumView()
            case .cardsHub: CardAlbumView(hub: true)
            case let .card(id): CardDetailView(id: id)
            case let .cards(ids, start): CardDetailView(ids: ids, start: start)
            case .suggestions: SuggestionsView()
        #endif
        case .stats: StatsView()
        case .recaps: RecapsView()
        case let .recap(period): RecapDetailView(period: period)
        case .libraryUpdatePreview: LibraryUpdatePreviewView()
        case .libraryUpdateCategories: UpdateCategoriesView()
        case .librarySettings: LibrarySettingsView()
        case .sourceHealth: SourceHealthView()
        case let .sourceMigration(id): SourceMigrationView(sourceID: id)
        case let .migrateManga(id): MangaMigrationView(mangaID: id)
        case .smartCategories: SmartCategoriesView()
        case .upcoming: UpcomingView()
        case .surpriseMe: SurpriseMeView()
        case let .trackLibrary(tracker): LibraryTrackingView(initialTracker: tracker)
        case let .readingDay(day): DayChaptersView(day: day)
        case let .yearInReview(year): YearInReviewView(year: year)
        case .bingeQueue: BingeQueueView()
        case .topLists: TopListsView()
        case let .topList(id): TopListView(listID: id)
        case .mediaDetail, .mediaSource, .mediaSourceRow, .mediaSourceSettings, .mediaAniList, .catalogInfo,
             .discoverGrid, .schedule, .tvCatalog, .stremioAddon, .stremioAddonBrowse, .mediaServer, .mediaShare:
            MediaRouteDestination(route: route)
        case .watchingSettings: WatchingSettingsView()
        case .discordSettings: DiscordSettingsView()
        case .mediaPlugins: NuvioPluginsView()
        case let .cloudStreamRepo(serverID, url): CloudStreamRepoPage(serverID: serverID, url: url)
        case .videoDownloads: MediaDownloadsView()
        case .accountSettings: AccountSettingsView()
        case .accountFriends: AccountFriendsView()
        case .about: AboutView()
        // Managing sources is Settings › Sources; the old entry points open it on their kind. Browsing a mode's
        // sources is Browse itself.
        case .mangaSources: SettingsSourcesPage(jump: .manga)
        case let .mangaSourcesSearch(query): SettingsSourcesPage(jump: .manga, query: query)
        case .mediaSourcesHub: SettingsSourcesPage(jump: MediaModeStore.shared.mode == .anime ? .anime : .moviesTV)
        case let .mediaSourcesSection(segment): SettingsSourcesPage(jump: segment == .sources ? .anime : .moviesTV)
        case let .suwayomiServer(id): SuwayomiOrYorinServerView(serverID: id)
        case .yorinServerConnect: YorinServerConnectView()
        case let .yorinServer(id): YorinServerPage(serverID: id)
        case let .manageSources(mode): SettingsSourcesPage(jump: ExtensionsTab(mode: mode))
        case let .novel(id): NovelDetailView(novelID: id)
        case let .novelSource(id): NovelSourceBrowseView(sourceID: id)
        case let .novelReader(novelID, chapterID): NovelReaderView(novelID: novelID, chapterID: chapterID)
        case .novelSources: SettingsSourcesPage(jump: .novels)
        case let .extensions(tab): SettingsSourcesPage(jump: tab)
        case let .bookServer(sourceID): BookServerPage(sourceID: sourceID)
        case .gutenberg: BookCatalogView(context: .gutenberg, title: "Project Gutenberg", isRoot: true)
        }
    }
}

extension View {
    func appRoutes() -> some View {
        navigationDestination(for: Route.self) { RouteDestination(route: $0) }
    }
}

/// A sheet's own navigation stack: the app's routes, and `navigate` pushing inside the sheet. Without it a page in a
/// sheet that calls `navigate` (a source opening a title) pushes onto the tab's stack behind the sheet.
struct RoutedStack<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var path = NavigationPath()

    var body: some View {
        let path = $path
        NavigationStack(path: path) {
            content().appRoutes()
        }
        .environment(\.navigate, NavigateAction { path.wrappedValue.append($0) })
    }
}

/// Opens a Sources page by pushing it on the tab (`showing` is the old sheet flag the page's buttons set).
struct PushesSources: ViewModifier {
    @Binding var showing: Bool
    let route: Route

    @Environment(\.navigate) private var navigate

    func body(content: Content) -> some View {
        content.onChange(of: showing) { _, show in
            guard show else { return }
            showing = false
            navigate(route)
        }
    }
}

extension View {
    func pushesSources(_ showing: Binding<Bool>, route: Route) -> some View {
        modifier(PushesSources(showing: showing, route: route))
    }
}

/// Pushes a route onto the current tab's stack, for code that cannot use a NavigationLink.
struct NavigateAction: Sendable {
    let push: @MainActor @Sendable (Route) -> Void

    init(_ push: @escaping @MainActor @Sendable (Route) -> Void) {
        self.push = push
    }

    @MainActor
    func callAsFunction(_ route: Route) {
        push(route)
    }
}

extension EnvironmentValues {
    @Entry var navigate: NavigateAction = NavigateAction { _ in }
}
