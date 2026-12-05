import Foundation

/// Matching an anime source's search results to the title AniList identifies (`docs/anime-match.md`; desktop
/// `anime_match.rs` and Android `AnimeMatch` are the same, checked against `contracts/fixtures/anime-match`).
///
/// The score is the catalog matcher's (`TitleSimilarity` over AniList's titles, then the year, season numbers and
/// format) plus the episode rule: a result with more than one episode beyond AniList's count is another show. The
/// pick walks the two best results scoring at least `verifyFloor`: with MAL ids on both sides they must agree (and then
/// it is verified), without them the score must reach `accept`.
public enum AnimeMatch {
    /// A match good enough without a MAL id to confirm it.
    public static let accept = 88
    /// Worth a detail call to compare MAL ids.
    public static let verifyFloor = 60
    /// Results whose MAL id is checked, best first.
    public static let verifyCount = 2
    /// Episodes beyond AniList's count that still count as the same show (a recap or a special).
    public static let episodeSlack = 1
    public static let episodePenalty = 15

    /// The title as AniList knows it.
    public struct Identity: Hashable, Sendable {
        public var anilistID: Int
        public var malID: Int?
        public var romaji: String?
        public var english: String?
        public var native: String?
        public var synonyms: [String]
        public var year: Int?
        /// AniList's format (`TV`, `MOVIE`, `OVA` …).
        public var format: String?
        public var episodes: Int?

        public init(
            anilistID: Int,
            malID: Int? = nil,
            romaji: String? = nil,
            english: String? = nil,
            native: String? = nil,
            synonyms: [String] = [],
            year: Int? = nil,
            format: String? = nil,
            episodes: Int? = nil
        ) {
            self.anilistID = anilistID
            self.malID = malID
            self.romaji = romaji
            self.english = english
            self.native = native
            self.synonyms = synonyms
            self.year = year
            self.format = format
            self.episodes = episodes
        }

        /// Romaji, English, native, then synonyms; trimmed, empty ones and case-insensitive repeats dropped.
        public var titles: [String] {
            var seen: Set<String> = []
            return ([romaji, english, native].compactMap(\.self) + synonyms)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        }

        /// What to search a source for: romaji, English, then synonyms, skipping ones with the same words.
        public func queries(max: Int = 3) -> [String] {
            var seen: Set<[String]> = []
            return ([romaji, english].compactMap(\.self) + synonyms)
                .filter { text in
                    let words = TitleSimilarity.tokens(text)
                    return !words.isEmpty && seen.insert(words).inserted
                }
                .prefix(max)
                .map(\.self)
        }
    }

    /// One search result of a source.
    public struct Candidate: Hashable, Sendable {
        public var url: String
        public var title: String
        public var englishTitle: String?
        /// `"2023"` or `"2023-10-01"`.
        public var year: String?
        /// The source's type text (`TV`, `Movie`).
        public var type: String?
        public var episodes: Int?

        public init(
            url: String,
            title: String,
            englishTitle: String? = nil,
            year: String? = nil,
            type: String? = nil,
            episodes: Int? = nil
        ) {
            self.url = url
            self.title = title
            self.englishTitle = englishTitle
            self.year = year
            self.type = type
            self.episodes = episodes
        }
    }

    /// The result the pick settled on.
    public struct Match: Hashable, Sendable {
        public var url: String
        public var score: Int
        /// The source's MAL id agreed with AniList's.
        public var verified: Bool

        public init(url: String, score: Int, verified: Bool) {
            self.url = url
            self.score = score
            self.verified = verified
        }
    }

    // MARK: Scoring

