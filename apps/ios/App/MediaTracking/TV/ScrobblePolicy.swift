import Foundation

/// `/scrobble/start|pause|stop` on Trakt and Simkl.
enum ScrobbleAction: String, Sendable, Equatable {
    case start
    case pause
    case stop
}

/// Which player events become Trakt / Simkl scrobbles, per episode, as Android's `ScrobblePolicy` (one per player
/// session, pure):
/// - play → `start`; pause → `pause` (only after a start);
/// - the app's watched threshold → `stop` at no less than 80%, so the trackers record the play when the app does;
/// - closing or switching episode before that → `stop` capped at 79% (the trackers keep it as paused);
/// - nothing more for an episode once it was stopped as watched; repeats within `minGap` are dropped (Simkl locks
///   scrobbles for 20 s).
struct ScrobblePolicy: Sendable {
    static let watchedProgress = 80.0

    struct Send: Equatable, Sendable {
        let action: ScrobbleAction
        let progress: Double
        let episodeID: Int64
    }

    /// Milliseconds.
    var minGap: Int64 = 5000

    private var episodeID: Int64?
    private var started = false
    private var finished = false
    private var lastAction: ScrobbleAction?
    private var lastAt = Int64.min / 2
    private var lastProgress = 0.0

    init(minGap: Int64 = 5000) {
        self.minGap = minGap
    }

    static func percent(positionMs: Int64, durationMs: Int64) -> Double {
        guard durationMs > 0 else { return 0 }
        return min(max(Double(positionMs) * 100 / Double(durationMs), 0), 100)
    }

    mutating func onPlay(_ episodeID: Int64, progress: Double, now: Int64) -> [Send] {
        let out = switchTo(episodeID, progress: progress)
        if finished {
            return out
        }
        if lastAction == .start, now - lastAt < minGap {
            return out
        }
        started = true
        return out + [record(.start, progress: progress, now: now)]
    }

    mutating func onPause(_ episodeID: Int64, progress: Double, now: Int64) -> [Send] {
        guard episodeID == self.episodeID, started, !finished, lastAction != .pause, now - lastAt >= minGap
        else { return [] }
        return [record(.pause, progress: progress, now: now)]
    }

    mutating func onWatched(_ episodeID: Int64, progress: Double, now: Int64) -> [Send] {
        let out = switchTo(episodeID, progress: progress)
        if finished {
            return out
        }
        finished = true
        return out + [record(.stop, progress: max(progress, Self.watchedProgress), now: now)]
    }

    mutating func onClose(progress: Double, now: Int64) -> [Send] {
        guard started, !finished else { return [] }
        finished = true
        return [record(.stop, progress: min(progress, Self.watchedProgress - 1), now: now)]
    }

    /// A new episode stops the previous one first.
    private mutating func switchTo(_ episodeID: Int64, progress: Double) -> [Send] {
        guard episodeID != self.episodeID else { return [] }
        var out: [Send] = []
        if started, !finished, let previous = self.episodeID {
            out.append(Send(action: .stop, progress: min(lastProgress, Self.watchedProgress - 1), episodeID: previous))
        }
        self.episodeID = episodeID
        started = false
        finished = false
        lastAction = nil
        lastProgress = progress
        return out
    }

    private mutating func record(_ action: ScrobbleAction, progress: Double, now: Int64) -> Send {
        lastAction = action
        lastAt = now
        lastProgress = progress
        return Send(action: action, progress: progress, episodeID: episodeID ?? 0)
    }
}
