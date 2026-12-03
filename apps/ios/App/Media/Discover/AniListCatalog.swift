import Foundation

/// One AniList anime as Discover, Schedule and the matcher see it.
struct CatalogMedia: Codable, Hashable, Sendable, Identifiable {
    var id: Int
    var idMal: Int?
    var romaji: String?
    var english: String?
    var native: String?
    var userPreferred: String?
    var synonyms: [String] = []
    var format: String?
    var status: String?
    var episodes: Int?
    var season: String?
    var seasonYear: Int?
    var year: Int?
    var averageScore: Int?
    var popularity: Int?
    var genres: [String] = []
    var isAdult = false
    var cover: String?
    var color: String?
    var banner: String?
    var description: String?
    var nextEpisode: Int?
    var nextAiringAt: Date?

    var title: String {
        [userPreferred, romaji, english, native].compactMap(\.self).first { !$0.isEmpty } ?? ""
    }

    /// The English title when it reads differently from `title`.
    var subtitle: String? {
        guard let english, !english.isEmpty, english.caseInsensitiveCompare(title) != .orderedSame else { return nil }
        return english
    }

    /// Every title worth matching against, main first.
    var titles: [String] {
        var seen: Set<String> = []
        return ([romaji, english, userPreferred].compactMap(\.self) + synonyms)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// The year it started, or the season's year.
    var startYear: Int? {
        year ?? seasonYear
    }

    var formatLabel: String? {
        format.map(CatalogFormat.label)
    }

    var scoreLabel: String? {
        averageScore.map { "★ \($0)%" }
    }

    /// "Fall 2023", or the year alone.
    var seasonLabel: String? {
        if let season = season.flatMap(CatalogSeason.init(rawValue:)), let year = seasonYear ?? year {
            return "\(season.title) \(year)"
        }
        return startYear.map(String.init)
    }

    /// A poster's caption: at most two facts, format and score, or format and year.
    var posterCaption: String? {
        let facts = [formatLabel, scoreLabel ?? startYear.map(String.init)].compactMap(\.self)
        return facts.isEmpty ? nil : facts.joined(separator: " · ")
    }

    /// "TV · Fall 2023 · 28 eps · ★ 91%" (the info page) or with the year alone (search's Top match).
    func factsLine(withSeason: Bool = true) -> String {
        [
            formatLabel,
            withSeason ? seasonLabel : startYear.map(String.init),
            episodes.map { "\($0) eps" },
            scoreLabel,
        ].compactMap(\.self).joined(separator: " · ")
    }
}

/// One episode in AniList's `airingSchedule`.
struct AiringEntry: Codable, Hashable, Sendable, Identifiable {
    var id: Int
    var episode: Int
    var airingAt: Date
    var media: CatalogMedia
}

struct CatalogPage: Hashable, Sendable {
    var items: [CatalogMedia]
    var hasNextPage: Bool
}

enum CatalogSort: String, Codable, CaseIterable, Sendable {
    case trending = "TRENDING_DESC"
    case popularity = "POPULARITY_DESC"
    case score = "SCORE_DESC"
    case newest = "START_DATE_DESC"
    case searchMatch = "SEARCH_MATCH"

    var title: String {
        switch self {
        case .trending: "Trending"
        case .popularity: "Popular"
        case .score: "Top rated"
        case .newest: "Newest"
        case .searchMatch: "Best match"
        }
    }

    /// The sorts a See-all grid offers.
    static let browsable: [CatalogSort] = [.popularity, .trending, .score, .newest]
}

enum CatalogSeason: String, Codable, CaseIterable, Sendable {
    case winter = "WINTER"
    case spring = "SPRING"
    case summer = "SUMMER"
    case fall = "FALL"

    var title: String {
        rawValue.prefix(1) + rawValue.dropFirst().lowercased()
    }
}

enum CatalogFormat: String, Codable, CaseIterable, Sendable {
    case tv = "TV"
    case tvShort = "TV_SHORT"
    case movie = "MOVIE"
    case ova = "OVA"
    case ona = "ONA"
    case special = "SPECIAL"

    var title: String {
        Self.label(rawValue)
    }

