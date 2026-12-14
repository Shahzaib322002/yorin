import Foundation

/// The reader's scrubber: for a book the whole book (every chapter a stretch as wide as its words, with ticks between
/// chapters); for a web novel the open chapter. Pure, so the arithmetic is tested. Port of `scrub.ts`.
public enum NovelScrub {
    public struct Chapter: Sendable, Hashable {
        public var id: Int64
        public var name: String

        public init(id: Int64, name: String) {
            self.id = id
            self.name = name
        }
    }

    public struct Segment: Sendable, Hashable {
        public var id: Int64
        public var name: String
        /// 0...1 of the whole book where the chapter starts and ends.
        public var start: Double
        public var end: Double
    }

    /// Lays chapters end to end by `weight(id)` (words; a chapter of unknown length gets `fallback`).
    public static func segments(
        _ chapters: [Chapter],
        weight: (Int64) -> Int?,
        fallback: Int
    ) -> [Segment] {
        let weights = chapters.map { chapter -> Int in
            if let value = weight(chapter.id), value > 0 {
                return value
            }
            return fallback
        }
        let total = max(1, weights.reduce(0, +))
        var at = 0
        return zip(chapters, weights).map { chapter, weight in
            let start = Double(at) / Double(total)
            at += weight
            return Segment(id: chapter.id, name: chapter.name, start: start, end: Double(at) / Double(total))
        }
    }

    private static func clamp(_ value: Double) -> Double {
        min(1, max(0, value))
    }

    /// The whole-book position of `inChapter` (0...1) in chapter `id`; 0 when the chapter is not in the list.
    public static func toBook(_ segments: [Segment], id: Int64, inChapter: Double) -> Double {
        guard let segment = segments.first(where: { $0.id == id }) else { return 0 }
        return segment.start + (segment.end - segment.start) * clamp(inChapter)
    }

    /// The chapter at a whole-book position and the position inside it.
    public static func fromBook(_ segments: [Segment], _ value: Double) -> (segment: Segment, inChapter: Double)? {
        guard !segments.isEmpty else { return nil }
        let position = clamp(value)
        let index = segments.indices.first { position < segments[$0].end || $0 == segments.count - 1 } ?? 0
        let segment = segments[index]
        let span = segment.end - segment.start
        return (segment, span > 0 ? clamp((position - segment.start) / span) : 0)
    }

    /// Tick positions between chapters (not the ends), thinned so that none is closer than `minimum` to the last.
    public static func ticks(_ segments: [Segment], minimum: Double = 0.006) -> [Double] {
        var out: [Double] = []
        for segment in segments.dropFirst() where out.isEmpty || segment.start - out[out.count - 1] >= minimum {
            out.append(segment.start)
        }
        return out
    }
}

/// The chapter opening the reader draws: a small kicker ("Chapter 5") over the title. Only chapters with a number
/// (web and light novels) get one; "Chapter 5: The Stair" and "5. The Stair" become kicker "Chapter 5" and title
/// "The Stair". A book's chapters keep the title as the book wrote it. Port of `opening.ts`.
public enum NovelChapterOpening {
    public static func of(name: String, number: Double?, isBook: Bool) -> (kicker: String, title: String) {
        guard !isBook, let number, number.isFinite, number >= 0 else { return ("", name) }
        let text = number == number.rounded() ? String(Int(number)) : String(number)
        let escaped = NSRegularExpression.escapedPattern(for: text)
        var stripped = name
        let patterns = [
            #"^\s*(?:chapter|ch\.?|episode|ep\.?)\s*\#(escaped)\b\s*[:.\-–—]?\s*"#,
            #"^\s*\#(escaped)\s*[:.\-–—]\s+"#,
        ]
        for pattern in patterns {
            if let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                stripped = expression.stringByReplacingMatches(
                    in: stripped,
                    range: NSRange(stripped.startIndex..., in: stripped),
                    withTemplate: ""
                )
            }
        }
        stripped = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        return ("Chapter \(text)", stripped.isEmpty ? name : stripped)
    }
}
