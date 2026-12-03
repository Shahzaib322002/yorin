import Foundation

/// The Details tab's content, worked out from AniList / Cinemeta and the source. Every row only when known.
struct ShowDetails: Hashable {
    struct Row: Hashable, Identifiable {
        let label: String
        let value: String

        var id: String {
            label
        }
    }

    /// What the source itself says, used when AniList has nothing.
    struct SourceFacts: Hashable {
        var name: String?
        var status: String?
        var studios: [String] = []
        var type: String?
        var genres: [String] = []
    }

    var rows: [Row] = []
    var genres: [String] = []
    var tags: [String] = []
    var alsoKnownAs: [String] = []
    var links: [ShowLink] = []

    var isEmpty: Bool {
        rows.isEmpty && genres.isEmpty && tags.isEmpty && alsoKnownAs.isEmpty && links.isEmpty
    }

    init(info: ShowInfo?, source: SourceFacts) {
        if let meta = info?.cinemeta, info?.anilist == nil {
            rows = Self.movieRows(meta, tmdb: info?.tmdb, source: source)
            genres = meta.genres.isEmpty ? source.genres : meta.genres
            links = [ShowLink(site: "IMDb", url: "https://www.imdb.com/title/\(meta.imdbID)/")]
            if let tmdb = info?.tmdb {
                links.append(ShowLink(site: "TMDB", url: tmdb.webURL))
            }
            return
        }
        guard let show = info?.anilist else {
            rows = Self.sourceRows(source)
            genres = source.genres
            return
        }
        rows = Self.animeRows(show, source: source)
        genres = show.genres.isEmpty ? source.genres : show.genres
        tags = Array(show.tags.filter { !$0.spoiler && $0.rank >= 50 }.prefix(12).map(\.name))
        var names: [String] = []
        for name in [show.englishTitle].compactMap(\.self) + show.synonyms
            where !names.contains(name) && name != show.title {
            names.append(name)
        }
        alsoKnownAs = names
        var links = [ShowLink(site: "AniList", url: show.webURL)]
        if let mal = show.malID {
            links.append(ShowLink(site: "MyAnimeList", url: "https://myanimelist.net/anime/\(mal)"))
        }
        if let imdb = info?.cinemeta?.imdbID {
            links.append(ShowLink(site: "IMDb", url: "https://www.imdb.com/title/\(imdb)/"))
        }
        for link in show.links where !links.contains(where: { $0.url == link.url }) {
            links.append(link)
        }
        self.links = links
    }

    static func animeRows(_ show: AniListShow, source: SourceFacts) -> [Row] {
        let human = AniListShowClient.humanize
        let season = show.season.flatMap(human).map { name in show.seasonYear.map { "\(name) \($0)" } ?? name }
        let aired: String? = show.startDate.map { start in
            guard let end = show.endDate, end != start else { return start.text }
            return "\(start.text) – \(end.text)"
        }
        let studios = show.studios.isEmpty ? source.studios : show.studios
        let pairs: [(String, String?)] = [
            ("Watching on", source.name),
            ("Format", human(show.format) ?? source.type),
            ("Episodes", show.episodes.map(String.init)),
            ("Episode length", show.durationMinutes.map { "\($0) min" }),
            ("Status", human(show.status) ?? source.status),
            ("Season", season),
            ("Aired", aired),
            ("Studios", studios.isEmpty ? nil : studios.joined(separator: ", ")),
            ("Source", human(show.source)),
            ("Average score", show.averageScore.map { "\($0)%" }),
            ("Mean score", show.meanScore.map { "\($0)%" }),
            ("Native title", show.nativeTitle),
        ]
        return rows(pairs)
    }

    static func movieRows(_ meta: CinemetaMeta, tmdb: TMDBDetails? = nil, source: SourceFacts) -> [Row] {
        rows([
            ("Watching on", source.name),
            ("Released", meta.releaseInfo),
            ("Runtime", meta.runtime ?? tmdb?.runtimeMinutes.flatMap(ShowFacts.hoursAndMinutes)),
            ("Certification", tmdb?.certification),
            ("Network", tmdb?.networks.isEmpty == false ? tmdb?.networks.joined(separator: ", ") : nil),
            ("Director", meta.directors.isEmpty ? nil : meta.directors.joined(separator: ", ")),
            ("Writers", meta.writers.isEmpty ? nil : meta.writers.joined(separator: ", ")),
            ("Country", meta.country),
            ("IMDb rating", meta.imdbRating.map { String(format: "%.1f", $0) }),
            ("TMDB rating", tmdb?.rating.map { String(format: "%.1f", $0) }),
            ("Awards", meta.awards),
        ])
    }

    static func sourceRows(_ source: SourceFacts) -> [Row] {
        rows([
            ("Watching on", source.name),
            ("Format", source.type),
            ("Status", source.status),
            ("Studios", source.studios.isEmpty ? nil : source.studios.joined(separator: ", ")),
        ])
    }

    private static func rows(_ pairs: [(String, String?)]) -> [Row] {
        pairs.compactMap { label, value in
            guard let value, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return Row(label: label, value: value)
        }
    }
}
