import Foundation
import Testing
@testable import NovelCore

/// Port of the tests in `crates/yorin-novel/src/contents.rs`, plus the scrubber, chapter opening and book search.
struct NovelContentsTests {
    private func entry(
        _ title: String,
        _ href: String,
        level: Int = 1,
        _ children: [EpubBook.TOCEntry] = []
    ) -> EpubBook.TOCEntry {
        EpubBook.TOCEntry(title: title, href: href, level: level, children: children)
    }

    private func chapter(
        _ id: Int64,
        _ url: String,
        read: Bool = false,
        progress: Double = 0,
        words: Int = 0
    ) -> NovelContents.ChapterRef {
        .init(id: id, url: url, read: read, progress: progress, number: Int(id), words: words)
    }

    @Test func tocEntriesMapToSpineChaptersWithStates() {
        let toc = [
            entry("Part one", "", [entry("Dusk", "t/a.xhtml", level: 2), entry("The Stair", "t/b.xhtml#s", level: 2)]),
            entry("A Letter", "t/c.xhtml"),
            entry("Elsewhere", "t/zzz.xhtml"),
        ]
        let chapters = [
            chapter(1, "t/a.xhtml", read: true, progress: 1, words: 100),
            chapter(2, "t/b.xhtml", words: 200),
            chapter(3, "t/c.xhtml", progress: 0.4, words: 300),
        ]
        let tree = NovelContents.fromTOC(toc, chapters: chapters)
        #expect(tree.count == 3)
        #expect(tree[0].chapterID == nil)
        #expect(tree[0].words == 300)
        #expect(tree[0].readState == .unread)
        #expect(tree[0].children[0].readState == .read)
        #expect(tree[0].children[1].chapterID == 2)
        #expect(tree[1].readState == .current)
        #expect(tree[1].progress == 0.4)
        // A page outside the spine has no chapter.
        #expect(tree[2].chapterID == nil)
    }

    @Test func aFileListedTwiceCountsOnceAndAFinishedPartIsRead() {
        let toc = [entry("Part", "", [entry("One", "a.xhtml", level: 2), entry("One, later", "a.xhtml#x", level: 2)])]
        let tree = NovelContents.fromTOC(toc, chapters: [chapter(1, "a.xhtml", read: true, progress: 1, words: 50)])
        #expect(tree[0].words == 50)
        #expect(tree[0].children[1].words == 0)
        #expect(tree[0].readState == .read)
    }

    @Test func deepLevelsFoldIntoTheirParent() {
        let level3 = entry("L3", "c.xhtml", level: 3, [entry("L4", "d.xhtml", level: 4)])
        let level2 = entry("L2", "b.xhtml", level: 2, [level3])
        let deep = entry("L1", "a.xhtml", [level2])
        let tree = NovelContents.fromTOC([deep], chapters: [])
        #expect(tree[0].children[0].children[0].level == 3)
        #expect(tree[0].children[0].children[0].children.isEmpty)
    }

    @Test func noTocFallsBackToTheSpine() {
        let tree = NovelContents.build(
            toc: [],
            chapters: [chapter(7, "a.xhtml", words: 10), chapter(8, "b.xhtml", read: true, progress: 1, words: 10)]
        )
        #expect(tree[0].title == "Section 7")
        #expect(tree[1].readState == .read)
        #expect(NovelContents.build(toc: [], chapters: []).isEmpty)
    }

    @Test func wordsSkipMarkupAndScripts() {
        let html = "<html><head><style>p{a:b}</style><title>T</title></head><body><p>Don\u{2019}t stop, 42 times.</p>"
            + "<script>var x = 1 2 3;</script><p>end</p></body></html>"
        // T, Don't, stop, 42, times, end
        #expect(NovelContents.countWords(html: html) == 6)
        #expect(NovelContents.countWords(html: "") == 0)
    }

    @Test func openableListsEachChapterOnceAndFilterKeepsHeadings() {
        let toc = [
            entry("Part one", "", [entry("Dusk", "a.xhtml", level: 2), entry("Dusk again", "a.xhtml#x", level: 2)]),
            entry("Low Tide", "b.xhtml"),
        ]
        let tree = NovelContents.fromTOC(toc, chapters: [chapter(1, "a.xhtml"), chapter(2, "b.xhtml")])
        #expect(NovelContents.openable(tree).map(\.chapterID) == [1, 2])
        let found = NovelContents.filter(tree, query: "tide")
        #expect(found.map(\.title) == ["Low Tide"])
        let nested = NovelContents.filter(tree, query: "DUSK")
        #expect(nested.map(\.title) == ["Part one"])
        #expect(nested[0].children.count == 2)
        #expect(NovelContents.filter(tree, query: "  ").count == 2)
    }

