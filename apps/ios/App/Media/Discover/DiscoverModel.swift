import Foundation
import MangaData
import MediaRuntime
import Observation

/// A row's content while it loads, once it has, or why it couldn't.
enum Loadable<Value: Sendable>: Sendable {
    case loading
    case ready(Value)
    case failed(String)

    var value: Value? {
        if case let .ready(value) = self {
            return value
        }
        return nil
    }

    var isLoading: Bool {
        if case .loading = self {
            return true
        }
        return false
    }
}

/// A source's "Latest" row: `rowID` opens its See all.
struct SourceLatest: Sendable {
    var sourceID: Int64
    var rowID: String?
    var title: String
    var items: [MediaItem]

    private static let latest = try? NSRegularExpression(pattern: "(?i)latest|recent|new|update")

    /// The home row whose id or title says latest / recent / new / update, else the first with items.
    static func pick(_ sections: [MediaHomeSection], sourceID: Int64) -> SourceLatest? {
        let rows = sections.filter { !$0.items.isEmpty }
        let row = rows.first { section in
            let text = "\(section.id ?? "") \(section.title)"
            return latest?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        } ?? rows.first
        return row.map { SourceLatest(sourceID: sourceID, rowID: $0.id, title: $0.title, items: $0.items) }
    }
}

/// Browse › Discover's rows: AniList rows, the library's Continue watching and seeds, and each anime source's
/// latest row.
@MainActor
@Observable
final class DiscoverModel {
    struct BecauseRow: Identifiable {
        let seed: DiscoverSeed
        var state: Loadable<[CatalogMedia]>

        var id: Int {
            seed.anilistID
        }
    }

    static let featuredCount = 6

    var rows: [DiscoverRow: Loadable<[CatalogMedia]>] = [:]
    var airingToday: Loadable<[AiringEntry]> = .loading
    var because: [BecauseRow] = []
    var sources: [Int64: Loadable<SourceLatest>] = [:]
    /// Installed anime sources, by name.
    var sourceNames: [(id: Int64, name: String)] = []
    var continueWatching: [MediaHistoryItem] = []
    var links = LibraryLinks()
    var season = AniListQueries.season(of: Date())
    @ObservationIgnored private var started = false
    @ObservationIgnored private let client: AniListCatalogClient
    @ObservationIgnored let preferences: DiscoverPreferences

    init(client: AniListCatalogClient = .shared, preferences: DiscoverPreferences = .shared) {
        self.client = client
        self.preferences = preferences
    }

    /// Trending titles with a banner, for the hero carousel.
    var featured: Loadable<[CatalogMedia]> {
        switch rows[.trending] ?? .loading {
        case let .ready(items): .ready(Array(items.filter { $0.banner != nil }.prefix(Self.featuredCount)))
        case let .failed(message): .failed(message)
        case .loading: .loading
        }
    }

    /// Every row id there is, for Edit Discover.
    var available: [String] {
        DiscoverLayout.ordered(stored: preferences.order, available: allRowIDs)
    }

    /// Visible row ids, top to bottom.
    var order: [String] {
        DiscoverLayout.visible(stored: preferences.order, hidden: preferences.hidden, available: allRowIDs)
    }

    private var allRowIDs: [String] {
        DiscoverLayout.defaultOrder + sourceNames.map { DiscoverLayout.sourceRowID($0.id) }
    }

    /// A row's title for the rows and Edit Discover.
    func title(_ id: String) -> String {
        if let row = DiscoverRow(rawValue: id) {
            return row.title
        }
        if let sourceID = DiscoverLayout.sourceID(of: id) {
            return "Latest on \(sourceNames.first { $0.id == sourceID }?.name ?? "source")"
        }
        return id
    }

    var seasonCaption: String {
        "\(season.0.title) \(season.1)"
    }

    func query(for row: DiscoverRow) -> CatalogQuery {
        let adult = preferences.adult
        switch row {
        case .season: return CatalogQuery(sort: .popularity, season: season.0, year: season.1, adult: adult)
        case .popular: return CatalogQuery(sort: .popularity, adult: adult)
        case .topRated: return CatalogQuery(sort: .score, adult: adult)
        default: return CatalogQuery(sort: .trending, adult: adult)
        }
    }

    // MARK: Loading

    func start(app: AppModel) async {
        guard !started else {
            await loadLibrary(app: app, seeds: false)
            await syncSources(app: app)
            return
        }
        started = true
        await reload(app: app)
    }

    func reload(app: AppModel) async {
        season = AniListQueries.season(of: Date())
        for row in DiscoverRow.catalogRows {
            loadRow(row)
        }
        loadAiringToday()
        sources = [:]
        await loadLibrary(app: app, seeds: true)
        await syncSources(app: app)
    }

    func loadRow(_ row: DiscoverRow) {
        rows[row] = .loading
        let query = query(for: row)
        Task {
            rows[row] = await load { [client] in try await client.browse(query).items }
        }
    }

    func loadAiringToday() {
        airingToday = .loading
        let adult = preferences.adult
        let (from, to) = ScheduleModel.bounds(Date())
        Task {
            airingToday = await load { [client] in
                try await client.schedule(from: from, to: to).filter { adult || !$0.media.isAdult }
            }
        }
    }

    func loadBecause(_ seed: DiscoverSeed) {
        setBecause(seed, .loading)
        let adult = preferences.adult
        let library = links.inLibrary
        Task {
            let result = await load { [client] in
                try await client.recommendations(id: seed.anilistID)
                    .filter { library[$0.id] == nil && (adult || !$0.isAdult) }
            }
            setBecause(seed, result)
        }
    }

    func loadSource(_ sourceID: Int64, app: AppModel) {
        sources[sourceID] = .loading
        Task {
            sources[sourceID] = await load {
                guard let host = await app.media.host(for: sourceID) else {
                    throw MediaPlaybackError.sourceMissing("This source")
                }
                // A source with no home rows reads as empty, and the row is left out.
                return try await SourceLatest.pick(host.getHome(), sourceID: sourceID)
                    ?? SourceLatest(sourceID: sourceID, rowID: nil, title: "", items: [])
            }
        }
    }

    private func loadLibrary(app: AppModel, seeds: Bool) async {
        let library = CatalogLibrary(app: app)
        links = await library.links()
        continueWatching = await (try? app.database.continueWatching(limit: 20, kinds: [.anime])) ?? []
        guard seeds else { return }
        let picked = await library.seeds()
        because = picked.map { BecauseRow(seed: $0, state: .loading) }
        for seed in picked {
            loadBecause(seed)
        }
    }

    /// One "Latest" row per installed anime source, following installs and removals.
    func syncSources(app: AppModel, loadRows: Bool = true) async {
        await app.media.start()
        let installed = app.media.sources(for: .anime)
        let known = Set(sources.keys)
        sourceNames = installed.map { ($0.id, $0.name) }
        sources = sources.filter { entry in installed.contains { $0.id == entry.key } }
        for source in installed where loadRows && !known.contains(source.id) {
            loadSource(source.id, app: app)
        }
    }

    private func setBecause(_ seed: DiscoverSeed, _ state: Loadable<[CatalogMedia]>) {
        if let index = because.firstIndex(where: { $0.seed == seed }) {
            because[index].state = state
        }
    }

    private func load<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async -> Loadable<T> {
        do {
            return try await .ready(work())
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
