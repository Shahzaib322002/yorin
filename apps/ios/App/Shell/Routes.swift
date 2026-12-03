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
    /// Settings → Watching.
    case watchingSettings
    /// Video downloads (`-uitest-video-downloads`).
    case videoDownloads
    /// Settings → Yorin account (What's new's Set up), and its Friends page (the library's From friends row).
    case accountSettings
    case accountFriends
    /// Settings → About (screenshots: `-uitest-about`).
    case about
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
             .discoverGrid, .schedule, .tvCatalog, .stremioAddon:
            MediaRouteDestination(route: route)
        case .watchingSettings: WatchingSettingsView()
        case .videoDownloads: MediaDownloadsView()
        case .accountSettings: AccountSettingsView()
        case .accountFriends: AccountFriendsView()
        case .about: AboutView()
        }
    }
}

extension View {
    func appRoutes() -> some View {
        navigationDestination(for: Route.self) { RouteDestination(route: $0) }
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
