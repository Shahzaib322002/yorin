import Foundation

/// When to save playback progress, when an episode counts as watched, and where to resume.
public enum WatchProgressPolicy {
    public static let defaultWatchedThreshold = 0.90
    /// An ending that starts at or after this fraction of the runtime marks the episode watched once reached.
    public static let endingCountsFrom = 0.7
    /// Saved positions at or below this are not offered for resume.
    public static let resumeFloorMs: Int64 = 30000

    /// Jump guard. Rejects a negative position, a position past the end (+5 s slack, when the duration is known),
    /// and a forward jump larger than `elapsed × 4 + 10 s` that was not a user seek (some players report a garbage
    /// position mid-seek). Backward moves are always accepted.
    public static func shouldPersist(
        positionMs: Int64,
        lastGoodMs: Int64,
        elapsedMs: Int64,
        durationMs: Int64,
        userSeeked: Bool
    ) -> Bool {
        if positionMs < 0 {
            return false
        }
        if durationMs > 0, positionMs > durationMs + 5000 {
            return false
        }
        if !userSeeked, positionMs - lastGoodMs > max(0, elapsedMs) * 4 + 10000 {
            return false
        }
        return true
    }

    /// Watched at `threshold` of the runtime, or once the ending starts if that ending begins at ≥ 70 %.
    public static func isWatched(
        positionMs: Int64,
        durationMs: Int64,
        endingStartMs: Int64? = nil,
        threshold: Double = defaultWatchedThreshold
    ) -> Bool {
        guard durationMs > 0 else { return false }
        if let endingStartMs, Double(endingStartMs) >= Double(durationMs) * endingCountsFrom,
           positionMs >= endingStartMs {
            return true
        }
        return Double(positionMs) >= Double(durationMs) * threshold
    }

    /// The position to resume from: the saved one when it is past 30 s and the episode is not watched, else 0.
    public static func resumePosition(
        savedMs: Int64,
        durationMs: Int64,
        endingStartMs: Int64? = nil,
        threshold: Double = defaultWatchedThreshold
    ) -> Int64 {
        guard savedMs > resumeFloorMs else { return 0 }
        let watched = isWatched(
            positionMs: savedMs, durationMs: durationMs, endingStartMs: endingStartMs, threshold: threshold
        )
        return watched ? 0 : savedMs
    }
}

/// An episode as far as "what plays next" is concerned.
public struct EpisodeCandidate: Sendable, Hashable {
    public var id: String
    public var number: Double
    public var playable: Bool
    public var filler: Bool
    /// 1, 2, 3… regular seasons, 0 Specials, -1 none (absolute numbering).
    public var season: Int

    public init(id: String, number: Double, playable: Bool = true, filler: Bool = false, season: Int = -1) {
        self.id = id
        self.number = number
        self.playable = playable
        self.filler = filler
        self.season = season
    }
}

public enum NextEpisodeRule {
    /// The next playable episode after `currentId`: the following one in the same season, then the first of the next
    /// season (seasons ascending, episodes without a season after them, ties keep list order). Specials (season 0)
    /// only follow specials, and nothing else follows them. With `skipFiller`, filler is passed over unless only
    /// filler remains, in which case the first playable one is returned rather than stopping.
    public static func next(
        after currentId: String,
        in episodes: [EpisodeCandidate],
        skipFiller: Bool
    ) -> EpisodeCandidate? {
        guard let (ordered, index) = watchingOrder(around: currentId, in: episodes) else { return nil }
        let following = ordered[(index + 1)...].filter(\.playable)
        if skipFiller, let canon = following.first(where: { !$0.filler }) {
            return canon
        }
        return following.first
    }

    /// The episode before `currentId` in the same watching order (specials only among specials).
    public static func previous(before currentId: String, in episodes: [EpisodeCandidate]) -> EpisodeCandidate? {
        guard let (ordered, index) = watchingOrder(around: currentId, in: episodes), index > 0 else { return nil }
        return ordered[index - 1]
    }

    /// The current episode's run (specials, or everything else) in watching order, and the current one's index.
    private static func watchingOrder(
        around currentId: String,
        in episodes: [EpisodeCandidate]
    ) -> (ordered: [EpisodeCandidate], index: Int)? {
        guard let current = episodes.first(where: { $0.id == currentId }) else { return nil }
        let specials = current.season == 0
        func rank(_ season: Int) -> Int {
            season < 0 ? Int.max : season
        }
        let ordered = episodes.enumerated()
            .filter { ($0.element.season == 0) == specials }
            .sorted { lhs, rhs in
                let (left, right) = (lhs.element, rhs.element)
                if left.season != right.season {
                    return rank(left.season) < rank(right.season)
                }
                return left.number != right.number ? left.number < right.number : lhs.offset < rhs.offset
            }
            .map(\.element)
        guard let index = ordered.firstIndex(where: { $0.id == currentId }) else { return nil }
        return (ordered, index)
    }
}