    static func label(_ raw: String) -> String {
        switch raw {
        case "TV_SHORT": "TV Short"
        case "MOVIE": "Movie"
        case "SPECIAL": "Special"
        case "MUSIC": "Music"
        default: raw
        }
    }
}

/// A browse request: one Discover row or a See-all grid with its filters. Unset fields aren't sent.
struct CatalogQuery: Codable, Hashable, Sendable {
    var sort: CatalogSort = .popularity
    var season: CatalogSeason?
    var year: Int?
    var format: CatalogFormat?
    var genre: String?
    var search: String?
    var adult = false
}

enum AniListQueries {
    static let endpoint = URL(string: "https://graphql.anilist.co/")!

    private static let fields = """
    id idMal title { romaji english native userPreferred } synonyms format status episodes season seasonYear \
    startDate { year } averageScore popularity genres isAdult coverImage { extraLarge large color } \
    bannerImage description(asHtml: false) nextAiringEpisode { episode airingAt }
    """

    private static let browseQuery = """
    query ($page: Int, $perPage: Int, $sort: [MediaSort], $season: MediaSeason, $seasonYear: Int, \
    $format: MediaFormat, $genre: String, $search: String, $isAdult: Boolean) { \
    Page(page: $page, perPage: $perPage) { pageInfo { hasNextPage } \
    media(type: ANIME, sort: $sort, season: $season, seasonYear: $seasonYear, format: $format, \
    genre: $genre, search: $search, isAdult: $isAdult) { \(fields) } } }
    """

    private static let recommendationsQuery = """
    query ($id: Int) { Media(id: $id, type: ANIME) { recommendations(sort: RATING_DESC, perPage: 15) \
    { nodes { mediaRecommendation { \(fields) } } } } }
    """

    private static let scheduleQuery = """
    query ($page: Int, $from: Int, $to: Int) { Page(page: $page, perPage: 50) { pageInfo { hasNextPage } \
    airingSchedules(airingAt_greater: $from, airingAt_lesser: $to, sort: TIME) \
    { id episode airingAt media { \(fields) } } } }
    """

    private static let mediaQuery = "query ($id: Int) { Media(id: $id, type: ANIME) { \(fields) } }"

    static func browse(_ query: CatalogQuery, page: Int, perPage: Int) -> Data {
        var variables: [String: Any] = ["page": page, "perPage": perPage, "sort": [query.sort.rawValue]]
        variables["season"] = query.season?.rawValue
        variables["seasonYear"] = query.year
        variables["format"] = query.format?.rawValue
        variables["genre"] = query.genre
        if let search = query.search, !search.trimmingCharacters(in: .whitespaces).isEmpty {
            variables["search"] = search
        }
        // Unset means both; the adult switch is off unless the user turned it on.
        if !query.adult {
            variables["isAdult"] = false
        }
        return body(browseQuery, variables)
    }

    static func recommendations(id: Int) -> Data {
        body(recommendationsQuery, ["id": id])
    }

    /// Epoch seconds, both exclusive as AniList treats them.
    static func schedule(from: Int, to: Int, page: Int) -> Data {
        body(scheduleQuery, ["page": page, "from": from, "to": to])
    }

    static func media(id: Int) -> Data {
        body(mediaQuery, ["id": id])
    }

    /// Sorted keys, so the same request always hashes to the same cache key.
    private static func body(_ query: String, _ variables: [String: Any]) -> Data {
        (try? JSONSerialization.data(
            withJSONObject: ["query": query, "variables": variables],
            options: [.sortedKeys]
        )) ?? Data()
    }

    /// The AniList season a date falls in: Winter is January to March.
    static func season(of date: Date, calendar: Calendar = .current) -> (CatalogSeason, Int) {
        let parts = calendar.dateComponents([.month, .year], from: date)
        let season: CatalogSeason = switch parts.month ?? 1 {
        case 1 ... 3: .winter
        case 4 ... 6: .spring
        case 7 ... 9: .summer
        default: .fall
        }
        return (season, parts.year ?? 2026)
    }

