import Foundation

/// The order of chapters in a continuous scroll (the reader shows the open chapter, then the next ones below it behind
/// a divider) and what it means when the reading line crosses into another one.
public enum NovelContinuous {
    /// The index in `chapterIDs` of the chapter to append below the loaded ones: the one after the last loaded chapter.
    /// nil at the end of the book, when nothing is loaded yet, or when the last loaded chapter is not in the book.
    public static func nextToAppend(chapterIDs: [Int64], loaded: [Int64]) -> Int? {
        guard let last = loaded.last, let at = chapterIDs.firstIndex(of: last), at + 1 < chapterIDs.count else {
            return nil
        }
        return at + 1
    }

    /// The index in `chapterIDs` of the chapter to put above the loaded ones (so the scroll can go back up): the one
    /// before the first loaded chapter. nil at the start of the book or when nothing is loaded.
    public static func previousToPrepend(chapterIDs: [Int64], loaded: [Int64]) -> Int? {
        guard let first = loaded.first, let at = chapterIDs.firstIndex(of: first), at > 0 else { return nil }
        return at - 1
    }

    /// What the reading line crossing from `from` into `to` means for the read marks.
    public struct Crossing: Equatable, Sendable {
        /// Chapters that were read to their end: every chapter passed on the way down (not `to`).
        public var finished: [Int64]
        /// True when the line moved up, back into a chapter above.
        public var backwards: Bool
    }

    /// The chapters passed when the line moves from `from` to `to` (a fast scroll can skip a short one). Nothing is
    /// finished going up. nil when either is not in the book or they are the same chapter.
    public static func crossing(from: Int64, to: Int64, order chapterIDs: [Int64]) -> Crossing? {
        guard from != to, let start = chapterIDs.firstIndex(of: from), let end = chapterIDs.firstIndex(of: to) else {
            return nil
        }
        if end < start {
            return Crossing(finished: [], backwards: true)
        }
        return Crossing(finished: Array(chapterIDs[start ..< end]), backwards: false)
    }

    /// The divider's small line: "21 pages · about 9 min", from the chapter's words (empty when nothing is known).
    public static func dividerDetail(words: Int, wordsPerMinute: Double) -> String {
        guard words > 0 else { return "" }
        let minutes = Int(NovelReadingMath.minutes(words: Double(words), wordsPerMinute: wordsPerMinute).rounded())
        return minutes < 1 ? "under 1 min" : "about \(minutes) min"
    }
}

/// Auto-scroll in the scroll modes: the speed steps 1 to 10 and what they mean in words a minute. The shared reader
/// scrolls `step` x 0.12 lines a second, so step 3 is about 220 words a minute.
public enum NovelAutoScroll {
    public static let steps = 1 ... 10
    public static let defaultStep = 3
    /// Words a minute at step 1 (a line of about 9 words, 0.12 lines a second).
    public static let wordsPerMinutePerStep = 73

    public static func clamped(_ step: Int) -> Int {
        min(steps.upperBound, max(steps.lowerBound, step))
    }

    /// The step a start uses: the saved one, or the default when the saved speed is 0 (off).
    public static func startStep(saved: Int) -> Int {
        saved <= 0 ? defaultStep : clamped(saved)
    }

    public static func wordsPerMinute(step: Int) -> Int {
        clamped(step) * wordsPerMinutePerStep
    }

    /// "Speed 3 · about 220 words a minute".
    public static func label(step: Int) -> String {
        "Speed \(clamped(step)) \u{B7} about \(wordsPerMinute(step: step)) words a minute"
    }
}
