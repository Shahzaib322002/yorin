import Foundation
import MediaRuntime

/// What an episode row may show beyond the stored episode. Every field is optional.
struct EpisodeExtra: Hashable, Sendable {
    var airDate: Date?
    var runtimeMinutes: Int?
    /// Out of 10.
    var rating: Double?
    var title: String?
    var image: String?

    var isEmpty: Bool {
        self == EpisodeExtra()
    }

    /// This one's fields, with `other` filling the gaps.
    func orElse(_ other: EpisodeExtra?) -> EpisodeExtra {
        guard let other else { return self }
        return EpisodeExtra(
            airDate: airDate ?? other.airDate,
            runtimeMinutes: runtimeMinutes ?? other.runtimeMinutes,
            rating: rating ?? other.rating,
            title: title ?? other.title,
            image: image ?? other.image
        )
    }
}

enum EpisodeExtras {
    /// ani.zip's `episodes` map by entry episode number; specials (non-numeric keys) are skipped.
    static func fromAniZip(_ data: Data) -> [Int: EpisodeExtra] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let episodes = root["episodes"] as? [String: Any] else { return [:] }
        var result: [Int: EpisodeExtra] = [:]
        for (key, value) in episodes {
            guard let number = Int(key), let item = value as? [String: Any] else { continue }
            let titles = item["title"] as? [String: Any]
            let title = titles?.text("en") ?? titles?.text("x-jat")
            result[number] = EpisodeExtra(
                airDate: parseDate(item.text("airDateUtc") ?? item.text("airDate") ?? item.text("airdate")),
                runtimeMinutes: (item.number("runtime") ?? item.number("length")).map { Int($0) }.flatMap {
                    $0 > 0 ? $0 : nil
                },
                rating: item.number("rating").flatMap { $0 > 0 && $0 <= 10 ? $0 : nil },
                title: title.flatMap { isGeneric($0) ? nil : $0 },
                image: item.text("image")
            )
        }
        return result
    }

    /// The fields a source may put on an episode: `airDate` / `aired` / `releaseDate`, and `rating` / `score`
    /// (0–10, or 0–100 scaled to 10).
    static func fromSource(_ episode: MediaEpisode) -> EpisodeExtra {
        let raw = episode.airDate ?? episode.extra["aired"]?.nonEmptyString ?? episode.extra["releaseDate"]?
            .nonEmptyString
        let score = episode.extra["rating"]?.double ?? episode.extra["score"]?.double
        return EpisodeExtra(
            airDate: parseDate(raw),
            rating: score.map { $0 > 10 ? $0 / 10 : $0 }.flatMap { $0 > 0 ? $0 : nil }
        )
    }

    /// "2023-09-29", "2023-09-29T15:00:00Z" or "2023-09-29T15:00:00+09:00".
    static func parseDate(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        if raw.count <= 10 {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.date(from: raw)
        }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: raw) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: raw)
    }

    /// "Episode 5" says nothing a row doesn't already show.
    static func isGeneric(_ title: String) -> Bool {
        title.trimmingCharacters(in: .whitespaces)
            .range(of: "^(episode|ep\\.?)\\s*\\d+$", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Where an episode's extras come from, besides the episode itself.
    struct Catalogues {
        /// The source's own fields, by episode URL.
        var source: [String: EpisodeExtra] = [:]
        /// ani.zip, by episode number.
        var aniZip: [Int: EpisodeExtra] = [:]
        /// Cinemeta videos, by (season, episode).
        var cinemeta: [CinemetaMeta.Key: EpisodeExtra] = [:]
    }

    /// The extra for one stored episode: the source's own fields first, then ani.zip by number, then Cinemeta by
    /// (season, episode). Only whole episode numbers look up the catalogues.
    static func merged(url: String, number: Double, season: Double, from catalogues: Catalogues) -> EpisodeExtra? {
        let whole = number.rounded() == number && number >= 0 ? Int(number) : nil
        let catalogue = whole.flatMap { episode in
            catalogues.aniZip[episode]
                ?? catalogues.cinemeta[CinemetaMeta.Key(season: max(1, Int(season)), episode: episode)]
        }
        guard let own = catalogues.source[url] else { return catalogue }
        return own.orElse(catalogue)
    }
}

/// The parts of a Cinemeta `meta` the Movies & TV show page uses.
struct CinemetaMeta: Hashable, Sendable {
    struct Key: Hashable, Sendable {
        let season: Int
        let episode: Int
    }

    var imdbID: String
    var cast: [String] = []
    var directors: [String] = []
    var writers: [String] = []
    var genres: [String] = []
    var imdbRating: Double?
    var runtime: String?
    var releaseInfo: String?
    var country: String?
    var awards: String?
    var background: String?
    var name: String?
    var poster: String?
    var description: String?
    /// TMDB's id (`moviedb_id`), for More like this.
    var tmdbID: Int?
    /// YouTube ids of the trailers (`trailerStreams[].ytId`, `trailers[].source`).
    var trailers: [String] = []
    /// Episode extras keyed by (season, episode).
    var videos: [Key: EpisodeExtra] = [:]

    static let baseURL = "https://v3-cinemeta.strem.io"

    /// Cinemeta (Stremio's built-in catalogue): `/meta/{series|movie}/{imdbId}.json`.
    static func fetch(imdbID: String, movie: Bool) async -> CinemetaMeta? {
        guard let url = URL(string: "\(baseURL)/meta/\(movie ? "movie" : "series")/\(imdbID).json"),
              let (data, response) = try? await TrackerHTTP.session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return parse(data)
    }

    static func parse(_ data: Data) -> CinemetaMeta? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let meta = root["meta"] as? [String: Any],
              let id = meta.text("imdb_id") ?? meta.text("id") else { return nil }
        var result = CinemetaMeta(imdbID: id)
        result.cast = list(meta["cast"])
        result.directors = list(meta["director"])
        result.writers = list(meta["writer"])
        let genres = list(meta["genres"])
        result.genres = genres.isEmpty ? list(meta["genre"]) : genres
        result.imdbRating = meta.number("imdbRating").flatMap { $0 > 0 ? $0 : nil }
        result.runtime = meta.text("runtime")
        result.releaseInfo = meta.text("releaseInfo")
        result.country = meta.text("country")
        result.awards = meta.text("awards")
        result.background = meta.text("background")
        result.name = meta.text("name")
        result.poster = meta.text("poster")
        result.description = meta.text("description")
        result.tmdbID = meta.number("moviedb_id").map { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
        var trailers = meta.objects("trailerStreams").compactMap { $0.text("ytId") }
        trailers += meta.objects("trailers").compactMap { trailer in
            trailer.text("type").map { $0.lowercased() == "trailer" } ?? true ? trailer.text("source") : nil
        }
        var seenTrailers = Set<String>()
        result.trailers = trailers.filter { seenTrailers.insert($0).inserted }
        for video in meta.objects("videos") {
            guard let season = video.int("season"), let episode = video.int("episode") ?? video.int("number")
            else { continue }
            result.videos[Key(season: season, episode: episode)] = EpisodeExtra(
                airDate: EpisodeExtras.parseDate(video.text("released") ?? video.text("firstAired")),
                rating: video.number("rating").flatMap { $0 > 0 ? $0 : nil },
                title: video.text("name") ?? video.text("title"),
                image: video.text("thumbnail")
            )
        }
        return result
    }

    /// An IMDb id (`tt…`) a source gave in `imdbId`, `imdb_id`, `imdb` or as the item id.
    static func imdbID(of detail: MediaDetail) -> String? {
        let candidates = [
            detail.extra["imdbId"]?.nonEmptyString,
            detail.extra["imdb_id"]?.nonEmptyString,
            detail.extra["imdb"]?.nonEmptyString,
            detail.item.id,
        ]
        return candidates.compactMap(\.self).first { $0.range(of: "^tt\\d+$", options: .regularExpression) != nil }
    }

    /// An array of names, or one comma-separated string.
    private static func list(_ value: Any?) -> [String] {
        switch value {
        case let array as [Any]:
            array.compactMap { $0 as? String }.filter { !$0.isEmpty }
        case let text as String:
            text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        default:
            []
        }
    }
}