    /// The genres AniList offers, in the order the chips show them.
    static let genres = [
        "Action", "Adventure", "Comedy", "Drama", "Fantasy", "Romance", "Sci-Fi", "Slice of Life", "Mystery",
        "Supernatural", "Sports", "Psychological", "Thriller", "Horror", "Mecha", "Music", "Mahou Shoujo",
    ]
}

/// Lenient parsing of AniList responses: anything missing or malformed is skipped, never thrown.
enum AniListParser {
    static func page(_ body: Data) -> CatalogPage {
        guard let page = data(body)?["Page"] as? [String: Any]
        else { return CatalogPage(items: [], hasNextPage: false) }
        let items = (page["media"] as? [Any] ?? []).compactMap(media)
        let hasNext = (page["pageInfo"] as? [String: Any])?["hasNextPage"] as? Bool ?? false
        return CatalogPage(items: items, hasNextPage: hasNext)
    }

    static func recommendations(_ body: Data) -> [CatalogMedia] {
        let media = data(body)?["Media"] as? [String: Any]
        let nodes = (media?["recommendations"] as? [String: Any])?["nodes"] as? [Any] ?? []
        return nodes.compactMap { ($0 as? [String: Any])?["mediaRecommendation"].flatMap(Self.media) }
    }

    /// The entries and whether AniList has another page.
    static func schedule(_ body: Data) -> (entries: [AiringEntry], hasNextPage: Bool) {
        guard let page = data(body)?["Page"] as? [String: Any] else { return ([], false) }
        let entries: [AiringEntry] = (page["airingSchedules"] as? [Any] ?? []).compactMap { element in
            guard let item = element as? [String: Any],
                  let media = item["media"].flatMap(Self.media),
                  let id = int(item["id"]), let episode = int(item["episode"]), let at = int(item["airingAt"])
            else { return nil }
            return AiringEntry(
                id: id,
                episode: episode,
                airingAt: Date(timeIntervalSince1970: TimeInterval(at)),
                media: media
            )
        }
        return (entries, (page["pageInfo"] as? [String: Any])?["hasNextPage"] as? Bool ?? false)
    }

    static func single(_ body: Data) -> CatalogMedia? {
        data(body)?["Media"].flatMap(media)
    }

    static func media(_ element: Any) -> CatalogMedia? {
        guard let item = element as? [String: Any], let id = int(item["id"]) else { return nil }
        let title = item["title"] as? [String: Any]
        let cover = item["coverImage"] as? [String: Any]
        let next = item["nextAiringEpisode"] as? [String: Any]
        var media = CatalogMedia(id: id)
        media.idMal = int(item["idMal"])
        media.romaji = string(title?["romaji"])
        media.english = string(title?["english"])
        media.native = string(title?["native"])
        media.userPreferred = string(title?["userPreferred"])
        media.synonyms = (item["synonyms"] as? [Any] ?? []).compactMap(string)
        media.format = string(item["format"])
        media.status = string(item["status"])
        media.episodes = int(item["episodes"])
        media.season = string(item["season"])
        media.seasonYear = int(item["seasonYear"])
        media.year = int((item["startDate"] as? [String: Any])?["year"])
        media.averageScore = int(item["averageScore"])
        media.popularity = int(item["popularity"])
        media.genres = (item["genres"] as? [Any] ?? []).compactMap(string)
        media.isAdult = item["isAdult"] as? Bool ?? false
        media.cover = string(cover?["extraLarge"]) ?? string(cover?["large"])
        media.color = string(cover?["color"])
        media.banner = string(item["bannerImage"])
        media.description = string(item["description"]).map(plainText)
        media.nextEpisode = int(next?["episode"])
        media.nextAiringAt = int(next?["airingAt"]).map { Date(timeIntervalSince1970: TimeInterval($0)) }
        return media
    }

    /// AniList descriptions carry `<br>` and `<i>`; Discover shows plain text.
    static func plainText(_ html: String) -> String {
        var text = html.replacingOccurrences(
            of: "<br\\s*/?>",
            with: "\n",
            options: [.regularExpression, .caseInsensitive]
        )
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, value) in [("&amp;", "&"), ("&quot;", "\""), ("&#039;", "'"), ("&lt;", "<"), ("&gt;", ">")] {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        text = text.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func data(_ body: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["data"] as? [String: Any]
    }

    private static func int(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.intValue
    }

    private static func string(_ value: Any?) -> String? {
        guard let text = value as? String, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return text
    }
}
