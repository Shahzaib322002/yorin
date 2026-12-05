import Foundation
import MangaData
import MediaCore
import MediaRuntime

/// A catalog title found on an installed source. `verified` means the source's MAL id agreed with AniList's.
struct CatalogMatch: Hashable, Sendable {
    var sourceID: Int64
    var sourceName: String
    var url: String
    var title: String
    var cover: String?
    var verified: Bool
    /// The `AnimeMatch` score; nil for a stored or hand-picked match.
    var score: Int?

    var target: MediaTarget {
        MediaTarget(sourceID: sourceID, url: url, title: title, coverURL: cover)
    }
}

/// One source as the matcher sees it, so tests can stand in for the media runtime.
protocol MatchableSource: Sendable {
    var id: Int64 { get }
    var name: String { get }
    func search(_ query: String) async throws -> [MediaItem]
    /// The MAL id the source's detail page reports, if any.
    func malID(url: String) async throws -> Int?
}

/// Scores a source's search result against an AniList entry with the shared rules, `AnimeMatch`
/// (`docs/anime-match.md`): `TitleSimilarity` over AniList's titles, then the year, season numbers, format and episode
/// count. 0–100. Kept identical to Android and desktop through `contracts/fixtures/anime-match`.
enum CatalogMatchScoring {
    static let accept = AnimeMatch.accept
    static let verifyFloor = AnimeMatch.verifyFloor

    static func seasonNumber(_ title: String) -> Int? {
        AnimeMatch.seasonNumber(title)
    }

    static func identity(_ media: CatalogMedia) -> AnimeMatch.Identity {
        AnimeMatch.Identity(
            anilistID: media.id,
            malID: media.idMal,
            romaji: media.romaji ?? media.userPreferred ?? (media.english == nil ? media.title : nil),
            english: media.english,
            native: media.native,
            synonyms: media.synonyms,
            year: media.startYear,
            format: media.format,
            episodes: media.episodes
        )
    }

    static func candidate(_ item: MediaItem) -> AnimeMatch.Candidate {
        AnimeMatch.Candidate(
            url: item.url,
            title: item.title,
            englishTitle: item.englishTitle,
            year: item.year,
            type: item.type,
            // Only a count the source states as the entry's; sub/dub counts can be numbered from the series' start.
            episodes: item.extra["episodes"]?.int
        )
    }

    static func score(_ media: CatalogMedia, _ item: MediaItem) -> Int {
        AnimeMatch.score(identity(media), candidate(item))
    }

    /// What to search each source for: romaji, English, then synonyms, without repeats.
    static func queries(_ media: CatalogMedia, max: Int = 3) -> [String] {
        identity(media).queries(max: max)
    }

    /// The verdict once the detail page answered: matching MAL ids accept anything worth verifying, different ones
    /// reject even a perfect title, and without ids on both sides only a strong title match counts.
    static func accepts(_ media: CatalogMedia, score: Int, sourceMalID: Int?) -> Bool {
        AnimeMatch.accepts(malID: media.idMal, score: score, sourceMalID: sourceMalID)
    }

    /// Searches every source with AniList's titles (stopping per source at the first strong hit), then checks the
    /// best candidates' MAL ids. Verified matches beat unverified ones; then the higher score wins.
    static func findBest(_ media: CatalogMedia, sources: [any MatchableSource]) async -> CatalogMatch? {
        await withTaskGroup(of: (CatalogMatch, Int)?.self) { group in
            for source in sources {
                group.addTask { await bestOn(media, source: source) }
            }
            var best: (CatalogMatch, Int)?
            for await result in group {
                guard let result else { continue }
                if let current = best {
                    let better = result.0.verified != current.0.verified
                        ? result.0.verified
                        : result.1 > current.1
                    if better {
                        best = result
                    }
                } else {
                    best = result
                }
            }
            return best?.0
        }
    }

    /// One source's match: searched with AniList's titles (stopping at the first strong hit), then `AnimeMatch.pick`
    /// over the results (the first 8 per query), asking the source's detail page for its MAL id only where the rules
    /// check it.
    static func bestOn(_ media: CatalogMedia, source: any MatchableSource) async -> (CatalogMatch, Int)? {
        let identity = identity(media)
        var items: [MediaItem] = []
        for query in identity.queries() {
            let results = await (try? source.search(query)) ?? []
            items += results.prefix(8)
            if items.contains(where: { AnimeMatch.score(identity, candidate($0)) >= accept }) || Task.isCancelled {
                break
            }
        }
        guard let match = await AnimeMatch.pick(identity, items.map(candidate), malID: { found in
            try? await source.malID(url: found.url)
        }), let item = items.first(where: { $0.url == match.url }) else { return nil }
        let found = CatalogMatch(
            sourceID: source.id,
            sourceName: source.name,
            url: item.url,
            title: item.title,
            cover: item.cover,
            verified: match.verified,
            score: match.score
        )
        return (found, match.score)
    }
}

