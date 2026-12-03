import Foundation

/// The three auto-skip switches. Openings cover `op` and `mixed-op`, endings `ed` and `mixed-ed`.
public struct SkipToggles: Sendable, Hashable {
    public var op: Bool
    public var ed: Bool
    public var recap: Bool

    public init(op: Bool = false, ed: Bool = false, recap: Bool = false) {
        self.op = op
        self.ed = ed
        self.recap = recap
    }
}

public enum SkipLogic {
    /// The last second of a segment is left alone: skipping there saves nothing and the seek could land past it.
    public static let tailMarginMs: Int64 = 1000

    /// Maps a provider's type string. Recap is checked first; `mixed-op` is an opening even though "mixed" contains
    /// "ed". Unknown types (previews and the like) give nil and are dropped.
    public static func classify(_ raw: String) -> SkipType? {
        let type = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if type == "recap" {
            return .recap
        }
        if type.hasPrefix("mixed") {
            return type.hasSuffix("-ed") ? .mixedEd : .mixedOp
        }
        switch type {
        case "op", "opening", "intro": return .op
        case "ed", "ending", "outro", "credits": return .ed
        default: return nil
        }
    }

    public static func isEnding(_ type: SkipType) -> Bool {
        type == .ed || type == .mixedEd
    }

    public static func label(_ type: SkipType) -> String {
        switch type {
        case .recap: "Skip Recap"
        case .ed, .mixedEd: "Skip Ending"
        case .op, .mixedOp: "Skip Opening"
        }
    }

    public static func isEnabled(_ type: SkipType, toggles: SkipToggles) -> Bool {
        switch type {
        case .recap: toggles.recap
        case .ed, .mixedEd: toggles.ed
        case .op, .mixedOp: toggles.op
        }
    }

    /// Whether `positionMs` is inside the segment, ignoring its last second.
    public static func covers(_ segment: SkipSegment, positionMs: Int64) -> Bool {
        positionMs >= segment.startMs && positionMs < segment.endMs - tailMarginMs
    }

    /// The segment to auto-skip now, or nil. `firedStarts` holds the starts already skipped this episode (each fires
    /// once, so seeking back into an opening plays it); callers insert the returned start and clear the set on
    /// episode change. Nothing fires while a resume prompt or resume seek is pending.
    public static func autoSkipAt(
        positionMs: Int64,
        segments: [SkipSegment],
        toggles: SkipToggles,
        firedStarts: Set<Int64>,
        resumePending: Bool
    ) -> SkipSegment? {
        guard !resumePending else { return nil }
        return segments.first { segment in
            isEnabled(segment.type, toggles: toggles) && !firedStarts.contains(segment.startMs)
                && covers(segment, positionMs: positionMs)
        }
    }

    /// The segment whose "Skip …" pill should show: one covering the position that is not about to be auto-skipped.
    public static func pillSegment(
        positionMs: Int64,
        segments: [SkipSegment],
        toggles: SkipToggles,
        firedStarts: Set<Int64>,
        resumePending: Bool
    ) -> SkipSegment? {
        let auto = autoSkipAt(
            positionMs: positionMs,
            segments: segments,
            toggles: toggles,
            firedStarts: firedStarts,
            resumePending: resumePending
        )
        return segments.first { $0 != auto && covers($0, positionMs: positionMs) }
    }

    /// Drops empty or out-of-range segments, clamps them into `[0, duration]` (when the duration is known) and
    /// sorts by start.
    public static func sanitize(_ segments: [SkipSegment], durationMs: Int64) -> [SkipSegment] {
        segments.compactMap { segment -> SkipSegment? in
            var copy = segment
            copy.startMs = max(0, copy.startMs)
            if durationMs > 0 {
                guard copy.startMs < durationMs else { return nil }
                copy.endMs = min(copy.endMs, durationMs)
            }
            return copy.endMs > copy.startMs ? copy : nil
        }
        .enumerated()
        .sorted {
            $0.element.startMs != $1.element.startMs ? $0.element.startMs < $1.element.startMs : $0.offset < $1.offset
        }
        .map(\.element)
    }
}
