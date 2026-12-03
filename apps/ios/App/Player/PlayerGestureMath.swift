import CoreGraphics
import Foundation

/// The three tap zones across the video.
enum PlayerTapZone: Equatable {
    case left, center, right

    /// The outer 35 % on each side seek; the middle toggles the controls.
    static func zone(x: CGFloat, width: CGFloat) -> PlayerTapZone {
        guard width > 0 else { return .center }
        let fraction = x / width
        if fraction < 0.35 {
            return .left
        }
        return fraction > 0.65 ? .right : .center
    }
}

/// Stacked double-tap seeking without the 300 ms single-tap delay in the middle: the centre acts at once, a side
/// tap waits briefly for a second one, and every further tap on that side while the streak lasts adds a step
/// (−10, −20, −30 …). The seek itself is made once, after the last tap.
struct DoubleTapSeekTracker {
    enum Outcome: Equatable {
        /// Centre tap: toggle the controls now.
        case toggleControls
        /// First tap on a side: toggle the controls unless another tap follows within `doubleTapWindow`.
        case pendingSingle
        /// A streak on a side: the total seek so far, in seconds (negative backwards).
        case seek(totalSeconds: Int)
    }

    static let doubleTapWindow: TimeInterval = 0.3
    /// How long after a seek tap the next one still extends the streak.
    static let streakWindow: TimeInterval = 0.7

    var step: Int
    private(set) var side: PlayerTapZone?
    private(set) var taps = 0
    private(set) var lastTap: TimeInterval = -.infinity

    init(step: Int) {
        self.step = step
    }

    mutating func tap(_ zone: PlayerTapZone, at time: TimeInterval) -> Outcome {
        guard zone != .center else {
            reset()
            return .toggleControls
        }
        let elapsed = time - lastTap
        let window = taps >= 2 ? Self.streakWindow : Self.doubleTapWindow
        if zone == side, elapsed <= window {
            taps += 1
            lastTap = time
            return .seek(totalSeconds: totalSeconds)
        }
        side = zone
        taps = 1
        lastTap = time
        return .pendingSingle
    }

    /// Seconds for the streak so far: one step per tap after the first.
    var totalSeconds: Int {
        guard taps >= 2 else { return 0 }
        let amount = (taps - 1) * step
        return side == .left ? -amount : amount
    }

    /// Whether a pending single tap made at `tapTime` is still alone at `time` (no second tap came).
    func isAlone(tapTime: TimeInterval, at time: TimeInterval) -> Bool {
        taps == 1 && lastTap == tapTime && time - tapTime >= Self.doubleTapWindow
    }

    mutating func reset() {
        side = nil
        taps = 0
        lastTap = -.infinity
    }
}

enum PlayerGestureMath {
    /// A brightness or volume level after a vertical drag of `dy` points (down is positive) from `start`: three
    /// quarters of the height covers the whole range.
    /// `upper` is 2 when the volume can be boosted past 100%.
    static func level(from start: Double, translation dy: CGFloat, height: CGFloat, upper: Double = 1) -> Double {
        guard height > 0 else { return start }
        return min(max(start - Double(dy / (height * 0.75)), 0), upper)
    }

    /// The scrub target after a horizontal drag of `dx` points: the full width covers two minutes (or the whole
    /// episode when it is shorter).
    static func scrubTarget(startMs: Int64, translation dx: CGFloat, width: CGFloat, durationMs: Int64) -> Int64 {
        guard width > 0 else { return startMs }
        let span = durationMs > 0 ? min(durationMs, 120_000) : 120_000
        let target = startMs + Int64(Double(dx / width) * Double(span))
        let upper = durationMs > 0 ? durationMs : Int64.max
        return min(max(target, 0), upper)
    }

    static func clampZoom(_ scale: Double) -> Double {
        min(max(scale, 1), 4)
    }

    /// Which way a pan goes, once it has moved: mostly sideways scrubs, mostly up or down adjusts a level.
    static func isHorizontal(_ translation: CGPoint) -> Bool {
        abs(translation.x) > abs(translation.y)
    }

    /// "4:05", "12:34", "1:02:03".
    static func time(_ ms: Int64) -> String {
        let total = max(0, ms) / 1000
        let hours = total / 3600
        let minutes = total % 3600 / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    /// "+10s", "−20s".
    static func seekLabel(_ seconds: Int) -> String {
        seconds < 0 ? "−\(-seconds)s" : "+\(seconds)s"
    }
}
