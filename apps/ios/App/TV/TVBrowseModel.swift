import Foundation
import MangaData
import MediaCore
import Network
import Observation

/// Whether the TV has a network path; the pages show an offline banner when it is gone.
@MainActor
@Observable
final class TVReachability {
    private(set) var online = true
    @ObservationIgnored private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.online = online }
        }
        monitor.start(queue: DispatchQueue(label: "tv.reachability"))
    }

    deinit {
        monitor.cancel()
    }
}

/// One row of a browse page.
struct TVRowState: Identifiable {
    enum Kind: Hashable {
        case continueWatching
        case library
        case anime(TVAnimeRow)
        case catalog(String)
    }

    let key: String
    let title: String
    let kind: Kind
    var style = TVRowStyle.poster
    var load = TVLoad<[TVItem]>.loading

    var id: String {
        key
    }
}

/// Home, Anime and Movies & TV: a hero, then rows that load on their own. Library rows come from the local database,
/// the rest from AniList and the Stremio add-ons through the shared cached clients.
@MainActor
@Observable
final class TVBrowseModel {
    let mode: TVMode
    private(set) var rows: [TVRowState] = []
    private(set) var hero: [TVItem] = []
    private(set) var started = false

    @ObservationIgnored private var catalogRows: [String: TvCatalogRow] = [:]
    @ObservationIgnored private var loadTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var database: AppDatabase?
    @ObservationIgnored private let service: TVCatalogService

    init(mode: TVMode, service: TVCatalogService = .shared) {
        self.mode = mode
        self.service = service
    }

    // MARK: Loading

    func start(database: AppDatabase) async {
        self.database = database
        guard !started else {
            await refreshLibrary()
            return
        }
        started = true
        await reload()
    }

