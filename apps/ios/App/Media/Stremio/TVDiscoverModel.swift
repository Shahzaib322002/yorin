import Foundation
import MangaData
import MediaCore
import Observation

/// A See-all grid for one add-on catalog, with its type, genre, sort and per-catalog search text.
struct TVCatalogQuery: Hashable {
    var title: String
    var addonKey: String
    var type: String
    var catalogID: String
    var genre: String?
    /// Sort picked in the grid, one of the catalog's `sort` options. Nil means the catalog's default (its first
    /// option, e.g. Latest); the server's plain listing is used until the user picks one.
    var sort: String?
    /// Text submitted in the grid's search field. Nil means the plain catalog; when present, sort is still sent
    /// alongside search so add-ons with native search sorting can use both extras.
    var search: String?
}

/// Movies & TV Discover's row order and hidden rows (`pref_tv_discover_order`, `pref_tv_discover_hidden`), as the
/// Android app keeps them.
@MainActor
@Observable
final class TVDiscoverPreferences {
    static let shared = TVDiscoverPreferences()

    enum Keys {
        static let order = "pref_tv_discover_order"
        static let hidden = "pref_tv_discover_hidden"
    }

    var order: [String] {
        didSet { defaults.set(order, forKey: Keys.order) }
    }

    var hidden: Set<String> {
        didSet { defaults.set(Array(hidden).sorted(), forKey: Keys.hidden) }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        order = defaults.stringArray(forKey: Keys.order) ?? []
        hidden = Set(defaults.stringArray(forKey: Keys.hidden) ?? [])
    }

    func toggle(_ id: String) {
        if hidden.contains(id) {
            hidden.remove(id)
        } else {
            hidden.insert(id)
        }
    }

    func resetLayout() {
        order = []
        hidden = []
    }
}

/// Browse › Discover in Movies & TV: the hero from Cinemeta's top rated movies, Continue watching, Trakt's
/// recommendations, Cinemeta's popular / top rated / new rows, genres, then a row per other add-on catalog.
@MainActor
@Observable
final class TVDiscoverModel {
    private(set) var catalogRows: [TvCatalogRow] = []
    private(set) var rows: [String: Loadable<[StremioMetaPreview]>] = [:]
    private(set) var featured: Loadable<[StremioMetaPreview]> = .loading
    private(set) var recommended: [StremioMetaPreview] = []
    private(set) var continueWatching: [MediaHistoryItem] = []
    private(set) var started = false
    let preferences = TVDiscoverPreferences.shared
    @ObservationIgnored private weak var hub: StremioHub?

    var genres: [String] {
        TvDiscoverRows.genreOptions(catalogRows)
    }

    /// Every row id, in the user's order.
    var available: [String] {
        TvDiscoverRows.ordered(
            stored: preferences.order,
            available: TvDiscoverRows.available(catalogRows, hasGenres: !genres.isEmpty)
        )
    }

    var order: [String] {
        available.filter { !preferences.hidden.contains($0) }
    }

    func row(_ id: String) -> TvCatalogRow? {
        catalogRows.first { $0.id == id }
    }

    /// The row's title: ours for the fixed rows, else the catalog's name.
    func title(_ id: String) -> String {
        if let fixed = Self.fixedTitles[id] {
            return fixed
        }
        return row(id)?.catalog.name ?? id
    }

    static let fixedTitles: [String: String] = [
        TvDiscoverRows.featured: "Featured",
        TvDiscoverRows.continueWatching: "Continue watching",
        TvDiscoverRows.recommended: "Recommended for you",
        TvDiscoverRows.genres: "Genres",
        TvFixedRow.popularMovies.id: "Popular movies",
        TvFixedRow.popularSeries.id: "Popular shows",
        TvFixedRow.topMovies.id: "Top rated movies",
        TvFixedRow.topSeries.id: "Top rated shows",
        TvFixedRow.newMovies.id: "New movies",
        TvFixedRow.newSeries.id: "New shows",
    ]

    /// `Movies · Cinemeta` for an add-on's own catalog; the year for the new rows.
    func caption(_ id: String) -> String? {
        guard let row = row(id) else { return nil }
        if row.fixed?.thisYear == true {
            return row.extras["genre"]
        }
        guard row.fixed == nil else { return nil }
        return "\(Self.typeName(row.catalog.type)) · \(row.addon.name)"
    }

    /// Edit Discover's label: "<name> · Movies · <add-on>" for catalog rows.
    func editTitle(_ id: String) -> String {
        guard let row = row(id), row.fixed == nil else { return title(id) }
        return "\(row.catalog.name) · \(Self.typeName(row.catalog.type)) · \(row.addon.name)"
    }

    static func typeName(_ type: String) -> String {
        switch type {
        case "movie": "Movies"
        case "series": "Shows"
        case "anime": "Anime"
        case "tv", "channel": "TV"
        default: type.capitalized
        }
    }

    // MARK: Loading

