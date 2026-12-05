import Foundation

/// Whether a Stremio (Cinemeta) title is anime (`docs/stremio-anime-detect.md`; desktop `anime_detect.rs` and
/// Android `AnimeDetect` are the same, checked against `contracts/fixtures/anime-detect`).
///
/// Three pure steps: `beforeLookup` (the genre gate, no network), `afterAniZip` (ani.zip's answer for the IMDb id,
/// then the country gate) and `afterAniList` (an AniList title search scored with `AnimeMatch`).
public enum AnimeDetect {
    /// What the Stremio meta says about the title.
    public struct Title: Hashable, Sendable {
        public var imdbID: String
        public var isMovie: Bool
        public var name: String
        public var year: Int?
        public var genres: [String]
        /// Cinemeta's `country`: "Japan", "Japan, United States"; nil when unknown.
        public var country: String?

        public init(imdbID: String, isMovie: Bool, name: String, year: Int?, genres: [String], country: String?) {
            self.imdbID = imdbID
            self.isMovie = isMovie
            self.name = name
            self.year = year
            self.genres = genres
            self.country = country
        }
    }

    /// An AniList search result (`Media`).
    public struct Candidate: Hashable, Sendable {
        public var id: Int
        public var malID: Int?
        public var format: String?
        public var country: String?
        public var year: Int?
        public var episodes: Int?
        public var romaji: String?
        public var english: String?
        public var native: String?
        public var synonyms: [String]

        public init(
            id: Int,
            malID: Int? = nil,
            format: String? = nil,
            country: String? = nil,
            year: Int? = nil,
            episodes: Int? = nil,
            romaji: String? = nil,
            english: String? = nil,
            native: String? = nil,
            synonyms: [String] = []
        ) {
            self.id = id
            self.malID = malID
            self.format = format
            self.country = country
            self.year = year
            self.episodes = episodes
            self.romaji = romaji
            self.english = english
            self.native = native
            self.synonyms = synonyms
        }
    }

    public enum Via: String, Codable, Sendable {
        case anizip
        case anilist
    }

    public struct IDs: Hashable, Codable, Sendable {
        public var anilistID: Int
        public var malID: Int?
        public var kitsuID: Int?
        public var via: Via
        /// The AniList title score (100 for an ani.zip hit).
        public var score: Int

        public init(anilistID: Int, malID: Int?, kitsuID: Int?, via: Via, score: Int) {
            self.anilistID = anilistID
            self.malID = malID
            self.kitsuID = kitsuID
            self.via = via
            self.score = score
        }
    }

    public enum Detection: Hashable, Sendable {
        case anime(IDs)
        case notAnime
        /// A lookup failed before anything was certain: not cached, asked again next time.
        case unknown

        public var ids: IDs? {
            if case let .anime(ids) = self { ids } else { nil }
        }

        /// How long it is trusted; nil = never cached.
        public var cacheDays: Int? {
            switch self {
            case .anime: 30
            case .notAnime: 1
            case .unknown: nil
            }
        }
    }

    /// One lookup's outcome.
    public enum Answer<Value> {
        case found(Value)
        /// ani.zip 404 (it doesn't know the IMDb id).
        case notFound
        case failed
    }

    private static let animationGenres: Set<String> = ["animation", "anime"]
    private static let animeCountries: Set<String> = ["japan", "china", "korea", "south korea", "taiwan", "hong kong"]
    private static let anilistCountries: Set<String> = ["JP", "CN", "KR", "TW"]

    /// The AniList search query (variable `search`).
    public static let anilistQuery = "query ($search: String) { Page(perPage: 8) { media(search: $search, type: ANIME) { "
        + "id idMal format countryOfOrigin seasonYear startDate { year } episodes title { romaji english native } "
        + "synonyms } } }"

    /// Step 1, no network: a title whose genres are known and include no animation genre is not anime.
    public static func beforeLookup(_ title: Title) -> Detection? {
        guard title.imdbID.hasPrefix("tt") else { return .notAnime }
        let known = title.genres.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        if !known.isEmpty, !known.contains(where: animationGenres.contains) {
            return .notAnime
        }
        return nil
    }

    /// ani.zip's ids from a `mappings?imdb_id=` body (an AniList id is required).
    public static func aniZipIDs(_ body: [String: Any]) -> IDs? {
        guard let mappings = body["mappings"] as? [String: Any] else { return nil }
        func int(_ key: String) -> Int? {
            let value: Int? = if let number = mappings[key] as? NSNumber {
                number.intValue
            } else if let text = mappings[key] as? String {
                Int(text.trimmingCharacters(in: .whitespaces))
            } else {
                nil
            }
            return value.flatMap { $0 > 0 ? $0 : nil }
        }
        guard let anilist = int("anilist_id") else { return nil }
        return IDs(anilistID: anilist, malID: int("mal_id"), kitsuID: int("kitsu_id"), via: .anizip, score: 100)
    }

