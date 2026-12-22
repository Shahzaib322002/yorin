import Foundation

/// The library kind a Stremio title becomes.
public enum StremioKind: String, Sendable, Hashable, Codable {
    case tv
    case movie
}

/// A library episode built from a meta. `url` is `type/videoId`.
public struct StremioEpisode: Sendable, Hashable, Codable {
    public var url: String
    public var number: Double
    /// Nil for a movie.
    public var season: Int?
    public var title: String?
    public var thumbnail: String?
    public var overview: String?
    public var releasedMs: Int64?
    public var rating: Double?

    public init(
        url: String,
        number: Double,
        season: Int? = nil,
        title: String? = nil,
        thumbnail: String? = nil,
        overview: String? = nil,
        releasedMs: Int64? = nil,
        rating: Double? = nil
    ) {
        self.url = url
        self.number = number
        self.season = season
        self.title = title
        self.thumbnail = thumbnail
        self.overview = overview
        self.releasedMs = releasedMs
        self.rating = rating
    }

    /// The video id to ask stream and subtitle add-ons for.
    public var ref: StremioRef? {
        StremioRef.parse(url)
    }
}

/// How Stremio titles become library entries: url `type/id`, kind tv or movie, episodes `type/videoId`. Specials
/// (season 0) are left out, as the show page has no place for them yet.
public enum StremioLibrary {
    /// `md5("stremio/all/1")` is the source id; this is the key it is made from.
    public static let sourceKey = "stremio/all/1"

    public static func entryURL(type: String, id: String) -> String {
        StremioRef(type: type, id: id).url
    }

    public static func entryURL(_ meta: StremioMeta) -> String {
        entryURL(type: meta.type, id: meta.id)
    }

    /// `movie` → movie; `series` (and anything else) → tv.
    public static func kind(forType type: String) -> StremioKind {
        type == "movie" ? .movie : .tv
    }

    /// Series: every non-special video in (season, episode, release) order. Movies: one episode
    /// `movie/<defaultVideoId or id>`, number 1, no season.
    public static func episodes(_ meta: StremioMeta) -> [StremioEpisode] {
        if meta.isMovie || meta.videos.isEmpty {
            let videoId = meta.movieVideoId
            let video = meta.videos.first { $0.id == videoId }
            return [
                StremioEpisode(
                    url: StremioRef(type: meta.type, id: videoId).url,
                    number: 1,
                    season: nil,
                    title: meta.name,
                    thumbnail: video?.thumbnail ?? meta.background,
                    overview: meta.description,
                    releasedMs: video?.releasedMs ?? StremioJSON.dateMs(meta.released)
                ),
            ]
        }
        let sorted = meta.videos.filter { ($0.season ?? 1) > 0 }.sorted { lhs, rhs in
            let left = (lhs.season ?? 1, lhs.episode ?? Int.max, lhs.releasedMs ?? 0)
            let right = (rhs.season ?? 1, rhs.episode ?? Int.max, rhs.releasedMs ?? 0)
            return left < right
        }
        return sorted.enumerated().map { index, video in
            StremioEpisode(
                url: StremioRef(type: meta.type, id: video.id).url,
                number: Double(video.episode ?? (index + 1)),
                season: video.season ?? 1,
                title: video.title,
                thumbnail: video.thumbnail,
                overview: video.overview,
                releasedMs: video.releasedMs,
                rating: video.rating
            )
        }
    }

    /// The IMDb id in an entry or episode url (`series/tt0944947` → tt0944947, `series/tt1:1:2` → tt1); nil else.
    public static func imdbID(fromURL url: String) -> String? {
        guard let ref = StremioRef.parse(url) else { return nil }
        let head = ref.id.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ref.id
        return StremioParser.isIMDbID(head) ? head : nil
    }