    func start(app: AppModel) async {
        let hub = app.media.stremio
        self.hub = hub
        await hub.start()
        let year = Calendar.current.component(.year, from: Date())
        catalogRows = TvDiscoverRows.catalogRows(hub.refs, year: year)
        continueWatching = await (try? app.database.continueWatching(limit: 20, kinds: [.tv, .movie])) ?? []
        guard !started else { return }
        started = true
        await reload(app: app)
    }

    func reload(app: AppModel) async {
        let hub = app.media.stremio
        catalogRows = TvDiscoverRows.catalogRows(hub.refs, year: Calendar.current.component(.year, from: Date()))
        rows = [:]
        for row in catalogRows {
            rows[row.id] = .loading
        }
        loadFeatured()
        for row in catalogRows {
            loadRow(row.id)
        }
        Task { await loadRecommended(app: app) }
    }

    func loadRow(_ id: String) {
        guard let row = row(id), let hub else { return }
        rows[id] = .loading
        Task {
            do {
                let items = try await hub.catalog(row.addon, row.catalog, extras: row.extraValues)
                rows[id] = .ready(items)
                await AnimeDetectStore.shared.detectCards(items)
            } catch {
                rows[id] = .failed(error.localizedDescription)
            }
        }
    }

    /// Up to six of Cinemeta's top rated movies with a background, else popular movies.
    func loadFeatured() {
        guard let hub else { return }
        let source = catalogRows.first { $0.fixed == .topMovies } ?? catalogRows.first { $0.fixed == .popularMovies }
        guard let source else {
            featured = .ready([])
            return
        }
        featured = .loading
        Task {
            do {
                let items = try await hub.catalog(source.addon, source.catalog, extras: source.extraValues)
                featured = .ready(Array(items.filter { $0.background != nil }.prefix(6)))
            } catch {
                featured = .failed(error.localizedDescription)
            }
        }
    }

    /// Trakt's "Recommended for you"; empty when not logged in.
    func loadRecommended(app: AppModel) async {
        let items = await app.tvTracking.recommendations()
        recommended = items.map { item in
            StremioMetaPreview(
                id: item.imdbID,
                type: item.type == "movie" ? "movie" : "series",
                name: item.title,
                poster: StremioPosters.poster(imdbID: item.imdbID),
                releaseInfo: item.year.map(String.init)
            )
        }
    }

    /// `2010 · ★ 8.8`.
    static func caption(_ item: StremioMetaPreview) -> String? {
        let parts = [
            AnimeDetectStore.shared.isAnime(item.id) ? "Anime" : nil,
            item.year.map(String.init) ?? item.releaseInfo,
            item.imdbRating.flatMap { $0 > 0 ? String(format: "★ %.1f", $0) : nil },
        ].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The show page for a catalog item.
    static func target(_ item: StremioMetaPreview) -> MediaTarget {
        MediaTarget(
            sourceID: MediaRecord.stremioSourceID,
            url: StremioLibrary.entryURL(type: item.type, id: item.id),
            title: item.name,
            coverURL: item.poster,
            kind: item.type == "movie" ? .movie : .tv
        )
    }

    /// Adds a catalog item to the library without opening it (the hero's +); its page fills the episodes later.
    static func addToLibrary(_ item: StremioMetaPreview, database: AppDatabase) async -> Bool {
        let target = target(item)
        let kind: MediaKind = StremioAnimeKind.isAnime(id: item.id, genres: item.genres) ? .anime : target.kind
        var record = MediaRecord(kind: kind, sourceID: target.sourceID, url: target.url, title: item.name)
        record.thumbnailURL = item.poster
        record.backgroundURL = item.background
        record.description = item.description
        record.year = item.year
        // An anime goes straight into the Anime library: the detection first, at most `AnimeOnAdd.wait`.
        let title = AnimeDetectStore.title(item)
        var plan = AnimeOnAdd.Plan.saveAsIs
        if let title {
            plan = await AnimeDetectStore.shared.planForAdding(title)
        }
        do {
            var saved = try await database.networkToLocalMedia(record)
            guard let id = saved.id else { return false }
            let imdb = StremioLibrary.imdbID(fromURL: target.url)
            if let imdb {
                try? await database.setExternalIDs(mediaID: id, ["imdb": imdb, "stremio:\(item.type)": item.id])
            }
            if case let .saveAsAnime(ids) = plan, saved.kind != .anime {
                saved = try await StremioAnimeLibrary.markAnime(ids, record: saved, imdbID: imdb, database: database)
            }
            try await database.setMediaFavorite(mediaID: id, true)
            MediaModeStore.shared.libraryChanged()
            if plan == .saveAndRecheck, let title {
                Task { @MainActor in
                    guard let ids = await AnimeDetectStore.shared.detect(title).ids,
                          let current = try? await database.media(id: id), current.kind != .anime else { return }
                    _ = try? await StremioAnimeLibrary.markAnime(ids, record: current, imdbID: imdb, database: database)
                    MediaModeStore.shared.libraryChanged()
                }
            }
            return true
        } catch {
            return false
        }
    }
}
