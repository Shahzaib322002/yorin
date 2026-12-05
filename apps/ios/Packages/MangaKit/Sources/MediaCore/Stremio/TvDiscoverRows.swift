import Foundation

/// The Cinemeta-backed rows of Movies & TV Discover.
public enum TvFixedRow: String, Sendable, Hashable, CaseIterable, Codable {
    case popularMovies = "popular_movies"
    case popularSeries = "popular_series"
    case topMovies = "top_movies"
    case topSeries = "top_series"
    case newMovies = "new_movies"
    case newSeries = "new_series"

    /// The row id (stored in the order and hidden sets).
    public var id: String {
        rawValue
    }

    public var type: String {
        switch self {
        case .popularMovies, .topMovies, .newMovies: "movie"
        case .popularSeries, .topSeries, .newSeries: "series"
        }
    }

    /// Cinemeta's catalog id.
    public var catalogId: String {
        switch self {
        case .popularMovies, .popularSeries: "top"
        case .topMovies, .topSeries: "imdbRating"
        case .newMovies, .newSeries: "year"
        }
    }

    /// Asks with `genre=<this year>`.
    public var thisYear: Bool {
        self == .newMovies || self == .newSeries
    }

    /// The fixed row a Cinemeta catalog is shown as, for the add-on page's "Show on Discover" switches.
    public static func forCinemeta(_ catalog: StremioCatalog) -> TvFixedRow? {
        allCases.first { $0.type == catalog.type && $0.catalogId == catalog.id }
    }
}

/// A Discover row that shows one add-on catalog.
public struct TvCatalogRow: Sendable, Hashable {
    public var id: String
    public var addon: StremioAddonRef
    public var catalog: StremioCatalog
    public var extras: [String: String]
    /// Set for the Cinemeta rows (their titles are ours); nil for an add-on's own catalog.
    public var fixed: TvFixedRow?

    public init(
        id: String,
        addon: StremioAddonRef,
        catalog: StremioCatalog,
        extras: [String: String] = [:],
        fixed: TvFixedRow? = nil
    ) {
        self.id = id
        self.addon = addon
        self.catalog = catalog
        self.extras = extras
        self.fixed = fixed
    }

    /// `extras` as request extras (genre first, as there is at most one).
    public var extraValues: [StremioExtraValue] {
        extras.sorted { $0.key < $1.key }.map { (name: $0.key, value: $0.value) }
    }
}

/// Builds Movies & TV Discover from the installed add-ons: hero, Continue watching, Trakt recommendations,
/// Cinemeta's popular / top rated / new-this-year rows, genre capsules, then one row per other add-on catalog that
/// needs no extra. Ids: `featured`, `continue`, `recommended`, the `TvFixedRow` ids, `genres`,
/// `catalog:<manifest id>/<type>/<catalog id>`.
public enum TvDiscoverRows {
    public static let featured = "featured"
    public static let continueWatching = "continue"
    /// Trakt's "Recommended for you"; empty (and so hidden) unless logged in.
    public static let recommended = "recommended"
    public static let genres = "genres"
    public static let catalogPrefix = "catalog:"
    public static let cinemetaID = "com.linvo.cinemeta"

    public static func catalogRowId(manifestID: String, catalog: StremioCatalog) -> String {
        "\(catalogPrefix)\(manifestID)/\(catalog.key)"
    }

    /// The row id a catalog of an add-on is shown under: a fixed id for Cinemeta's mapped catalogs, nil for
    /// Cinemeta's others, else `catalog:…` when it is discoverable.
    public static func rowId(manifestID: String, catalog: StremioCatalog) -> String? {
        if manifestID == cinemetaID {
            return TvFixedRow.forCinemeta(catalog)?.id
        }
        return catalog.isDiscoverable ? catalogRowId(manifestID: manifestID, catalog: catalog) : nil
    }

    public static func catalogRows(_ addons: [StremioAddonRef], year: Int) -> [TvCatalogRow] {
        let enabled = StremioSelection.ordered(addons.filter { $0.isUsable && $0.manifest.serves(resource: "catalog") })
        let cinemeta = enabled.first { $0.manifest.id == cinemetaID }
        var fixed: [TvCatalogRow] = []
        if let cinemeta {
            for row in TvFixedRow.allCases {
                guard let catalog = cinemeta.manifest.catalogs.first(where: {
                    $0.type == row.type && $0.id == row.catalogId
                }) else { continue }
                let extras = row.thisYear ? ["genre": String(year)] : [:]
                guard catalog.required(except: Set(extras.keys)).isEmpty else { continue }
                fixed.append(TvCatalogRow(id: row.id, addon: cinemeta, catalog: catalog, extras: extras, fixed: row))
            }
        }
        let others = enabled.filter { $0 != cinemeta }.flatMap { addon in
            StremioSelection.discoverCatalogs(addon).map { catalog in
                TvCatalogRow(
                    id: catalogRowId(manifestID: addon.manifest.id, catalog: catalog),
                    addon: addon,
                    catalog: catalog
                )
            }
        }
        return fixed + others
    }

    /// The catalog Search's "Popular movies" / "Popular TV shows" row shows for `type` (`movie`, `series`):
    /// Cinemeta's popular one, else the first enabled add-on's plain catalog of that type.
    public static func popular(_ addons: [StremioAddonRef], type: String, year: Int) -> TvCatalogRow? {
        let rows = catalogRows(addons, year: year)
        let fixed: TvFixedRow = type == "movie" ? .popularMovies : .popularSeries
        return rows.first { $0.fixed == fixed } ?? rows.first { $0.fixed == nil && $0.catalog.type == type }
    }

    /// Every row id, in the default order.
    public static func available(_ catalogRows: [TvCatalogRow], hasGenres: Bool) -> [String] {
        let fixed = catalogRows.filter { $0.fixed != nil }.map(\.id)
        let others = catalogRows.filter { $0.fixed == nil }.map(\.id)
        return [featured, continueWatching, recommended] + fixed + (hasGenres ? [genres] : []) + others
    }

    /// Stored order first, then rows the user never placed, each after its default-order neighbour; gone rows drop
    /// out.
    public static func ordered(stored: [String], available: [String]) -> [String] {
        let availableSet = Set(available)
        var seen = Set<String>()
        var known = stored.filter { availableSet.contains($0) && seen.insert($0).inserted }
        for (index, id) in available.enumerated() where !known.contains(id) {
            if let before = available[..<index].last(where: { known.contains($0) }),
               let position = known.firstIndex(of: before) {
                known.insert(id, at: position + 1)
            } else {
                known.insert(id, at: 0)
            }
        }
        return known
    }

    public static func visible(stored: [String], hidden: Set<String>, available: [String]) -> [String] {
        ordered(stored: stored, available: available).filter { !hidden.contains($0) }
    }

    /// The genre capsules: Cinemeta's popular movies genres, else the first catalog that has some.
    public static func genreOptions(_ catalogRows: [TvCatalogRow]) -> [String] {
        let row = catalogRows.first { $0.fixed == .popularMovies }
            ?? catalogRows.first { !$0.catalog.genreOptions.isEmpty }
        return row?.catalog.genreOptions ?? []
    }

    /// The same catalog of the other type (Popular movies ↔ Popular shows), for the grid's type switch.
    public static func sibling(_ addon: StremioAddonRef, of catalog: StremioCatalog) -> StremioCatalog? {
        addon.manifest.catalogs.first {
            $0.id == catalog.id && $0.type != catalog.type && ($0.type == "movie" || $0.type == "series")
        }
    }
}
