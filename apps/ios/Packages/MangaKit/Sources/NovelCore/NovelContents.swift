import Foundation

/// A book's contents for the title page and the reader's contents sheet: the EPUB's own table of contents mapped to
/// the spine chapter rows, with a read state and a word count per entry. Port of `crates/yorin-novel/src/contents.rs`
/// (desktop reference); the rules are the same on every platform.
public enum NovelContents {
    /// Levels deeper than this fold into their parent.
    public static let maxLevel = 3

    public enum ReadState: String, Sendable, Hashable {
        case read, current, unread
    }

    /// What the tree needs from a spine chapter row.
    public struct ChapterRef: Sendable, Hashable {
        public var id: Int64
        /// The EPUB zip path of the spine item (the row's url).
        public var url: String
        public var read: Bool
        public var progress: Double
        /// 1-based place in the spine, for the "Section n" fallback.
        public var number: Int
        /// Words in the item (0 when unknown).
        public var words: Int

        public init(id: Int64, url: String, read: Bool, progress: Double, number: Int, words: Int) {
            self.id = id
            self.url = url
            self.read = read
            self.progress = progress
            self.number = number
            self.words = words
        }
    }

    public struct Node: Sendable, Hashable, Identifiable {
        /// Stable within one tree (`0`, `0.1`, ...).
        public var id: String
        public var title: String
        /// The spine chapter the entry opens; nil for a heading without a page or a page outside the spine.
        public var chapterID: Int64?
        public var href: String
        public var level: Int
        public var words: Int
        public var readState: ReadState
        /// 0...1 inside the chapter.
        public var progress: Double
        public var children: [Node]
    }

    private static func state(of chapter: ChapterRef) -> ReadState {
        if chapter.read {
            .read
        } else if chapter.progress > 0 {
            .current
        } else {
            .unread
        }
    }

    private static func withoutFragment(_ href: String) -> String {
        href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? href
    }

    /// The tree for a TOC. A file that several entries point at counts its words once (the first entry).
    public static func fromTOC(_ toc: [EpubBook.TOCEntry], chapters: [ChapterRef]) -> [Node] {
        var counted = Set<String>()
        return toc.enumerated().map { index, entry in
            node(entry, chapters: chapters, counted: &counted, level: 1, id: "\(index)")
        }
    }

    private static func node(
        _ entry: EpubBook.TOCEntry,
        chapters: [ChapterRef],
        counted: inout Set<String>,
        level: Int,
        id: String
    ) -> Node {
        let file = withoutFragment(entry.href)
        let chapter = file.isEmpty ? nil : chapters.first { $0.url == file }
        let first = chapter != nil && !counted.contains(file)
        if first {
            counted.insert(file)
        }
        var children: [Node] = []
        if level < maxLevel {
            for (index, child) in entry.children.enumerated() {
                children.append(node(
                    child,
                    chapters: chapters,
                    counted: &counted,
                    level: level + 1,
                    id: "\(id).\(index)"
                ))
            }
        }
        var readState = ReadState.unread
        var progress = 0.0
        var words = 0
        if let chapter {
            readState = state(of: chapter)
            progress = min(1, max(0, chapter.progress))
            words = first ? chapter.words : 0
        } else {
            if !children.isEmpty, children.allSatisfy({ $0.readState == .read }) {
                readState = .read
            } else if children.contains(where: { $0.readState == .current }) {
                readState = .current
            }
            // A heading with no page of its own is as long as what it holds.
            words = children.reduce(0) { $0 + $1.words }
        }
        return Node(
            id: id,
            title: entry.title,
            chapterID: chapter?.id,
            href: entry.href,
            level: level,
            words: words,
            readState: readState,
            progress: progress,
            children: children
        )
    }

    /// A book without a TOC: the spine, "Section n".
    public static func fromSpine(_ chapters: [ChapterRef]) -> [Node] {
        chapters.enumerated().map { index, chapter in
            Node(
                id: "\(index)",
                title: "Section \(chapter.number)",
                chapterID: chapter.id,
                href: chapter.url,
                level: 1,
                words: chapter.words,
                readState: state(of: chapter),
                progress: min(1, max(0, chapter.progress)),
                children: []
            )
        }
    }

    /// The TOC when it has entries, else the spine.
    public static func build(toc: [EpubBook.TOCEntry], chapters: [ChapterRef]) -> [Node] {
        toc.isEmpty ? fromSpine(chapters) : fromTOC(toc, chapters: chapters)
    }