    private static let seasonPatterns = [
        #"(?i)\bseason\s*(\d+)\b"#,
        #"(?i)\b(\d+)(?:st|nd|rd|th)\s+season\b"#,
        #"(?i)\bpart\s*(\d+)\b"#,
        #"(?i)\bcour\s*(\d+)\b"#,
        #"(?i)\bs(\d+)\b"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }
    private static let roman = ["II": 2, "III": 3, "IV": 4, "V": 5, "VI": 6]

    /// The season or part number a title names ("Season 2", "2nd Season", "Part 2", a trailing "II").
    public static func seasonNumber(_ title: String) -> Int? {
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

    /// The catalog score: our titles (main first) against the result's, then year, season numbers and format.
    public static func titleScore(titles ours: [String], year: Int?, format: String?, _ item: Candidate) -> Int {
        let theirs = [item.title, item.englishTitle].compactMap(\.self).filter { !$0.isEmpty }
        guard let first = ours.first, let remote = theirs.first else { return 0 }
        var score = TitleSimilarity.score(
            title: first,
            alternatives: Array(ours.dropFirst()),
            remoteTitle: remote,
            remoteAlternatives: Array(theirs.dropFirst())
        )
        if let year, let theirYear = item.year.flatMap({ Int($0.prefix(4)) }) {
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
            if theirMovie != (format == "MOVIE") {
                score -= 10
            }
        }
        return min(100, max(0, score))
    }

    /// 0–100: how well `item` is the title AniList identified.
    public static func score(_ identity: Identity, _ item: Candidate) -> Int {
        var score = titleScore(titles: identity.titles, year: identity.year, format: identity.format, item)
        if let ours = identity.episodes, ours > 0, let theirs = item.episodes, theirs > 0,
           theirs > ours + episodeSlack {
            score -= episodePenalty
        }
        return min(100, max(0, score))
    }

    // MARK: Picking

    /// The results with their scores, best first (ties keep the source's order); a repeated URL counts once.
    public static func rank(_ identity: Identity, _ candidates: [Candidate]) -> [(candidate: Candidate, score: Int)] {
        var seen: Set<String> = []
        return candidates
            .filter { seen.insert($0.url).inserted }
            .enumerated()
            .map { (index: $0.offset, candidate: $0.element, score: score(identity, $0.element)) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
            .map { (candidate: $0.candidate, score: $0.score) }
    }

    /// The results worth a MAL-id check (the detail call), best first.
    public static func toVerify(_ ranked: [(candidate: Candidate, score: Int)]) -> [(candidate: Candidate, score: Int)] {
        Array(ranked.filter { $0.score >= verifyFloor }.prefix(verifyCount))
    }

    /// Matching MAL ids accept anything worth verifying, different ones reject even a perfect title, and without ids
    /// on both sides only a strong title match counts.
    public static func accepts(malID: Int?, score: Int, sourceMalID: Int?) -> Bool {
        if let malID, let sourceMalID {
            return malID == sourceMalID && score >= verifyFloor
        }
        return score >= accept
    }

    /// The match among `candidates`; `malID` answers the source's MAL id for a result (asked only for `toVerify`'s
    /// results, and only when AniList has a MAL id).
    public static func pick(
        _ identity: Identity,
        _ candidates: [Candidate],
        malID: (Candidate) async -> Int?
    ) async -> Match? {
        for (candidate, score) in toVerify(rank(identity, candidates)) {
            let theirs = identity.malID == nil ? nil : await malID(candidate)
            if accepts(malID: identity.malID, score: score, sourceMalID: theirs) {
                return Match(url: candidate.url, score: score, verified: theirs != nil && theirs == identity.malID)
            }
        }
        return nil
    }
}

/// Where the anime picker's results came from (`docs/anime-match.md` section 4).
public enum AnimeMatchBasis: Hashable, Sendable {
    /// AniList identified the title; sources are matched automatically.
    case anilist(AnimeMatch.Identity)
    /// AniList failed or timed out: the source's own search, labelled.
    case anilistUnavailable
    /// AniList answered but has no confident entry for the title: the source's own search, labelled.
    case anilistUnknown

    /// The label above a source's search results when AniList couldn't help; nil when it did.
    public func fallbackLabel(source: String) -> String? {
        switch self {
        case .anilist: nil
        case .anilistUnavailable: "AniList unavailable — showing \(source) search"
        case .anilistUnknown: "AniList doesn't know this title — showing \(source) search"
        }
    }

    /// How the identity lookup ended: an entry, nothing confident (nil), or an error.
    public static func from(_ lookup: Result<AnimeMatch.Identity?, Error>) -> AnimeMatchBasis {
        switch lookup {
        case let .success(identity?): .anilist(identity)
        case .success(nil): .anilistUnknown
        case .failure: .anilistUnavailable
        }
    }
}

extension AnimeMatch.Match {
    /// "Verified by MAL id" or "92% title match".
    public var confidenceLabel: String {
        verified ? "Verified by MAL id" : "\(score)% title match"
    }
}
