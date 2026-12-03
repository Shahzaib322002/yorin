import Foundation
import MangaData
import MediaCore
import MediaRuntime

/// A franchise's season row from AniList (docs/anime-seasons.md), cached on disk for a week under every member's
/// AniList id, so any season of a franchise opens with the row at once.
@MainActor
enum AnimeSeasonsStore {
    static let lifetime: TimeInterval = 7 * 24 * 3600
    static let partialLifetime: TimeInterval = 24 * 3600
    static let maxFranchises = 300

    private struct Entry: Codable {
        var fetchedAt: Date
        var lifetime: TimeInterval
        var list: AnimeSeasonList
    }

    private static var entries: [Int64: Entry]?
    private static var inFlight: [Int64: Task<AnimeSeasonList?, Never>] = [:]

    private static var fileURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("anime-seasons.json")
    }

    /// The cached row for `anilistID`, fresh or not; nil when never fetched.
    static func cached(_ anilistID: Int64) -> AnimeSeasonList? {
        loaded()[anilistID]?.list
    }

    /// The row for `anilistID`: the cache while fresh, else the AniList walk. Nil when AniList can't be reached and
    /// nothing is cached.
    static func seasons(anilistID: Int64) async -> AnimeSeasonList? {
        if let entry = loaded()[anilistID], Date().timeIntervalSince(entry.fetchedAt) < entry.lifetime {
            return entry.list
        }
        if let running = inFlight[anilistID] {
            return await running.value
        }
        let task = Task { await fetch(anilistID: anilistID) }
        inFlight[anilistID] = task
        let list = await task.value
        inFlight[anilistID] = nil
        return list ?? cached(anilistID)
    }

    private static func fetch(anilistID: Int64) async -> AnimeSeasonList? {
        let (graph, complete) = await AnimeSeasonsClient.walk(from: anilistID)
        guard graph.nodes[anilistID] != nil else { return nil }
        let list = AnimeSeasons.build(graph, current: anilistID)
        store(list, lifetime: complete ? lifetime : partialLifetime)
        return list
    }

    private static func loaded() -> [Int64: Entry] {
        if let entries {
            return entries
        }
        var result: [Int64: Entry] = [:]
        if let url = fileURL, let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) {
            for (key, entry) in decoded {
                if let id = Int64(key) {
                    result[id] = entry
                }
            }
        }
        entries = result
        return result
    }

    private static func store(_ list: AnimeSeasonList, lifetime: TimeInterval) {
        var all = loaded()
        let entry = Entry(fetchedAt: Date(), lifetime: lifetime, list: list)
        for id in list.memberIDs {
            all[id] = entry
        }
        let franchises = Dictionary(grouping: all, by: { $0.value.list.key ?? $0.key })
        if franchises.count > maxFranchises {
            let oldest = franchises.sorted { ($0.value.first?.value.fetchedAt ?? .distantPast)
                < ($1.value.first?.value.fetchedAt ?? .distantPast)
            }
            .prefix(franchises.count - maxFranchises)
            for (_, members) in oldest {
                for (id, _) in members {
                    all[id] = nil
                }
            }
        }
        entries = all
        guard let url = fileURL else { return }
        let encoded = Dictionary(uniqueKeysWithValues: all.map { (String($0.key), $0.value) })
        if let data = try? JSONEncoder().encode(encoded) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

/// The AniList side: one batched request per round until the walk has every reachable entry.
enum AnimeSeasonsClient {
    /// The graph and whether the walk finished (false after a failed round).
    static func walk(from anilistID: Int64) async -> (AnimeFranchiseGraph, Bool) {
        var graph = AnimeFranchiseGraph()
        for _ in 0 ..< AnimeFranchiseGraph.maxRounds {
            let ids = graph.frontier(from: anilistID)
            if ids.isEmpty {
                return (graph, true)
            }
            guard let data = await post(ids: Array(ids.prefix(50))), graph.merge(response: data) else {
                return (graph, false)
            }
        }
        return (graph, graph.frontier(from: anilistID).isEmpty)
    }

    private static func post(ids: [Int64]) async -> Data? {
        var request = URLRequest(url: AniListShowClient.endpoint, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = AnimeFranchiseGraph.body(ids: ids)
        guard let (data, response) = try? await TrackerHTTP.session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}

/// Which entry on a source is which season: remembered per (source, AniList id), misses for a day.
@MainActor
enum AnimeSeasonSourceMap {
    struct Hit: Codable, Hashable {
        var url: String
        var title: String
        var cover: String?
    }

    private struct Stored: Codable {
        var hits: [String: Hit] = [:]
        var misses: [String: Date] = [:]
    }

    private static let defaultsKey = "anime.seasons.sourceMap"
    static let missLifetime: TimeInterval = 24 * 3600
    private static var stored: Stored?

    private static func key(_ sourceID: Int64, _ anilistID: Int64) -> String {
        "\(sourceID)|\(anilistID)"
    }

    private static func load() -> Stored {
        if let stored {
            return stored
        }
        let value = UserDefaults.standard.data(forKey: defaultsKey)
            .flatMap { try? JSONDecoder().decode(Stored.self, from: $0) } ?? Stored()
        stored = value
        return value
    }

    private static func save(_ value: Stored) {
        stored = value
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    static func hit(sourceID: Int64, anilistID: Int64) -> Hit? {
        load().hits[key(sourceID, anilistID)]
    }

    static func missedRecently(sourceID: Int64, anilistID: Int64) -> Bool {
        load().misses[key(sourceID, anilistID)].map { Date().timeIntervalSince($0) < missLifetime } ?? false
    }

    static func remember(sourceID: Int64, anilistID: Int64, hit: Hit) {
        var value = load()
        let key = key(sourceID, anilistID)
        guard value.hits[key] != hit || value.misses[key] != nil else { return }
        value.hits[key] = hit
        value.misses[key] = nil
        if value.hits.count > 2000 {
            value.hits.removeAll()
            value.hits[key] = hit
        }
        save(value)
    }

    static func rememberMiss(sourceID: Int64, anilistID: Int64) {
        var value = load()
        value.misses = value.misses.filter { Date().timeIntervalSince($0.value) < missLifetime }
        value.misses[key(sourceID, anilistID)] = Date()
        save(value)
    }
}

/// Finds a season of the franchise on one source by its titles, strictly (docs/anime-seasons.md, section 3).
enum AnimeSeasonFinder {
    static let searchTimeout: Duration = .seconds(12)
    /// Romaji, English and the first two synonyms, at most.
    static let maxQueries = 4

    /// The remembered entry, else a search; nil when the source doesn't have the season.
    @MainActor
    static func find(
        _ season: AnimeSeason,
        in list: AnimeSeasonList,
        sourceID: Int64,
        media: MediaHub
    ) async -> AnimeSeasonSourceMap.Hit? {
        // An AniList-backed page has every season: its own AniList page.
        if sourceID == MediaRecord.anilistSourceID {
            return AnimeSeasonSourceMap.Hit(url: AniListTitle.url(season.id), title: season.title, cover: season.cover)
        }
        if let hit = AnimeSeasonSourceMap.hit(sourceID: sourceID, anilistID: season.id) {
            return hit
        }
        if AnimeSeasonSourceMap.missedRecently(sourceID: sourceID, anilistID: season.id) {
            return nil
        }
        await media.start()
        guard let host = await media.host(for: sourceID) else { return nil }
        for query in season.searchTitles.prefix(maxQueries) {
            let items = await search(host, query: query)
            if let match = best(season, siblings: list.all, candidates: Array(items.prefix(20))) {
                let hit = AnimeSeasonSourceMap.Hit(url: match.url, title: match.title, cover: match.cover)
                AnimeSeasonSourceMap.remember(sourceID: sourceID, anilistID: season.id, hit: hit)
                return hit
            }
        }
        AnimeSeasonSourceMap.rememberMiss(sourceID: sourceID, anilistID: season.id)
        return nil
    }

    private static func search(_ host: MediaSourceHost, query: String) async -> [MediaItem] {
        await withTaskGroup(of: [MediaItem]?.self) { group in
            group.addTask { try? await host.search(query: query) }
            group.addTask {
                try? await Task.sleep(for: searchTimeout)
                return nil
            }
            let first = await group.next()
            group.cancelAll()
            return first.flatMap(\.self) ?? []
        }
    }

    /// How well a source title matches a season: the best of its titles against the candidate's, 0–100.
    nonisolated static func score(_ season: AnimeSeason, _ item: MediaItem) -> Int {
        let titles = season.searchTitles
        guard let first = titles.first else { return 0 }
        return TitleSimilarity.score(
            title: first,
            alternatives: Array(titles.dropFirst()),
            remoteTitle: item.title,
            remoteAlternatives: [item.englishTitle].compactMap(\.self)
        )
    }

    /// The strong match for `season` among `candidates`: strong (≥ 90), the year within one when both are known,
    /// and not a better fit for another season of the franchise. The highest score wins, then the earlier result.
    nonisolated static func best(_ season: AnimeSeason, siblings: [AnimeSeason], candidates: [MediaItem])
        -> MediaItem? {
        var best: (item: MediaItem, score: Int)?
        for item in candidates {
            if let wanted = season.year, let year = item.year.flatMap({ Int($0.prefix(4)) }), abs(year - wanted) > 1 {
                continue
            }
            let score = score(season, item)
            guard score >= TitleSimilarity.strongThreshold else { continue }
            let other = siblings.filter { $0.id != season.id }.map { Self.score($0, item) }.max() ?? 0
            guard other <= score else { continue }
            if score > (best?.score ?? -1) {
                best = (item, score)
            }
        }
        return best?.item
    }
}