/// A source host as a `MatchableSource`.
private struct HostSource: MatchableSource {
    let id: Int64
    let name: String
    let host: MediaSourceHost

    func search(_ query: String) async throws -> [MediaItem] {
        try await host.search(query: query, page: 1)
    }

    func malID(url: String) async throws -> Int? {
        try await host.getDetail(url: url).malId
    }
}

/// Finds AniList titles on the installed anime sources, remembering each match in `media_mapping`.
@MainActor
struct CatalogMatcher {
    static let provider = "anilist"

    let media: MediaHub
    let database: AppDatabase

    init(app: AppModel) {
        media = app.media
        database = app.database
    }

    /// The saved match, if its source is still installed.
    func stored(_ catalog: CatalogMedia) async -> CatalogMatch? {
        await media.start()
        let installed = media.sources(for: .anime)
        let mappings = await (try? database.mediaMappings(
            catalogProvider: Self.provider,
            catalogID: String(catalog.id)
        )) ?? []
        guard let mapping = mappings.first(where: { row in installed.contains { $0.id == row.sourceID } }) else {
            return nil
        }
        return CatalogMatch(
            sourceID: mapping.sourceID,
            sourceName: media.sourceName(id: mapping.sourceID),
            url: mapping.url,
            title: catalog.title,
            cover: catalog.cover,
            verified: false,
            score: nil
        )
    }

    /// The saved match, else a fresh search of every anime source; nil when none has it.
    func match(_ catalog: CatalogMedia) async -> CatalogMatch? {
        if let stored = await stored(catalog) {
            return stored
        }
        guard let found = await CatalogMatchScoring.findBest(catalog, sources: animeSources()) else { return nil }
        await remember(catalog, sourceID: found.sourceID, url: found.url, manual: false)
        return found
    }

    /// Every anime source's strict match (the saved pick first), for the AniList-backed title page, which lists the
    /// streams of all of them. Nothing is remembered.
    func matchAll(_ catalog: CatalogMedia) async -> [CatalogMatch] {
        let saved = await stored(catalog)
        let sources = await animeSources().filter { $0.id != saved?.sourceID }
        let found = await withTaskGroup(of: CatalogMatch?.self) { group in
            for source in sources {
                group.addTask { await CatalogMatchScoring.bestOn(catalog, source: source)?.0 }
            }
            var all: [CatalogMatch] = []
            for await match in group {
                if let match {
                    all.append(match)
                }
            }
            return all.sorted { $0.sourceName < $1.sourceName }
        }
        return (saved.map { [$0] } ?? []) + found
    }

    /// One source's strict match, searched fresh; nil when it doesn't have the title.
    func matchOn(_ catalog: CatalogMedia, sourceID: Int64) async -> CatalogMatch? {
        guard let source = await animeSources().first(where: { $0.id == sourceID }) else { return nil }
        return await CatalogMatchScoring.bestOn(catalog, source: source)?.0
    }

    /// "Change": the user's pick wins over every earlier match for this title.
    func choose(_ catalog: CatalogMedia, sourceID: Int64, url: String) async {
        await remember(catalog, sourceID: sourceID, url: url, manual: true)
    }

    /// Search results for the manual sheet, per source, best-scoring first.
    func searchAll(_ catalog: CatalogMedia, query: String) async -> [(
        source: MediaHub.SourceSummary,
        items: [MediaItem]
    )] {
        let sources = media.sources(for: .anime)
        var hosts: [(MediaHub.SourceSummary, MediaSourceHost)] = []
        for source in sources {
            if let host = await media.host(for: source.id) {
                hosts.append((source, host))
            }
        }
        let results = await withTaskGroup(of: (Int64, [MediaItem]).self) { group in
            for (source, host) in hosts {
                group.addTask { await (source.id, (try? host.search(query: query, page: 1)) ?? []) }
            }
            var found: [Int64: [MediaItem]] = [:]
            for await (id, items) in group {
                found[id] = items.sorted { CatalogMatchScoring.score(catalog, $0) > CatalogMatchScoring.score(
                    catalog,
                    $1
                ) }
            }
            return found
        }
        return sources.compactMap { source in
            guard let items = results[source.id], !items.isEmpty else { return nil }
            return (source, items)
        }
    }

    func animeSources() async -> [any MatchableSource] {
        await media.start()
        var result: [any MatchableSource] = []
        for source in media.sources(for: .anime) {
            if let host = await media.host(for: source.id) {
                result.append(HostSource(id: source.id, name: source.name, host: host))
            }
        }
        return result
    }

    private func remember(_ catalog: CatalogMedia, sourceID: Int64, url: String, manual: Bool) async {
        let mapping = MediaMappingRecord(
            catalogProvider: Self.provider,
            catalogID: String(catalog.id),
            sourceID: sourceID,
            url: url,
            manual: manual,
            updatedAt: .now
        )
        try? await database.saveMediaMapping(mapping)
    }
}
