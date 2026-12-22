import Foundation

/// "Watching from" a CloudStream extension: which of the extension's search results is the anime being watched.
/// The extension is searched by title (its ids are its own, not Kitsu, MAL or IMDb), so the match is strict: the
/// title must score `AnimeMatch.accept` against one of the anime's titles (a different season number caps the score,
/// `TitleSimilarity`), and a year that is known on both sides must be within a year.
public enum CloudStreamAnimeMatch {
    public struct Candidate: Equatable, Sendable {
        public var id: String
        public var type: String
        public var name: String
        public var year: Int?

        public init(id: String, type: String, name: String, year: Int? = nil) {
            self.id = id
            self.type = type
            self.name = name
            self.year = year
        }

        public init(_ preview: StremioMetaPreview) {
            self.init(id: preview.id, type: preview.type, name: preview.name, year: preview.year)
        }
    }

    public static func score(_ candidate: Candidate, titles: [String]) -> Int {
        titles.map { TitleSimilarity.score($0, candidate.name) }.max() ?? 0
    }

    /// The best candidate at or above `AnimeMatch.accept`; the first wins a tie (the extension's own order).
    public static func best(titles: [String], year: Int?, candidates: [Candidate]) -> Candidate? {
        var best: (candidate: Candidate, score: Int)?
        for candidate in candidates {
            if let year, let theirs = candidate.year, abs(year - theirs) > 1 {
                continue
            }
            let score = score(candidate, titles: titles)
            if score >= AnimeMatch.accept, score > (best?.score ?? 0) {
                best = (candidate, score)
            }
        }
        return best?.candidate
    }
}

/// The CloudStream extension an anime was switched to ("Watching from"): it is asked for the episode's streams
/// first, even when its manifest's id prefixes or types would not claim the entry's id.
public enum CloudStreamChoice {
    /// `ids` with `chosen` first; added when the usual selection left it out. Without a choice, `ids` as they are.
    public static func ordered<ID: Hashable>(_ ids: [ID], chosen: ID?) -> [ID] {
        guard let chosen else { return ids }
        return [chosen] + ids.filter { $0 != chosen }
    }
}
