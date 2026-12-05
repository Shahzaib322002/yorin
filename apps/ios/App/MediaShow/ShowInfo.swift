import Foundation
import MediaCore
import MediaRuntime

/// Everything the show page knows beyond the source: AniList for anime, Cinemeta for Movies & TV.
struct ShowInfo: Hashable, Sendable {
    var anilist: AniListShow?
    var cinemeta: CinemetaMeta?
    /// TMDB's details for a movie or show, with a read token.
    var tmdb: TMDBDetails?
    /// ani.zip's episode extras by entry episode number.
    var episodeExtras: [Int: EpisodeExtra] = [:]

    /// The series rating out of 10 and where it came from.
    var rating: (value: Double, source: String)? {
        if let value = anilist?.rating {
            return (value, "AniList")
        }
        if let value = cinemeta?.imdbRating {
            return (value, "IMDb")
        }
        return tmdb?.rating.map { ($0, "TMDB") }
    }

    /// Every rating the movie page shows as pills: IMDb (Cinemeta), TMDB (20+ votes), AniList for anime films.
    var ratings: [(value: Double, source: String)] {
        var result: [(value: Double, source: String)] = []
        if let value = anilist?.rating {
            result.append((value, "AniList"))
        }
        if let value = cinemeta?.imdbRating {
            result.append((value, "IMDb"))
        }
        if let value = tmdb?.rating {
            result.append((value, "TMDB"))
        }
        return result
    }

    /// Anime relations in story order.
    var relations: [ShowRelation] {
        AniListShowClient.watchable(anilist?.relations ?? [])
    }
}

/// Looks show info up once per title and app run; failures come back empty so the page simply shows less.
@MainActor
enum ShowInfoStore {
    private static var cache: [String: ShowInfo] = [:]

    static func anime(anilistID: Int64?, malID: Int64?, title: String?) async -> ShowInfo {
        let key = "a:\(anilistID ?? 0):\(malID ?? 0):\(title ?? "")"
        if let hit = cache[key] {
            return hit
        }
        let show = await AniListShowClient.fetch(anilistID: anilistID, malID: malID, title: title)
        var ids: [String: String] = [:]
        if let id = show?.id ?? anilistID {
            ids["anilist"] = String(id)
        }
        if let id = show?.malID ?? malID {
            ids["mal"] = String(id)
        }
        let extras = await AniZipClient.shared.mappings(for: ids)?.extras ?? [:]
        let info = ShowInfo(anilist: show, episodeExtras: extras)
        if show != nil {
            remember(key, info)
        }
        return info
    }

    static func tv(imdbID: String, movie: Bool) async -> ShowInfo {
        let key = "c:\(imdbID):\(movie)"
        if let hit = cache[key] {
            return hit
        }
        let meta = await CinemetaMeta.fetch(imdbID: imdbID, movie: movie)
        let info = await withTMDB(ShowInfo(cinemeta: meta), imdbID: imdbID, movie: movie)
        if meta != nil {
            remember(key, info)
        }
        return info
    }

    /// The info for a Stremio title whose meta the page already has.
    static func tv(meta: CinemetaMeta, movie: Bool) async -> ShowInfo {
        let key = "c:\(meta.imdbID):\(movie)"
        if let hit = cache[key], hit.cinemeta == meta {
            return hit
        }
        let info = await withTMDB(ShowInfo(cinemeta: meta), imdbID: meta.imdbID, movie: movie)
        remember(key, info)
        return info
    }

    /// Adds TMDB's details (by `moviedb_id`, else `/find`) and fills episode ratings Cinemeta lacks from TMDB.
    private static func withTMDB(_ info: ShowInfo, imdbID: String, movie: Bool) async -> ShowInfo {
        guard TMDBClient.isAvailable else { return info }
        var info = info
        let id: Int? = if let known = info.cinemeta?.tmdbID {
            known
        } else if imdbID.hasPrefix("tt") {
            await TMDBClient.find(imdbID: imdbID, isTV: !movie)
        } else {
            nil
        }
        guard let id else { return info }
        info.tmdb = await TMDBClient.details(id: id, isTV: !movie)
        if !movie, var meta = info.cinemeta {
            let seasons = Set(meta.videos.keys.map(\.season)).sorted()
            let missing = meta.videos.isEmpty || meta.videos.values.contains { $0.rating == nil }
            if missing {
                let wanted = seasons.isEmpty ? Array(1 ... max(1, info.tmdb?.seasons ?? 1)) : seasons
                let ratings = await TMDBClient.episodeRatings(id: id, seasons: wanted)
                for (key, rating) in ratings {
                    var extra = meta.videos[key] ?? EpisodeExtra()
                    if extra.rating == nil {
                        extra.rating = rating
                    }
                    meta.videos[key] = extra
                }
                info.cinemeta = meta
            }
        }
        return info
    }

    private static func remember(_ key: String, _ info: ShowInfo) {
        if cache.count > 40 {
            cache.removeAll()
        }
        cache[key] = info
    }
}

/// Finds a related AniList entry on the installed anime sources by its titles.
enum RelationFinder {
    struct Match: Hashable {
        let sourceID: Int64
        let item: MediaItem
    }

    static let searchTimeout: Duration = .seconds(12)

    /// The best strong title match across sources, preferring `preferredSourceID`; nil when none is strong.
    @MainActor
    static func find(_ relation: ShowRelation, preferredSourceID: Int64?, media: MediaHub) async -> Match? {
        await media.start()
        var hosts: [(Int64, MediaSourceHost)] = []
        for source in media.sources(for: .anime) {
            if let host = await media.host(for: source.id) {
                hosts.append((source.id, host))
            }
        }
        let query = relation.title
        let candidates = await withTaskGroup(of: [Match].self) { group in
            for (id, host) in hosts {
                group.addTask {
                    let items = await search(host, query: query)
                    return items.prefix(10).map { Match(sourceID: id, item: $0) }
                }
            }
            var all: [Match] = []
            for await matches in group {
                all += matches
            }
            return all
        }
        return best(relation, candidates: candidates, preferredSourceID: preferredSourceID)
    }

    /// One source's results, or none after 12 s.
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

    static func best(_ relation: ShowRelation, candidates: [Match], preferredSourceID: Int64?) -> Match? {
        let ours = [relation.altTitle].compactMap(\.self)
        let scored = candidates.compactMap { candidate -> (Match, Int)? in
            if let wanted = relation.year, let year = candidate.item.year.flatMap({ Int($0.prefix(4)) }),
               abs(year - wanted) > 1 {
                return nil
            }
            let score = TitleSimilarity.score(
                title: relation.title,
                alternatives: ours,
                remoteTitle: candidate.item.title,
                remoteAlternatives: [candidate.item.englishTitle].compactMap(\.self)
            )
            return score >= TitleSimilarity.strongThreshold ? (candidate, score) : nil
        }
        return scored.max { lhs, rhs in
            if lhs.1 != rhs.1 {
                return lhs.1 < rhs.1
            }
            return lhs.0.sourceID != preferredSourceID && rhs.0.sourceID == preferredSourceID
        }?.0
    }
}