    /// The ref other add-ons and plugins are asked with when the title's own id is not one they know (a CloudStream
    /// engine's `cs3:<extension>:<url>`): `series/tt…:S:E` or `movie/tt…` from the IMDb id the meta gave. The season
    /// and episode are the id's trailing two numbers, else `season` and `number`. Nil when the id is already an IMDb
    /// or Kitsu one, or there is no IMDb id.
    public static func imdbRef(for ref: StremioRef, imdb: String?, season: Int?, number: Double) -> StremioRef? {
        guard let imdb, StremioParser.isIMDbID(imdb), !ref.id.hasPrefix("kitsu:") else { return nil }
        let head = ref.id.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ref.id
        guard !StremioParser.isIMDbID(head) else { return nil }
        guard ref.type != "movie" else { return StremioRef(type: "movie", id: imdb) }
        let parts = ref.id.split(separator: ":")
        let tail = parts.suffix(2).compactMap { Int($0) }
        let (s, e) = parts.count >= 3 && tail.count == 2 ? (tail[0], tail[1]) : (
            max(1, season ?? 1),
            max(1, Int(number))
        )
        return StremioRef(type: ref.type, id: "\(imdb):\(s):\(e)")
    }

    /// True for an id only a CloudStream engine knows (`cs3:…`): not an IMDb (`tt…`) or Kitsu id.
    public static func hasEngineOnlyID(_ ref: StremioRef) -> Bool {
        let head = ref.id.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ref.id
        return !StremioParser.isIMDbID(head) && !ref.id.hasPrefix("kitsu:")
    }

    /// A title's ids from Cinemeta's search (`AnimeStremio.cinemetaSearchURL`), for a CloudStream engine title whose
    /// meta gave neither `imdb_id` nor `moviedb_id`. Accepted only when the result has the same type, a year within
    /// one of `year` (a year is required) and a name equal after `normalizedTitle`; nil otherwise.
    public static func cinemetaMatch(
        searchJSON data: Data,
        name: String,
        year: Int?,
        movie: Bool
    ) -> (imdb: String, tmdb: Int?)? {
        guard let year, let wanted = Optional(normalizedTitle(name)), !wanted.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let metas = root["metas"] as? [[String: Any]] else { return nil }
        for meta in metas {
            if let type = meta["type"] as? String, (type == "movie") != movie {
                continue
            }
            guard let title = meta["name"] as? String, normalizedTitle(title) == wanted else { continue }
            let released = (meta["releaseInfo"] as? String) ?? (meta["year"] as? String) ?? ""
            guard let found = StremioJSON.year(released), abs(found - year) <= 1 else { continue }
            let id = (meta["imdb_id"] as? String) ?? (meta["id"] as? String)
            guard let id, StremioParser.isIMDbID(id) else { continue }
            return (id, (meta["moviedb_id"] as? NSNumber)?.intValue)
        }
        return nil
    }

    /// A title for comparing: case, accents, "&" vs "and", punctuation and a leading "the" ignored.
    public static func normalizedTitle(_ title: String) -> String {
        let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "&", with: " and ")
        var words = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if words.count > 1, words.first == "the" {
            words.removeFirst()
        }
        return words.joined(separator: " ")
    }

    /// Share and "Open on web": the IMDb page when there is an IMDb id, else Stremio Web's page for the title.
    public static func webURL(entryURL url: String, imdbID: String? = nil) -> String {
        if let imdb = imdbID ?? Self.imdbID(fromURL: url) {
            return "https://www.imdb.com/title/\(imdb)/"
        }
        let ref = StremioRef.parse(url)
        return "https://web.stremio.com/#/detail/\(ref?.type ?? "")/\(StremioRoutes.encode(ref?.id ?? ""))"
    }

    /// The external ids an entry gets: `imdb`, `tmdb` (Cinemeta's moviedb_id) and `stremio:<type>` → id.
    public static func externalIDs(_ meta: StremioMeta) -> [(key: String, value: String)] {
        var ids: [(key: String, value: String)] = []
        if let imdb = meta.imdbID {
            ids.append(("imdb", imdb))
        }
        if let tmdb = meta.tmdbID {
            ids.append(("tmdb", String(tmdb)))
        }
        ids.append(("stremio:\(meta.type)", meta.id))
        return ids
    }
}
