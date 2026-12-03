import Foundation
import MangaData
import MediaRuntime

/// A catalog title found on an installed source. `verified` means the source's MAL id agreed with AniList's.
struct CatalogMatch: Hashable, Sendable {
    var sourceID: Int64
    var sourceName: String
    var url: String
    var title: String
    var cover: String?
    var verified: Bool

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

/// Scores a source's search result against an AniList entry: `TitleSimilarity` over all of AniList's titles
/// (romaji, English, synonyms), then the year, season numbers and format. 0–100. Kept identical to Android.
enum CatalogMatchScoring {
    /// A match good enough without a MAL id to confirm it.
    static let accept = 88
    /// Worth a detail call to compare MAL ids.
    static let verifyFloor = 60

    private static let seasonPatterns = [
        #"(?i)\bseason\s*(\d+)\b"#,
        #"(?i)\b(\d+)(?:st|nd|rd|th)\s+season\b"#,
        #"(?i)\bpart\s*(\d+)\b"#,
        #"(?i)\bcour\s*(\d+)\b"#,
        #"(?i)\bs(\d+)\b"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }
    private static let roman = ["II": 2, "III": 3, "IV": 4, "V": 5, "VI": 6]

    /// The season or part number a title names ("Season 2", "2nd Season", "Part 2", a trailing "II").
    static func seasonNumber(_ title: String) -> Int? {
        let range = NSRange(title.startIndex..., in: title)
        for pattern in seasonPatterns {
            if let match = pattern.firstMatch(in: title, range: range),
               let group = Range(match.range(at: 1), in: title) {
                return Int(title[group])
            }
        }
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard let last = trimmed.split(separator: " ").last, trimmed.contains(" ") else { return nil }
        return roman[String(last)]
    }

    static func score(_ media: CatalogMedia, _ item: MediaItem) -> Int {
        let ours = media.titles.isEmpty ? [media.title] : media.titles
        let theirs = [item.title, item.englishTitle].compactMap(\.self).filter { !$0.isEmpty }
        guard let first = ours.first, let remote = theirs.first else { return 0 }
        var score = TitleSimilarity.score(
            title: first,
            alternatives: Array(ours.dropFirst()),
            remoteTitle: remote,
            remoteAlternatives: Array(theirs.dropFirst())
        )
        if let year = media.startYear, let theirYear = item.year.flatMap({ Int($0.prefix(4)) }) {
            switch abs(year - theirYear) {
            case 0: score += 4
            case 1: break
            default: score -= 35
            }
        }
        let ourSeason = ours.lazy.compactMap(seasonNumber).first
        let theirSeason = theirs.lazy.compactMap(seasonNumber).first
        if let ourSeason, let theirSeason, ourSeason != theirSeason {
            score -= 40
        } else if (ourSeason ?? 1) > 1, theirSeason == nil {
            score -= 15
        } else if (theirSeason ?? 1) > 1, ourSeason == nil {
            score -= 15
        }
        if let type = item.type, !type.isEmpty {
            let theirMovie = type.localizedCaseInsensitiveContains("movie")
            if theirMovie != (media.format == "MOVIE") {
                score -= 10
            }
        }
        return min(100, max(0, score))
    }

    /// What to search each source for: romaji, English, then synonyms, without repeats.
    static func queries(_ media: CatalogMedia, max: Int = 3) -> [String] {
        var seen: Set<[String]> = []
        return ([media.romaji, media.english, media.userPreferred].compactMap(\.self) + media.synonyms)
            .filter { text in
                let tokens = TitleSimilarity.tokens(text)
                return !tokens.isEmpty && seen.insert(tokens).inserted
            }
            .prefix(max)
            .map(\.self)
    }

    /// The verdict once the detail page answered: matching MAL ids accept anything worth verifying, different ones
    /// reject even a perfect title, and without ids on both sides only a strong title match counts.
    static func accepts(_ media: CatalogMedia, score: Int, sourceMalID: Int?) -> Bool {
        if let mal = media.idMal, let sourceMalID {
            return mal == sourceMalID && score >= verifyFloor
        }
        return score >= accept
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

    static func bestOn(_ media: CatalogMedia, source: any MatchableSource) async -> (CatalogMatch, Int)? {
        var scored: [(MediaItem, Int)] = []
        for query in queries(media) {
            let results = await (try? source.search(query)) ?? []
            scored += results.prefix(8).map { ($0, score(media, $0)) }
            if scored.contains(where: { $0.1 >= accept }) || Task.isCancelled {
                break
            }
        }
        var urls: Set<String> = []
        let candidates = scored
            .filter { $0.1 >= verifyFloor && urls.insert($0.0.url).inserted }
            .sorted { $0.1 > $1.1 }
            .prefix(2)
        for (item, score) in candidates {
            var malID: Int?
            if media.idMal != nil {
                malID = try? await source.malID(url: item.url)
            }
            if accepts(media, score: score, sourceMalID: malID) {
                let verified = malID != nil && malID == media.idMal
                let match = CatalogMatch(
                    sourceID: source.id,
                    sourceName: source.name,
                    url: item.url,
                    title: item.title,
                    cover: item.cover,
                    verified: verified
                )
                return (match, score)
            }
        }
        return nil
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
            verified: false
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