    /// Every node that opens a chapter (once per chapter), in reading order.
    public static func openable(_ nodes: [Node]) -> [Node] {
        var seen = Set<Int64>()
        var out: [Node] = []
        func walk(_ list: [Node]) {
            for node in list {
                if let id = node.chapterID, seen.insert(id).inserted {
                    out.append(node)
                }
                walk(node.children)
            }
        }
        walk(nodes)
        return out
    }

    /// Keeps the entries whose title matches `query` (case and diacritics ignored), and the headings above them.
    public static func filter(_ nodes: [Node], query: String) -> [Node] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nodes }
        func matches(_ title: String) -> Bool {
            title.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        func walk(_ list: [Node]) -> [Node] {
            list.flatMap { node -> [Node] in
                let kids = walk(node.children)
                if matches(node.title) {
                    var kept = node
                    kept.children = node.children.isEmpty ? kids : node.children
                    return [kept]
                }
                if kids.isEmpty {
                    return []
                }
                var kept = node
                kept.children = kids
                return [kept]
            }
        }
        return walk(nodes)
    }

    /// The node (a chapter row) the reader is in: the first node that opens `chapterID`, for "current".
    public static func node(for chapterID: Int64, in nodes: [Node]) -> Node? {
        openable(nodes).first { $0.chapterID == chapterID }
    }

    /// Words of everything in the tree: each entry's own words (headings hold the sum of their children, so they
    /// are not counted twice).
    public static func totalWords(_ nodes: [Node]) -> Int {
        var sum = 0
        func walk(_ list: [Node]) {
            for node in list {
                if node.chapterID != nil || node.children.isEmpty {
                    sum += node.words
                }
                walk(node.children)
            }
        }
        walk(nodes)
        return sum
    }

    /// Estimated minutes of `words` (at least 1); nil when the length is unknown.
    public static func minutes(words: Int, wordsPerMinute: Double) -> Int? {
        words > 0 ? max(1, Int((Double(words) / max(50, wordsPerMinute)).rounded())) : nil
    }

    /// "5 min", "1 h 5 min": the row's reading time.
    public static func minutesLabel(_ minutes: Int) -> String {
        let value = max(1, minutes)
        if value < 60 {
            return "\(value) min"
        }
        let rest = value % 60
        return rest > 0 ? "\(value / 60) h \(rest) min" : "\(value / 60) h"
    }

    // swiftlint:disable cyclomatic_complexity function_body_length
    /// Words in an XHTML document: tags (and `script`/`style` bodies) dropped, runs of letters and digits counted
    /// (an apostrophe keeps a word whole).
    public static func countWords(html: String) -> Int {
        var words = 0
        var inWord = false
        var inTag = false
        var skipUntil: String?
        let chars = Array(html.unicodeScalars)
        var index = 0
        func hasPrefix(_ text: String, at start: Int) -> Bool {
            let needle = Array(text.unicodeScalars)
            guard start + needle.count <= chars.count else { return false }
            for offset in 0 ..< needle.count {
                let scalar = chars[start + offset]
                let lower = (65 ... 90).contains(scalar.value) ? Unicode.Scalar(scalar.value + 32) ?? scalar : scalar
                if lower != needle[offset] {
                    return false
                }
            }
            return true
        }
        while index < chars.count {
            if let end = skipUntil {
                var found = false
                while index < chars.count {
                    if hasPrefix(end, at: index) {
                        index += end.unicodeScalars.count
                        found = true
                        break
                    }
                    index += 1
                }
                if !found {
                    break
                }
                skipUntil = nil
                inTag = false
                continue
            }
            let scalar = chars[index]
            if inTag {
                if scalar == ">" {
                    inTag = false
                }
            } else if scalar == "<" {
                inTag = true
                inWord = false
                if hasPrefix("<script", at: index) {
                    skipUntil = "</script>"
                } else if hasPrefix("<style", at: index) {
                    skipUntil = "</style>"
                }
            } else if scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
                if !inWord {
                    words += 1
                    inWord = true
                }
            } else if scalar != "'", scalar != "\u{2019}" {
                inWord = false
            }
            index += 1
        }
        return words
    }
    // swiftlint:enable cyclomatic_complexity function_body_length
}
