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

    public init(id: String, number: Double, playable: Bool = true, filler: Bool = false) {
        self.id = id
        self.number = number
        self.playable = playable
        self.filler = filler
    }
}

public enum NextEpisodeRule {
    /// The next playable episode after `currentId` by number (ties keep list order). With `skipFiller`, filler is
    /// passed over unless only filler remains, in which case the first playable one is returned rather than stopping.
    public static func next(
        after currentId: String,
        in episodes: [EpisodeCandidate],
        skipFiller: Bool
    ) -> EpisodeCandidate? {
        let ordered = episodes.enumerated()
            .sorted {
                $0.element.number != $1.element.number ? $0.element.number < $1.element.number : $0.offset < $1.offset
            }
            .map(\.element)
        guard let index = ordered.firstIndex(where: { $0.id == currentId }) else { return nil }
        let following = ordered[(index + 1)...].filter(\.playable)
        if skipFiller, let canon = following.first(where: { !$0.filler }) {
            return canon
        }
        return following.first
    }
}