    func reload() async {
        guard let database else { return }
        loadTasks.values.forEach { $0.cancel() }
        loadTasks = [:]
        let addons = await TVCatalogService.addons(database)
        let catalog = TvDiscoverRows.catalogRows(addons, year: Calendar.current.component(.year, from: Date()))
        catalogRows = Dictionary(catalog.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        rows = specs(catalog)
        await refreshLibrary()
        for row in rows where !isLibrary(row.kind) {
            load(row.key)
        }
    }

    func retry(_ key: String) {
        guard let index = rows.firstIndex(where: { $0.key == key }) else { return }
        rows[index].load = .loading
        load(key)
    }

    func retryAll() {
        Task { await reload() }
    }

    /// Re-reads Continue watching and the library rows (after playback, after sync).
    func refreshLibrary() async {
        guard let database else { return }
        let hides = TVContinueHides.load()
        for index in rows.indices {
            switch rows[index].kind {
            case .continueWatching:
                let history = await (try? database.continueWatching(limit: 30, kinds: kinds)) ?? []
                let visible = hides.visible(
                    history,
                    mediaID: { $0.media.id ?? 0 },
                    lastWatched: { $0.history.lastSeen }
                )
                rows[index].load = .ready(visible.map { TVItem($0, eyebrow: "Continue watching") })
            case .library:
                let library = await (try? database.mediaLibrary(kinds: kinds)) ?? []
                let recent = library
                    .sorted { max($0.lastSeen, $0.media.dateAdded) > max($1.lastSeen, $1.media.dateAdded) }
                rows[index].load = .ready(recent.prefix(30).map { TVItem($0) })
            default:
                break
            }
        }
        rebuildHero()
    }

    private var kinds: Set<MediaKind>? {
        switch mode {
        case .home: nil
        case .anime: [.anime]
        case .movies: [.tv, .movie]
        }
    }

    private func isLibrary(_ kind: TVRowState.Kind) -> Bool {
        kind == .continueWatching || kind == .library
    }

    private func load(_ key: String) {
        guard let state = rows.first(where: { $0.key == key }) else { return }
        loadTasks[key]?.cancel()
        loadTasks[key] = Task { [service] in
            let result: TVLoad<[TVItem]>
            do {
                switch state.kind {
                case let .anime(row):
                    result = try await .ready(service.anime(row).map { TVItem($0) })
                case let .catalog(id):
                    guard let row = catalogRows[id] else { return }
                    result = try await .ready(service.catalog(row).map { TVItem($0) })
                default:
                    return
                }
            } catch is CancellationError {
                return
            } catch {
                result = .failed("Couldn't load \(state.title).")
            }
            guard !Task.isCancelled, let index = rows.firstIndex(where: { $0.key == key }) else { return }
            rows[index].load = result
            rebuildHero()
        }
    }

    // MARK: Layout

    private func specs(_ catalog: [TvCatalogRow]) -> [TVRowState] {
        func catalogRow(_ fixed: TvFixedRow) -> TVRowState? {
            catalog.first { $0.fixed == fixed }.map {
                TVRowState(key: $0.id, title: TVCatalogService.rowTitle($0), kind: .catalog($0.id))
            }
        }
        func anime(_ row: TVAnimeRow) -> TVRowState {
            TVRowState(key: "anime.\(row.rawValue)", title: row.title, kind: .anime(row))
        }
        let continueRow = TVRowState(
            key: "continue", title: "Continue watching", kind: .continueWatching, style: .still
        )
        switch mode {
        case .home:
            return [
                continueRow,
                TVRowState(key: "library.anime", title: "Your library", kind: .library),
                anime(.trending),
                catalogRow(.popularMovies),
                catalogRow(.popularSeries),
                anime(.season),
                catalogRow(.topMovies),
            ].compactMap(\.self)
        case .anime:
            return [
                continueRow,
                TVRowState(key: "library.anime", title: "Your anime", kind: .library),
                anime(.trending), anime(.season), anime(.popular), anime(.topRated),
            ]
        case .movies:
            let others = catalog.filter { $0.fixed == nil }.map {
                TVRowState(key: $0.id, title: TVCatalogService.rowTitle($0), kind: .catalog($0.id))
            }
            let fixed = TvFixedRow.allCases.compactMap(catalogRow)
            return [continueRow, TVRowState(key: "library.movies", title: "Your movies & shows", kind: .library)]
                + fixed + others
        }
    }

    /// Home: the two latest Continue watching titles with a backdrop, then trending titles from both catalogs
    /// interleaved. Anime: trending. Movies & TV: popular movies.
    private func rebuildHero() {
        func items(_ predicate: (TVRowState) -> Bool) -> [TVItem] {
            rows.first(where: predicate)?.load.value ?? []
        }
        let backdrops: ([TVItem]) -> [TVItem] = { $0.filter { $0.backdrop != nil } }
        switch mode {
        case .home:
            let continuing = backdrops(items { $0.kind == .continueWatching }).prefix(2)
            let anime = backdrops(items { $0.kind == .anime(.trending) }).prefix(3)
            let movies = backdrops(items { $0.key == TvFixedRow.popularMovies.id }).prefix(3)
            var mixed: [TVItem] = []
            for index in 0 ..< max(anime.count, movies.count) {
                if index < movies.count {
                    mixed.append(movies[movies.startIndex + index])
                }
                if index < anime.count {
                    mixed.append(anime[anime.startIndex + index])
                }
            }
            hero = (Array(continuing) + mixed).map { var item = $0; item.eyebrow = "Featured"; return item }
        case .anime:
            hero = backdrops(items { $0.kind == .anime(.trending) }).prefix(6).map {
                var item = $0
                item.eyebrow = "Trending in Anime"
                return item
            }
        case .movies:
            hero = backdrops(items { $0.key == TvFixedRow.popularMovies.id }).prefix(6).map {
                var item = $0
                item.eyebrow = "Featured"
                return item
            }
        }
    }

    // MARK: State for the page

    var isLoadingHero: Bool {
        hero.isEmpty && rows.contains { !isLibrary($0.kind) && $0.load.isLoading }
    }

    /// Every network row failed and the library has nothing: the page itself is an error.
    var failedEntirely: Bool {
        let network = rows.filter { !isLibrary($0.kind) }
        let library = rows.filter { isLibrary($0.kind) }
        guard !network.isEmpty else { return false }
        let allFailed = network.allSatisfy {
            if case .failed = $0.load {
                true
            } else {
                false
            }
        }
        let libraryEmpty = library.allSatisfy { ($0.load.value ?? []).isEmpty }
        return started && allFailed && libraryEmpty
    }

    var hasAnyContent: Bool {
        rows.contains { !($0.load.value ?? []).isEmpty }
    }
}

/// Continue watching hides, the same store and key as iOS (`ContinueWatchingStore`).
enum TVContinueHides {
    static let key = "media_continue_hidden"

    static func load() -> ContinueWatchingHides {
        UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(ContinueWatchingHides.self, from: $0) } ?? ContinueWatchingHides()
    }

    static func hide(_ item: TVItem, lastSeen: Int64) {
        guard case let .library(id) = item.origin else { return }
        var hides = load()
        hides.hide(id, at: max(lastSeen, Int64(Date().timeIntervalSince1970 * 1000)))
        if let data = try? JSONEncoder().encode(hides) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
