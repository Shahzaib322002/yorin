import Foundation
import SwiftSoup

/// Search across a book's chapters, natively: a chapter's HTML is cut into text blocks (a paragraph, a heading, a list
/// item), and a query is matched inside each block, case- and accent-insensitive, never across two blocks, as the
/// shared reader's `search.ts` does. A hit carries its ordinal in the chapter: the reader marks the same matches in
/// the same order, so a result opens at its place by sending `search` and stepping `ordinal` times.
public enum NovelBookSearch {
    public static let minQuery = 2
    /// Most hits listed per chapter (the page still marks them all).
    public static let maxHitsPerChapter = 60

    public struct Hit: Sendable, Hashable, Identifiable {
        /// 0-based place among the chapter's matches.
        public var ordinal: Int
        public var before: String
        public var hit: String
        public var after: String

        public init(ordinal: Int, before: String, hit: String, after: String) {
            self.ordinal = ordinal
            self.before = before
            self.hit = hit
            self.after = after
        }

        public var id: Int {
            ordinal
        }
    }

    public struct ChapterHits: Sendable, Hashable, Identifiable {
        public var chapterID: Int64
        public var name: String
        public var hits: [Hit]

        public init(chapterID: Int64, name: String, hits: [Hit]) {
            self.chapterID = chapterID
            self.name = name
            self.hits = hits
        }

        public var id: Int64 {
            chapterID
        }
    }

    /// Whether a query is long enough to search.
    public static func isValid(_ query: String) -> Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).count >= minQuery
    }

    private static let blockTags: Set<String> = [
        "p", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote", "pre", "div", "section", "article", "aside",
        "figure", "figcaption", "table", "thead", "tbody", "tr", "td", "th", "ul", "ol", "dl", "dt", "dd", "header",
        "footer", "nav", "main", "body", "hr",
    ]
    private static let skipTags: Set<String> = ["script", "style", "head", "title", "svg", "math"]

    /// The chapter's text blocks, in reading order.
    public static func blocks(html: String) -> [String] {
        guard let document = try? SwiftSoup.parse(html), let body = document.body() else { return [] }
        var out: [String] = []
        collect(body, into: &out)
        return out
    }

    private static func collect(_ element: Element, into out: inout [String]) {
        var pending = ""
        func flush() {
            let text = normalise(pending)
            if !text.isEmpty {
                out.append(text)
            }
            pending = ""
        }
        for node in element.getChildNodes() {
            if let text = node as? TextNode {
                pending += text.getWholeText()
            } else if let child = node as? Element {
                let tag = child.tagName().lowercased()
                if skipTags.contains(tag) {
                    continue
                }
                if tag == "br" {
                    pending += " "
                } else if blockTags.contains(tag) {
                    flush()
                    collect(child, into: &out)
                } else {
                    // Inline: its text joins the block it sits in (an inline's own blocks are rare, ignored).
                    pending += (try? child.text(trimAndNormaliseWhitespace: false)) ?? ""
                }
            }
        }
        flush()
    }

    private static func normalise(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func straight(_ text: String) -> String {
        var out = text
        for (curly, plain) in [("\u{2019}", "'"), ("\u{2018}", "'"), ("\u{201C}", "\""), ("\u{201D}", "\"")] {
            out = out.replacingOccurrences(of: curly, with: plain)
        }
        return out
    }

    /// Every match of `query` in a chapter's HTML, in reading order, with a line of context; the count is the
    /// chapter's full count, the list is cut at `maxHitsPerChapter`.
    public static func hits(inHTML html: String, query: String) -> (hits: [Hit], total: Int) {
        let needle = straight(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard needle.count >= minQuery else { return ([], 0) }
        var out: [Hit] = []
        var ordinal = 0
        for block in blocks(html: html) {
            let text = straight(block)
            var from = text.startIndex
            while from < text.endIndex,
                  let range = text.range(
                      of: needle,
                      options: [.caseInsensitive, .diacriticInsensitive],
                      range: from ..< text.endIndex
                  ) {
                if out.count < maxHitsPerChapter {
                    out.append(snippet(of: block, text: text, range: range, ordinal: ordinal))
                }
                ordinal += 1
                from = range.upperBound
            }
        }
        return (out, ordinal)
    }

    /// A line of context around a match: up to 48 characters each side, cut at word edges, with ellipses.
    private static func snippet(of block: String, text: String, range: Range<String.Index>, ordinal: Int) -> Hit {
        // `straight` keeps one character per character, so the same offsets address the original block.
        let start = text.distance(from: text.startIndex, to: range.lowerBound)
        let end = text.distance(from: text.startIndex, to: range.upperBound)
        let characters = Array(block)
        var low = max(0, start - 48)
        var high = min(characters.count, end + 48)
        if low > 0, let space = characters[low...].firstIndex(of: " "), space < start {
            low = space + 1
        }
        if high < characters.count, let space = characters[..<high].lastIndex(of: " "), space > end {
            high = space
        }
        return Hit(
            ordinal: ordinal,
            before: (low > 0 ? "\u{2026}" : "") + String(characters[low ..< min(start, characters.count)]),
            hit: String(characters[min(start, characters.count) ..< min(end, characters.count)]),
            after: String(characters[min(end, characters.count) ..< high]) + (high < characters.count ? "\u{2026}" : "")
        )
    }
}
