import Foundation
import MangaCore
import SourceRuntime
import Testing
@testable import Tachiyomi

struct SearchHistoryTests {
    @Test func addsNewestFirstAndDedupesIgnoringCase() {
        var history: [String] = []
        history = SearchHistory.adding("One Piece", to: history)
        history = SearchHistory.adding("Berserk", to: history)
        history = SearchHistory.adding("  one piece ", to: history)
        #expect(history == ["one piece", "Berserk"])
    }

    @Test func ignoresBlankQueriesAndCapsTheLength() {
        #expect(SearchHistory.adding("   ", to: ["a"]) == ["a"])
        let full = (0 ..< SearchHistory.limit).map { "q\($0)" }
        let added = SearchHistory.adding("new", to: full)
        #expect(added.count == SearchHistory.limit)
        #expect(added.first == "new")
        #expect(!added.contains("q\(SearchHistory.limit - 1)"))
    }

    @Test func suggestsEverythingForAnEmptyFieldElseMatches() {
        let history = ["Berserk", "One Piece", "One Punch"]
        #expect(SearchHistory.suggestions(for: "", in: history) == history)
        #expect(SearchHistory.suggestions(for: "one", in: history) == ["One Piece", "One Punch"])
        #expect(SearchHistory.suggestions(for: "berserk", in: history).isEmpty)
        #expect(SearchHistory.removing("Berserk", from: history) == ["One Piece", "One Punch"])
    }
}

struct MigrationSourceOrderTests {
    let sources = [
        SourceItem(id: 1, name: "Bato", lang: "en", supportsLatest: true),
        SourceItem(id: 2, name: "Asura", lang: "en", supportsLatest: true),
        SourceItem(id: 3, name: "Kagane", lang: "all", supportsLatest: true),
        SourceItem(id: 4, name: "Lector", lang: "es", supportsLatest: false),
        SourceItem(id: 5, name: "Own", lang: "en", supportsLatest: false),
    ]

    @Test func withNothingSavedEveryVisibleSourceIsEnabled() {
        let entries = MigrationSourceOrder.entries(
            sources: sources,
            saved: "",
            hidden: ["1"],
            languages: ["all", "en"],
            excluding: 5
        )
        #expect(entries.map(\.source.id) == [3, 2, 1])
        #expect(entries.map(\.enabled) == [true, true, false])
    }

    @Test func theSavedOrderComesFirstThenTheRest() {
        let entries = MigrationSourceOrder.entries(
            sources: sources,
            saved: "1/3",
            hidden: [],
            languages: ["all", "en"],
            excluding: nil
        )
        #expect(entries.map(\.source.id) == [1, 3, 2, 5])
        #expect(entries.map(\.enabled) == [true, true, false, false])
        #expect(MigrationSourceOrder.encode(entries) == "1/3")
    }

    @Test func parsesJ2KsFormat() {
        #expect(MigrationSourceOrder.parse("12/-3/x/4") == [12, -3, 4])
        #expect(MigrationSourceOrder.parse("").isEmpty)
    }
}

struct ChapterSummaryTests {
    @Test func countsAndFindsTheLatestKnownNumber() {
        let summary = ChapterSummary(numbers: [3, 1, -1, 2.5])
        #expect(summary.count == 4)
        #expect(summary.latest == 3)
        #expect(summary.text == "4 chapters · latest 3")
        #expect(ChapterSummary(numbers: [-1]).text == "1 chapter")
        #expect(ChapterSummary(numbers: [10.5]).text == "1 chapter · latest 10.5")
    }

    @Test func recognisesNumbersFromNamesWhenTheSourceGaveNone() {
        let chapters = [
            SChapter(url: "/2", name: "Chapter 12", chapterNumber: -1),
            SChapter(url: "/1", name: "Chapter 11", chapterNumber: 11),
        ]
        #expect(ChapterSummary(chapters: chapters, mangaTitle: "Title").latest == 12)
    }

    @Test func aheadMeansANewerChapterOrMoreChapters() {
        let current = ChapterSummary(count: 100, latest: 100)
        #expect(ChapterSummary(count: 90, latest: 120).isAhead(of: current))
        #expect(!ChapterSummary(count: 120, latest: 99).isAhead(of: current))
        #expect(ChapterSummary(count: 101, latest: 100).isAhead(of: current))
        #expect(ChapterSummary(count: 5, latest: nil).isAhead(of: ChapterSummary(count: 4, latest: nil)))
    }
}

struct ChallengePageTests {
    @Test func opensTheRootOfTheHostThatShowedTheCheck() throws {
        let url = try #require(URL(string: "https://api.kagane.test/api/v2/search?q=x"))
        #expect(WebPage.challenge(in: HTTPError.challenge(url: url))?.url.absoluteString == "https://api.kagane.test/")
        #expect(WebPage.challenge(in: HTTPError.notHTTP) == nil)
    }
}
