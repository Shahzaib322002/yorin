import Foundation

/// The player's Episodes panel (as desktop's `episode-panel.ts`): one season at a time, picked with chips (a few
/// seasons) or a menu (many), opening on the playing episode's season. Specials (season 0) come last; episodes
/// without a season (most anime, absolute numbering) make no selector. Pure, so the panel only renders what comes
/// back. Seasons are numbers: 1, 2, 3… regular, 0 Specials, `noSeason` (-1) none.
public enum EpisodePanelSeasons {
    /// Seasons shown as chips up to this many; a menu beyond.
    public static let chipLimit = 6

    /// Episodes without a season next to ones with one (listed last as "Other").
    public static let noSeason = -1

    public struct Season: Equatable, Hashable, Sendable {
        public var number: Int
        public var label: String
        public var count: Int

        public init(number: Int, label: String, count: Int) {
            self.number = number
            self.label = label
            self.count = count
        }
    }

    /// "Season 2", "Specials", "Other".
    public static func label(_ number: Int) -> String {
        switch number {
        case 0: "Specials"
        case ..<0: "Other"
        default: "Season \(number)"
        }
    }

    /// The seasons to pick from (one entry per episode in, in any order), in order: 1, 2, 3…, Specials, Other.
    /// Empty when there is only one group, so one season and absolute numbering show no selector.
    public static func seasons(_ episodeSeasons: [Int]) -> [Season] {
        let distinct = Set(episodeSeasons.filter { $0 >= 0 })
        let regular = distinct.filter { $0 > 0 }.sorted() + (distinct.contains(0) ? [0] : [])
        let loose = episodeSeasons.contains { $0 < 0 }
        let all = loose && !regular.isEmpty ? regular + [noSeason] : regular
        guard all.count > 1 else { return [] }
        let counts = episodeSeasons.reduce(into: [Int: Int]()) { $0[max($1, noSeason), default: 0] += 1 }
        return all.map { Season(number: $0, label: label($0), count: counts[$0] ?? 0) }
    }

    /// More seasons than chips fit: a menu instead.
    public static func usesMenu(_ seasons: [Season]) -> Bool {
        seasons.count > chipLimit
    }

    /// The season the panel opens on: the playing episode's (nil when nothing plays), else the first. Nil without a
    /// selector.
    public static func openingSeason(playing: Int?, in seasons: [Season]) -> Int? {
        guard let first = seasons.first else { return nil }
        if let playing {
            let season = playing < 0 ? noSeason : playing
            if seasons.contains(where: { $0.number == season }) {
                return season
            }
        }
        return first.number
    }

    /// The season to show: the one picked, while it still exists, else the opening one.
    public static func shownSeason(picked: Int?, playing: Int?, in seasons: [Season]) -> Int? {
        if let picked, seasons.contains(where: { $0.number == picked }) {
            return picked
        }
        return openingSeason(playing: playing, in: seasons)
    }

    /// That season's episodes in order (all of them, in season order, when `season` is nil). `seasonOf` gives an
    /// episode's season (-1 none), `numberOf` its number.
    public static func episodes<E>(
        _ list: [E],
        season: Int?,
        seasonOf: (E) -> Int,
        numberOf: (E) -> Double
    ) -> [E] {
        let picked = season.map { wanted in
            list.filter { wanted == noSeason ? seasonOf($0) < 0 : seasonOf($0) == wanted }
        } ?? list
        func rank(_ season: Int) -> Int {
            season < 0 ? 1_000_000 : season == 0 ? 100_000 : season
        }
        return picked.enumerated().sorted { lhs, rhs in
            let (left, right) = (rank(seasonOf(lhs.element)), rank(seasonOf(rhs.element)))
            if left != right {
                return left < right
            }
            let (first, second) = (numberOf(lhs.element), numberOf(rhs.element))
            return first != second ? first < second : lhs.offset < rhs.offset
        }
        .map(\.element)
    }

    /// A partly watched episode's progress (0–1); nil when unstarted, finished or without a runtime.
    public static func progress(seen: Bool, positionMs: Int64, durationMs: Int64) -> Double? {
        guard !seen, positionMs > 0, durationMs > 0 else { return nil }
        return min(1, Double(positionMs) / Double(durationMs))
    }
}