    /// Cinemeta's country, when known, names a country anime comes from.
    public static func countryAllows(_ title: Title) -> Bool {
        guard let country = title.country?.trimmingCharacters(in: .whitespaces), !country.isEmpty else { return true }
        return country.split(whereSeparator: { ",/;".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .contains(where: animeCountries.contains)
    }

    /// Step 2: ani.zip knows the IMDb id → anime. Nil = ask AniList, unless the country rules it out.
    public static func afterAniZip(_ title: Title, _ answer: Answer<[String: Any]>) -> Detection? {
        if case let .found(body) = answer, let ids = aniZipIDs(body) {
            return .anime(ids)
        }
        return countryAllows(title) ? nil : .notAnime
    }

    /// The AniList format fits the Stremio type. A series: TV, TV_SHORT or ONA (web series like Overgeared are ONA),
    /// or an OVA with more than one episode. A movie: MOVIE, or a one-episode ONA, OVA or special Cinemeta lists as a
    /// movie. An unknown episode count doesn't rule a candidate out; an unknown format fits both.
    public static func formatFits(isMovie: Bool, format: String?, episodes: Int?) -> Bool {
        guard let format = format?.uppercased() else { return true }
        let one = episodes.map { $0 <= 1 } ?? true
        let many = episodes.map { $0 > 1 } ?? true
        if isMovie {
            return format == "MOVIE" || (["ONA", "OVA", "SPECIAL"].contains(format) && one)
        }
        return ["TV", "TV_SHORT", "ONA"].contains(format) || (format == "OVA" && many)
    }

    /// The anime matcher with the candidate as the identity and the Stremio name, year and type as the result.
    public static func score(_ title: Title, _ candidate: Candidate) -> Int {
        let identity = AnimeMatch.Identity(
            anilistID: candidate.id,
            malID: candidate.malID,
            romaji: candidate.romaji,
            english: candidate.english,
            native: candidate.native,
            synonyms: candidate.synonyms,
            year: candidate.year,
            format: candidate.format
        )
        return AnimeMatch.score(identity, AnimeMatch.Candidate(
            url: "",
            title: title.name,
            year: title.year.map(String.init),
            type: title.isMovie ? "Movie" : "TV"
        ))
    }

    /// The best accepted candidate (score at least `AnimeMatch.accept`, a fitting format, an anime country of
    /// origin); ties keep AniList's order.
    public static func pick(_ title: Title, _ candidates: [Candidate]) -> (candidate: Candidate, score: Int)? {
        var best: (candidate: Candidate, score: Int)?
        for candidate in candidates {
            guard formatFits(isMovie: title.isMovie, format: candidate.format, episodes: candidate.episodes),
                  let country = candidate.country?.uppercased(), anilistCountries.contains(country) else { continue }
            let value = score(title, candidate)
            if value >= AnimeMatch.accept, value > (best?.score ?? Int.min) {
                best = (candidate, value)
            }
        }
        return best
    }

    /// Step 3: AniList's search answer. `aniZipFailed`: ani.zip couldn't be asked, so "no match" stays unknown.
    public static func afterAniList(_ title: Title, aniZipFailed: Bool, _ answer: Answer<[Candidate]>) -> Detection {
        let list: [Candidate]
        switch answer {
        case let .found(found): list = found
        case .notFound: list = []
        case .failed: return .unknown
        }
        if let (candidate, value) = pick(title, list) {
            return .anime(IDs(anilistID: candidate.id, malID: candidate.malID, kitsuID: nil, via: .anilist,
                              score: value))
        }
        return aniZipFailed ? .unknown : .notAnime
    }

    /// AniList `Media` JSON as a candidate.
    public static func candidate(_ json: [String: Any]) -> Candidate? {
        guard let id = (json["id"] as? NSNumber)?.intValue else { return nil }
        func text(_ value: Any?) -> String? {
            (value as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        let title = json["title"] as? [String: Any] ?? [:]
        let start = json["startDate"] as? [String: Any] ?? [:]
        return Candidate(
            id: id,
            malID: (json["idMal"] as? NSNumber)?.intValue,
            format: text(json["format"]),
            country: text(json["countryOfOrigin"]),
            year: (start["year"] as? NSNumber)?.intValue ?? (json["seasonYear"] as? NSNumber)?.intValue,
            episodes: (json["episodes"] as? NSNumber)?.intValue,
            romaji: text(title["romaji"]),
            english: text(title["english"]),
            native: text(title["native"]),
            synonyms: (json["synonyms"] as? [Any] ?? []).compactMap(text)
        )
    }

    /// The year Cinemeta gives (`"2026–"`, `"2013–2023"`, `"2016"`).
    public static func year(_ raw: String?) -> Int? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), raw.count >= 4 else { return nil }
        let head = raw.prefix(4)
        guard head.allSatisfy(\.isASCII), head.allSatisfy(\.isNumber) else { return nil }
        return Int(head)
    }
}
