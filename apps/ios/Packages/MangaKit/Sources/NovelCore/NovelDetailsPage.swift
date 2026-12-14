import Foundation

// MARK: - Cache

/// The file `<caches>/novels/details/<novel id>.json`: the last answer, never in a backup.
public struct NovelDetailsCacheEntry: Codable, Hashable, Sendable {
    public var fetchedAt: Int64
    /// `nil`: the search found no match.
    public var details: NovelCatalogDetails?

    public init(fetchedAt: Int64, details: NovelCatalogDetails?) {
        self.fetchedAt = fetchedAt
        self.details = details
    }
}

public enum NovelDetailsCache {
    /// A linked novel's details are refreshed in the background after this many days.
    public static let ttlDays: Int64 = 30
    /// "No match found" is remembered this many days, so a page open does not search again.
    public static let noMatchTTLDays: Int64 = 1
    static let dayMs: Int64 = 86_400_000

    public enum Freshness: String, Sendable {
        /// Show it, ask nothing.
        case fresh
        /// Show it, refresh in the background.
        case stale
        /// Nothing usable: fetch (or auto-match).
        case missing
    }

    public static func freshness(
        _ entry: NovelDetailsCacheEntry?,
        link: NovelDetailsLink.State,
        now: Int64
    ) -> Freshness {
        guard let entry else { return .missing }
        let age = now - entry.fetchedAt
        switch (link, entry.details) {
        case let (.linked(linked), details?) where details.catalog == linked.catalog && details.id == linked.id:
            return age < ttlDays * dayMs ? .fresh : .stale
        case (.unset, nil) where age < noMatchTTLDays * dayMs:
            return .fresh
        default:
            return .missing
        }
    }

    /// A looked-up catalog cover for a source's novel (`cover` nil: no match), kept per `<source id>|<url>`.
    public struct CoverEntry: Codable, Hashable, Sendable {
        public var fetchedAt: Int64
        public var cover: String?

        public init(fetchedAt: Int64, cover: String?) {
            self.fetchedAt = fetchedAt
            self.cover = cover
        }
    }

    /// Looked-up covers (hits and misses) are kept for `ttlDays` days, so each novel is looked up once.
    public static func coverFresh(_ entry: CoverEntry, now: Int64) -> Bool {
        now - entry.fetchedAt < ttlDays * dayMs
    }
}

// MARK: - The page

/// How the title page fills gaps from the catalog and what the Details block says. The entry's own fields are never
/// overwritten; the catalog only fills what is missing (`fill-cases.json`).
public enum NovelDetailsPage {
    /// An entry description shorter than this (trimmed) gives way to a longer catalog one.
    public static let shortDescription = 60
    public static let maxGenres = 8

    public struct EntryFields: Sendable {
        public var description: String?
        public var genres: [String]
        public var coverUrl: String?

        public init(description: String?, genres: [String], coverUrl: String?) {
            self.description = description
            self.genres = genres
            self.coverUrl = coverUrl
        }
    }

    public enum Origin: String, Sendable { case entry, catalog }

    public struct Row: Hashable, Sendable {
        public var label: String
        public var value: String
    }

    public struct Stars: Hashable, Sendable {
        public var full: Int
        public var half: Bool
    }

    public struct Merged: Sendable {
        public var description: String?
        public var descriptionFrom: Origin?
        public var genres: [String]
        public var genresFrom: Origin?
        public var coverUrl: String?
        public var coverFrom: Origin?
        /// Shown when the entry's cover fails to load.
        public var coverFallback: String?
        public var rows: [Row]
        public var stars: Stars?
        public var source: String?
        public var sourceUrl: String?
    }

    /// The rating rounded to the nearest half star.
    public static func stars(_ rating: Double?) -> Stars? {
        guard let rating, rating > 0 else { return nil }
        let halves = Int((min(5, rating) * 2).rounded())
        return Stars(full: halves / 2, half: halves % 2 == 1)
    }

    private static func grouped(_ number: Int64) -> String {
        let digits = String(number)
        var out = ""
        for (offset, digit) in digits.reversed().enumerated() {
            if offset > 0, offset % 3 == 0, digit != "-" {
                out.append(",")
            }
            out.append(digit)
        }
        return String(out.reversed())
    }

    private static func positionText(_ value: Double) -> String {
        value == value.rounded() ? String(Int64(value)) : String(value)
    }

    public static func seriesLine(_ series: DetailsSeries) -> String {
        guard let position = series.position else { return "\(series.name) series" }
        return "Book \(positionText(position)) of \(series.name)"
    }

