import Foundation

/// Finds the cues on screen at a playback position in O(log n + k), overlapping cues included.
///
/// Timing adjustment: a cue at time `t` is shown at `t × skew + delay`, so a positive delay shows subtitles later
/// and a skew of 25 / 23.976 fixes a frame-rate mismatch.
public struct CueIndex: Sendable {
    public let cues: [SubtitleCue]
    /// `maxEnd[i]` is the latest end among `cues[0...i]`, which bounds the backwards scan.
    private let maxEnd: [Int64]

    /// `cues` are sorted by start (stable) if they are not already.
    public init(cues: [SubtitleCue]) {
        let sorted = SubtitleParser.sortStable(cues)
        self.cues = sorted
        var running = Int64.min
        maxEnd = sorted.map { cue in
            running = max(running, cue.endMs)
            return running
        }
    }

    /// Cues with `start ≤ t < end` for the adjusted time, in start order.
    public func active(atMs positionMs: Int64, delayMs: Int64 = 0, skew: Double = 1.0) -> [SubtitleCue] {
        let query = Double(positionMs - delayMs) / (skew > 0 ? skew : 1.0)
        var low = 0
        var high = cues.count
        while low < high {
            let mid = (low + high) / 2
            if Double(cues[mid].startMs) <= query {
                low = mid + 1
            } else {
                high = mid
            }
        }
        var result: [SubtitleCue] = []
        var index = low - 1
        while index >= 0, Double(maxEnd[index]) > query {
            if Double(cues[index].endMs) > query {
                result.append(cues[index])
            }
            index -= 1
        }
        return result.reversed()
    }
}

/// Two-tap subtitle sync: the user taps when two known cues should appear.
public enum SubtitleSync {
    /// Solves `tap = cue × skew + delay` from two taps. With one distinct point (or an implausible skew outside
    /// 0.5–2) only the delay is solved and skew stays 1.
    public static func solve(
        cueAMs: Int64,
        tapAMs: Int64,
        cueBMs: Int64,
        tapBMs: Int64
    ) -> (delayMs: Int64, skew: Double) {
        if cueAMs != cueBMs {
            let skew = Double(tapBMs - tapAMs) / Double(cueBMs - cueAMs)
            if skew >= 0.5, skew <= 2 {
                return (Int64((Double(tapAMs) - Double(cueAMs) * skew).rounded()), skew)
            }
        }
        return (tapAMs - cueAMs, 1.0)
    }
}
