import Foundation
import MangaData
import MediaCore

/// A value that is loading, loaded or failed with a sentence for the user.
enum TVLoad<Value: Sendable>: Sendable {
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

/// The AniList rows of the Anime page.
enum TVAnimeRow: String, CaseIterable, Sendable {
    case trending, season, popular, topRated

    var title: String {
        switch self {
        case .trending: "Trending anime"
        case .season: "This season"
        case .popular: "Popular anime"
        case .topRated: "Top rated anime"
        }
    }

    func query() -> CatalogQuery {
        let season = AniListQueries.season(of: Date())
        switch self {
        case .trending: return CatalogQuery(sort: .trending)
        case .season: return CatalogQuery(sort: .popularity, season: season.0, year: season.1)
        case .popular: return CatalogQuery(sort: .popularity)
        case .topRated: return CatalogQuery(sort: .score)
        }
    }
}

/// The network side of the TV screens: AniList (anime rows, search) and the Stremio add-ons (Cinemeta rows, search,
/// title details). Everything goes through the same cached clients as iOS.
final class TVCatalogService: Sendable {
    static let shared = TVCatalogService()

    let anilist: AniListCatalogClient
    let stremio: StremioClient

    init(anilist: AniListCatalogClient = .shared, stremio: StremioClient? = nil) {
        self.anilist = anilist
        if let stremio {
            self.stremio = stremio
        } else {
            let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                .appendingPathComponent("Yorin/stremio", isDirectory: true)
            if let cache {
                try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            }
            self.stremio = StremioClient(
                // Aniyomi extensions on this iPhone answer their yorin-local:// add-ons in-process.
                http: LocalAniyomiHTTP(inner: URLSessionMediaHTTP(session: TVCatalogService.session)),
                cacheDirectory: cache
            )
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 45
        return URLSession(configuration: configuration)
    }()

    // MARK: Add-ons

    /// The installed add-ons in order; Cinemeta and OpenSubtitles v3 when the database holds none yet.
    static func addons(_ database: AppDatabase) async -> [StremioAddonRef] {
        let records = await (try? database.stremioAddons()) ?? []
        let refs = records.compactMap { record -> StremioAddonRef? in
            let manifestURL = record.transportURL.hasSuffix("manifest.json")
                ? record.transportURL : record.transportURL + "/manifest.json"
            guard let manifest = StremioManifest.parse(record.manifestJSON) else { return nil }
            return StremioAddonRef(
                manifestURL: manifestURL,
                manifest: manifest,
                enabled: record.enabled,
                position: record.position
            )
        }
        return refs.isEmpty ? StremioDefaults.addons : refs
    }

    // MARK: Rows

    func anime(_ row: TVAnimeRow) async throws -> [CatalogMedia] {
        #if DEBUG
            if TVSeed.enabled {
                return try await TVSeed.anime(row)
            }
        #endif
        return try await anilist.browse(row.query()).items
    }

    func catalog(_ row: TvCatalogRow) async throws -> [StremioMetaPreview] {
        #if DEBUG
            if TVSeed.enabled {
                return try await TVSeed.previews(row.fixed)
            }
        #endif
        return try await stremio.catalog(
            manifestURL: row.addon.manifestURL,
            catalog: row.catalog,
            extras: row.extraValues
        )
    }

    static func rowTitle(_ row: TvCatalogRow) -> String {
        if let fixed = row.fixed {
            return fixedTitles[fixed] ?? row.catalog.name
        }
        return row.catalog.name
    }

    static let fixedTitles: [TvFixedRow: String] = [
        .popularMovies: "Popular movies",
        .popularSeries: "Popular shows",
        .topMovies: "Top rated movies",
        .topSeries: "Top rated shows",
        .newMovies: "New movies",
        .newSeries: "New shows",
    ]

    // MARK: Search

    func searchAnime(_ text: String) async throws -> [CatalogMedia] {
        #if DEBUG
            if TVSeed.enabled {
                return try await TVSeed.searchAnime(text)
            }
        #endif
        return try await anilist.search(text, adult: false)
    }

    /// Movies and shows: every enabled catalog that searches, movies first.
    func searchMovies(_ text: String, addons: [StremioAddonRef]) async -> (items: [StremioMetaPreview], failed: Bool) {
        #if DEBUG
            if TVSeed.enabled {
                return await (TVSeed.searchMovies(text), false)
            }
        #endif
        let usable = addons.filter { $0.isUsable && $0.manifest.serves(resource: "catalog") }
            .sorted { $0.position < $1.position }
        let catalogs = usable.flatMap { addon in
            addon.manifest.catalogs.filter { $0.supportsSearch && ($0.type == "movie" || $0.type == "series") }
                .map { (addon, $0) }
        }
        let client = stremio
        let outcomes = await withTaskGroup(of: (Int, [StremioMetaPreview]?).self) { group in
            for (index, pair) in catalogs.enumerated() {
                group.addTask {
                    let items = try? await client.catalog(
                        manifestURL: pair.0.manifestURL,
                        catalog: pair.1,
                        extras: [(name: "search", value: text)]
                    )
                    return (index, items)
                }
            }
            var results: [(Int, [StremioMetaPreview]?)] = []
            for await outcome in group {
                results.append(outcome)
            }
            return results.sorted { $0.0 < $1.0 }
        }
        var seen = Set<String>()
        var items: [StremioMetaPreview] = []
        for case let (_, list?) in outcomes {
            for item in list where seen.insert("\(item.type):\(item.id)").inserted {
                items.append(item)
            }
        }
        return (items, outcomes.contains { $0.1 == nil })
    }
}

// MARK: - Title details

extension TVCatalogService {
    static let cinemetaManifest = StremioDefaults.cinemetaURL

    /// A title's meta from Cinemeta (or the first add-on that serves `meta` for the type).
    func stremioMeta(type: String, id: String, addons: [StremioAddonRef]) async -> StremioMeta? {
        #if DEBUG
            if TVSeed.enabled {
                return TVSeed.meta(type: type, id: id)
            }
        #endif
        let candidates = addons.filter { $0.isUsable && $0.manifest.serves(resource: "meta") }
            .sorted { $0.position < $1.position }
        for addon in candidates {
            if let meta = try? await stremio.meta(manifestURL: addon.manifestURL, type: type, id: id) {
                return meta
            }
        }
        return nil
    }

    func aniListShow(id: Int, title: String) async -> AniListShow? {
        #if DEBUG
            if TVSeed.enabled {
                return TVSeed.show(id: id, title: title)
            }
        #endif
        return await AniListShowClient.fetch(anilistID: Int64(id), malID: nil, title: title)
    }

    /// The cast with photos from TMDB, when the build has a token and the title has an IMDb id.
    @MainActor
    func tmdbCast(imdbID: String?, isTV: Bool) async -> [TVCastMember] {
        #if DEBUG
            if TVSeed.enabled {
                return []
            }
        #endif
        guard TMDBClient.isAvailable, let imdbID, let tmdb = await TMDBClient.find(imdbID: imdbID, isTV: isTV),
              let details = await TMDBClient.details(id: tmdb, isTV: isTV) else { return [] }
        return details.cast.prefix(20).map {
            TVCastMember(id: "tmdb\($0.id)", name: $0.name, role: $0.character, image: $0.profileURL)
        }
    }
}