    public static func rows(_ details: NovelCatalogDetails) -> [Row] {
        var rows: [Row] = []
        if let rating = details.rating, rating > 0 {
            var value = String(format: "%.1f", rating)
            if let count = details.ratingCount, count > 0 {
                value += " \u{B7} \(grouped(count)) \(count == 1 ? "rating" : "ratings")"
            }
            rows.append(Row(label: "Rating", value: value))
        }
        if let pages = details.pages, pages > 0 {
            rows.append(Row(label: "Pages", value: String(pages)))
        }
        if let year = details.year, year != 0 {
            rows.append(Row(label: "First published", value: String(year)))
        }
        if let publisher = details.publisher, !publisher.isEmpty {
            rows.append(Row(label: "Publisher", value: publisher))
        }
        if let series = details.series {
            rows.append(Row(label: "Series", value: seriesLine(series)))
        }
        if let isbn = details.isbn, !isbn.isEmpty {
            rows.append(Row(label: "ISBN", value: isbn))
        }
        return rows
    }

    public static func merge(_ entry: EntryFields, _ details: NovelCatalogDetails?) -> Merged {
        let own = entry.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let theirs = details?.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var description: String? = own.isEmpty ? nil : own
        var descriptionFrom: Origin? = own.isEmpty ? nil : .entry
        if !theirs.isEmpty, own.count < shortDescription, theirs.count > own.count {
            description = theirs
            descriptionFrom = .catalog
        }
        let hasGenres = !entry.genres.isEmpty
        let genres = hasGenres ? entry.genres : Array((details?.genres ?? []).prefix(maxGenres))
        let cover = entry.coverUrl.flatMap { $0.isEmpty ? nil : $0 }
        let theirCover = details?.coverUrl.flatMap { $0.isEmpty ? nil : $0 }
        return Merged(
            description: description,
            descriptionFrom: descriptionFrom,
            genres: genres,
            genresFrom: genres.isEmpty ? nil : (hasGenres ? .entry : .catalog),
            coverUrl: cover ?? theirCover,
            coverFrom: cover != nil ? .entry : (theirCover != nil ? .catalog : nil),
            coverFallback: cover != nil ? theirCover : nil,
            rows: details.map(rows) ?? [],
            stars: details.flatMap { stars($0.rating) },
            source: details.map { "From \($0.catalog.label)" },
            sourceUrl: details?.linkUrl
        )
    }
}

// MARK: - Covers per source

public enum NovelCoverPick {
    public enum Mode: String, Sendable { case source, catalog }
    public enum Entry: String, Sendable { case ok, missing, failed }
    public enum Catalog: String, Sendable { case match, matchFailed, none, pending }
    public enum Shown: String, Sendable { case entry, catalog, placeholder }

    /// Which cover a novel shows (`cover-cases.json`). `source` (default): the plugin's, the catalog's only when the
    /// plugin's is missing or failed to load. `catalog` (Catalog first): the matched catalog cover, else the plugin's.
    public static func pick(_ mode: Mode, entry: Entry, catalog: Catalog) -> Shown {
        if mode == .catalog {
            if catalog == .match {
                return .catalog
            }
            return entry == .ok ? .entry : .placeholder
        }
        if entry == .ok {
            return .entry
        }
        return catalog == .match ? .catalog : .placeholder
    }

    /// At most this many catalog lookups run at a time.
    public static let maxInFlight = 2
}

/// The lazy lookup of catalog covers: at most `limit` lookups in flight, in the order they were asked; a key is
/// looked up once (a result, `nil` included, is kept); a failure is not kept, so a later ask tries again.
@MainActor
public final class LookupQueue<Value: Sendable> {
    private var results: [String: Value] = [:]
    private var asked: Set<String> = []
    private var waiting: [String] = []
    private var flying = 0
    private let limit: Int
    private let run: @MainActor (String) async throws -> Value
    private let done: @MainActor (String, Value) -> Void

    public init(
        limit: Int = NovelCoverPick.maxInFlight,
        run: @escaping @MainActor (String) async throws -> Value,
        done: @escaping @MainActor (String, Value) -> Void
    ) {
        self.limit = limit
        self.run = run
        self.done = done
    }

    public func value(for key: String) -> Value? {
        results[key]
    }

    public var inFlight: Int {
        flying
    }

    /// Asks for `key`: nothing happens when it is known, waiting or running.
    public func ask(_ key: String) {
        guard results[key] == nil, !asked.contains(key) else { return }
        asked.insert(key)
        waiting.append(key)
        pump()
    }

    private func pump() {
        while flying < limit, !waiting.isEmpty {
            let key = waiting.removeFirst()
            flying += 1
            Task { @MainActor in
                do {
                    let value = try await run(key)
                    results[key] = value
                    done(key, value)
                } catch {}
                flying -= 1
                asked.remove(key)
                pump()
            }
        }
    }
}