    @Test func minutesAndLabels() {
        #expect(NovelContents.minutes(words: 0, wordsPerMinute: 230) == nil)
        #expect(NovelContents.minutes(words: 10, wordsPerMinute: 230) == 1)
        #expect(NovelContents.minutes(words: 2300, wordsPerMinute: 230) == 10)
        #expect(NovelContents.minutesLabel(5) == "5 min")
        #expect(NovelContents.minutesLabel(65) == "1 h 5 min")
        #expect(NovelContents.minutesLabel(120) == "2 h")
    }

    // MARK: Scrubber

    @Test func scrubberLaysChaptersByWords() {
        let chapters = [
            NovelScrub.Chapter(id: 1, name: "One"), .init(id: 2, name: "Two"), .init(id: 3, name: "Three"),
        ]
        let segments = NovelScrub.segments(chapters, weight: { $0 == 2 ? 200 : ($0 == 1 ? 100 : nil) }, fallback: 100)
        #expect(segments[0].start == 0)
        #expect(segments[1].start == 0.25)
        #expect(segments[2].end == 1)
        #expect(NovelScrub.toBook(segments, id: 2, inChapter: 0.5) == 0.5)
        #expect(NovelScrub.toBook(segments, id: 99, inChapter: 0.5) == 0)
        let at = NovelScrub.fromBook(segments, 0.6)
        #expect(at?.segment.id == 2)
        #expect(abs((at?.inChapter ?? 0) - 0.7) < 0.0001)
        #expect(NovelScrub.fromBook(segments, 1.5)?.segment.id == 3)
        #expect(NovelScrub.fromBook([], 0.5) == nil)
        #expect(NovelScrub.ticks(segments) == [0.25, 0.75])
    }

    @Test func ticksAreThinned() {
        let chapters = (1 ... 5).map { NovelScrub.Chapter(id: Int64($0), name: "c\($0)") }
        let segments = NovelScrub.segments(chapters, weight: { $0 == 2 ? 1 : 1000 }, fallback: 1000)
        // Chapter 2 is tiny: the tick at the start of 3 sits too close to the one at the start of 2.
        #expect(NovelScrub.ticks(segments, minimum: 0.01).count == 3)
    }

    // MARK: Chapter opening

    @Test func chapterOpeningSplitsTheNumber() {
        #expect(NovelChapterOpening.of(name: "Chapter 5: The Stair", number: 5, isBook: false) == (
            "Chapter 5",
            "The Stair"
        ))
        #expect(NovelChapterOpening.of(name: "5. The Stair", number: 5, isBook: false) == ("Chapter 5", "The Stair"))
        #expect(NovelChapterOpening.of(name: "Ch.12 - Low Tide", number: 12, isBook: false) == (
            "Chapter 12",
            "Low Tide"
        ))
        #expect(NovelChapterOpening.of(name: "Chapter 5", number: 5, isBook: false) == ("Chapter 5", "Chapter 5"))
        #expect(NovelChapterOpening.of(name: "Prologue", number: 1.5, isBook: false) == ("Chapter 1.5", "Prologue"))
        #expect(NovelChapterOpening.of(name: "Dusk", number: 1, isBook: true) == ("", "Dusk"))
        #expect(NovelChapterOpening.of(name: "Dusk", number: nil, isBook: false) == ("", "Dusk"))
    }

    // MARK: Search

    @Test func searchFindsHitsPerBlockWithOrdinals() {
        let html = """
        <html><body><h1>Low Tide</h1><p>The tide went out. A TIDE of gulls rose.</p>
        <p>No match here.</p><p>Caf\u{E9} by the tide<br/>and the <em>tide</em>.</p></body></html>
        """
        let result = NovelBookSearch.hits(inHTML: html, query: "tide")
        #expect(result.total == 5)
        #expect(result.hits.map(\.ordinal) == [0, 1, 2, 3, 4])
        #expect(result.hits[2].hit == "TIDE")
        #expect(result.hits[2].before.hasSuffix("out. A "))
        #expect(NovelBookSearch.hits(inHTML: html, query: "cafe").total == 1)
        #expect(NovelBookSearch.hits(inHTML: html, query: "t").total == 0)
        #expect(NovelBookSearch.hits(inHTML: html, query: "out. A").total == 1)
        #expect(!NovelBookSearch.isValid(" a "))
    }

    @Test func searchDoesNotCrossBlocksAndIgnoresScripts() {
        let html = "<p>end of one</p><p>start of two</p><script>var tide = 1;</script>"
        #expect(NovelBookSearch.hits(inHTML: html, query: "one start").total == 0)
        #expect(NovelBookSearch.hits(inHTML: html, query: "tide").total == 0)
        #expect(NovelBookSearch.hits(inHTML: "<p>It\u{2019}s here</p>", query: "it's").total == 1)
    }
}
