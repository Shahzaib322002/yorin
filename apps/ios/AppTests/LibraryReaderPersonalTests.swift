import Foundation
import GRDB
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

struct SmartShelfTests {
    private let day: Millis = 86_400_000
    private let now: Millis = 1_800_000_000_000

    private func item(
        _ id: Int64,
        read: Int,
        unread: Int,
        lastRead: Millis = 0,
        latestFetch: Millis = 0,
        added: Millis = 0
    ) throws -> LibraryManga {
        let row: Row = [
            "_id": id, "source": 2, "url": "/m/\(id)", "title": "Manga \(id)", "status": 1,
            "favorite": true, "initialized": true, "viewer": 0, "hideTitle": false, "chapter_flags": 0,
            "date_added": added, "last_update": 0, "update_strategy": 0, "memo": "{}",
            "unread": unread, "read_count": read, "bookmarks": 0, "total": read + unread,
            "last_read": lastRead, "latest_fetch": latestFetch, "category_ids": "",
        ]
        return try LibraryManga(row: row)
    }

    @Test func caughtUpNeedsEverythingRead() throws {
        #expect(try SmartShelfLogic.matches(item(1, read: 10, unread: 0), .caughtUp, now: now))
        #expect(try !SmartShelfLogic.matches(item(2, read: 9, unread: 1), .caughtUp, now: now))
        // Nothing read and nothing to read is not "caught up".
        #expect(try !SmartShelfLogic.matches(item(3, read: 0, unread: 0), .caughtUp, now: now))
    }

    @Test func newChaptersArrivedAfterTheLastRead() throws {
        let read = now - 5 * day
        #expect(try SmartShelfLogic.matches(
            item(1, read: 3, unread: 2, lastRead: read, latestFetch: read + day), .newChapters, now: now
        ))
        #expect(try !SmartShelfLogic.matches(
            item(2, read: 3, unread: 2, lastRead: read, latestFetch: read - day), .newChapters, now: now
        ))
        // Never started: the chapters aren't "new since".
        #expect(try !SmartShelfLogic.matches(item(3, read: 0, unread: 2, latestFetch: now), .newChapters, now: now))
    }

    @Test func untouchedCountsFromLastReadOrDateAdded() throws {
        #expect(try SmartShelfLogic.matches(
            item(1, read: 1, unread: 4, lastRead: now - 31 * day),
            .untouched,
            now: now
        ))
        #expect(try !SmartShelfLogic.matches(
            item(2, read: 1, unread: 4, lastRead: now - 5 * day),
            .untouched,
            now: now
        ))
        #expect(try SmartShelfLogic.matches(item(3, read: 0, unread: 4, added: now - 40 * day), .untouched, now: now))
        // Nothing left to read is never untouched.
        #expect(try !SmartShelfLogic.matches(
            item(4, read: 5, unread: 0, lastRead: now - 90 * day),
            .untouched,
            now: now
        ))
    }

    @Test func almostFinishedAtEightyPercentWithChaptersLeft() throws {
        #expect(try SmartShelfLogic.matches(item(1, read: 8, unread: 2), .almostFinished, now: now))
        #expect(try !SmartShelfLogic.matches(item(2, read: 7, unread: 3), .almostFinished, now: now))
        #expect(try !SmartShelfLogic.matches(item(3, read: 10, unread: 0), .almostFinished, now: now))
    }

    @Test func shelvesSortForTheirPurpose() throws {
        let items = try [
            item(1, read: 8, unread: 2, lastRead: now - 40 * day),
            item(2, read: 19, unread: 1, lastRead: now - 60 * day),
            item(3, read: 9, unread: 1, lastRead: now - 35 * day),
        ]
        // Closest to the end first.
        #expect(SmartShelfLogic.items(items, .almostFinished, now: now).map(\.id) == [2, 3, 1])
        // Longest forgotten first.
        #expect(SmartShelfLogic.items(items, .untouched, now: now).map(\.id) == [2, 1, 3])
        #expect(SmartShelfLogic.items(items, .untouched, now: now, limit: 1).map(\.id) == [2])
    }

    @Test func eachShelfHasItsSection() {
        for shelf in SmartShelf.allCases {
            #expect(shelf.section.shelf == shelf)
        }
        #expect(LibrarySection.upNext.shelf == nil)
        #expect(LibrarySection.queue.shelf == nil)
    }
}

struct BingeQueueLogicTests {
    @Test func addsOnceRemovesAndMoves() {
        var queue = BingeQueueLogic.adding("a", to: [String]())
        queue = BingeQueueLogic.adding("b", to: queue)
        queue = BingeQueueLogic.adding("a", to: queue)
        #expect(queue == ["a", "b"])
        queue = BingeQueueLogic.adding("c", to: queue)
        #expect(BingeQueueLogic.moving(queue, from: [2], to: 0) == ["c", "a", "b"])
        #expect(BingeQueueLogic.removing("b", from: queue) == ["a", "c"])
    }

    @Test func nextSkipsFinishedSeriesAndWraps() {
        let queue = ["a", "b", "c", "d"]
        let left: Set = ["a", "d"]
        let hasLeft: (String) -> Bool = { left.contains($0) }
        let always: (String) -> Bool = { _ in true }
        let never: (String) -> Bool = { _ in false }
        #expect(BingeQueueLogic.next(after: "b", in: queue, hasChaptersLeft: hasLeft) == "d")
        // After the last, it wraps to the start.
        #expect(BingeQueueLogic.next(after: "d", in: queue, hasChaptersLeft: hasLeft) == "a")
        // Not queued: the first with chapters left.
        #expect(BingeQueueLogic.next(after: "z", in: queue, hasChaptersLeft: hasLeft) == "a")
        // Never the series just finished, and nothing when nothing is left.
        #expect(BingeQueueLogic.next(after: "a", in: ["a"], hasChaptersLeft: always) == nil)
        #expect(BingeQueueLogic.next(after: "a", in: queue, hasChaptersLeft: never) == nil)
    }

    @MainActor
    @Test func storeKeepsQueueRatingsAndBookmarksBySeriesKey() throws {
        let name = "personal-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let store = PersonalStore(defaults: defaults)
        let one = SeriesKey(source: 2, url: "/m/1")
        let two = SeriesKey(source: 2, url: "/m/2")
        store.toggleQueued(one)
        store.toggleQueued(two)
        store.moveQueue(from: [1], to: 0)
        store.setRating(PersonalRating(score: 9, note: "  "), for: one)
        store.addBookmark(PageBookmark(series: one, chapterURL: "/c/1", chapterName: "Ch 1", page: 3, created: 0))
        store.addBookmark(PageBookmark(
            series: one, chapterURL: "/c/1", chapterName: "Ch 1", page: 3, note: "again", created: 1
        ))
        let reloaded = PersonalStore(defaults: defaults)
        #expect(reloaded.queue == [two, one])
        #expect(reloaded.rating(one).score == 9)
        #expect(reloaded.bookmarks(for: one).map(\.note) == ["again"])
        #expect(one.source == 2 && one.url == "/m/1")
        // A cleared rating is dropped.
        reloaded.setRating(PersonalRating(), for: one)
        #expect(reloaded.ratings.isEmpty)
    }
}

struct DownloadCleanupLogicTests {
    private let day: Millis = 86_400_000
    private let now: Millis = 1_800_000_000_000

    private func candidate(
        _ id: Int64,
        read: Bool = true,
        bookmarked: Bool = false,
        daysAgo: Int?
    ) -> DownloadCleanupLogic.Candidate {
        .init(chapterID: id, read: read, bookmarked: bookmarked, lastRead: daysAgo.map { now - Millis($0) * day })
    }

    @Test func deletesReadChaptersOlderThanTheSetting() {
        let candidates = [
            candidate(1, daysAgo: 8),
            candidate(2, daysAgo: 2),
            candidate(3, read: false, daysAgo: 30),
            candidate(4, daysAgo: nil),
            candidate(5, bookmarked: true, daysAgo: 10),
        ]
        #expect(DownloadCleanupLogic.expired(candidates, days: 7, keepBookmarked: true, now: now) == [1])
        #expect(DownloadCleanupLogic.expired(candidates, days: 7, keepBookmarked: false, now: now) == [1, 5])
        #expect(DownloadCleanupLogic.expired(candidates, days: 1, keepBookmarked: false, now: now) == [1, 2, 5])
        #expect(DownloadCleanupLogic.expired(candidates, days: 0, keepBookmarked: false, now: now).isEmpty)
    }
}

struct ReaderPersonalTests {
    @Test func sleepTimerStopsAfterThisChapter() {
        var state = SleepTimerState()
        state.set(minutes: SleepTimerState.chapterEnd, now: Date())
        #expect(state.isOn && state.untilChapterEnd)
        #expect(state.remaining(at: Date()) == nil)
        #expect(state.status(at: Date()) == "Stops after this chapter")
        let fired = state.fireAtChapterEnd()
        #expect(fired && state.fired)
        let firedAgain = state.fireAtChapterEnd()
        #expect(!firedAgain)
        // Carrying on turns it off rather than stopping again at the next chapter.
        state.resume(at: Date())
        #expect(!state.isOn)
        // A clock timer ignores chapter ends.
        state.set(minutes: 15, now: Date())
        let clockFired = state.fireAtChapterEnd()
        #expect(!clockFired)
    }

    @Test func pageBookmarksSortInReadingOrder() {
        let series = SeriesKey(source: 1, url: "/m")
        func mark(_ chapter: String, _ page: Int) -> PageBookmark {
            PageBookmark(series: series, chapterURL: chapter, chapterName: chapter, page: page, created: 0)
        }
        func chapter(_ url: String, order: Int) -> ChapterRecord {
            ChapterRecord(mangaID: 1, chapter: SChapter(url: url, name: url), sourceOrder: order)
        }
        // Source order 0 is the newest chapter.
        let chapters = [chapter("/c2", order: 0), chapter("/c1", order: 1)]
        let sorted = PageBookmarkLogic.sorted(
            [mark("/gone", 0), mark("/c2", 1), mark("/c1", 5), mark("/c1", 2)],
            chapters: chapters
        )
        #expect(sorted.map { "\($0.chapterURL)#\($0.page)" } == ["/c1#2", "/c1#5", "/c2#1", "/gone#0"])
    }

    @Test func releaseGuessNamesTheWeekday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        // Thursdays, a week apart.
        let thursday = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 12)))
        let dates = (0 ..< 6).map { Millis((thursday.timeIntervalSince1970 + Double($0) * 7 * 86400) * 1000) }
        let rhythm = ReleaseRhythmLogic.infer(dates: dates, now: dates[5] + 86_400_000, calendar: calendar)
        #expect(rhythm.summary == "Usually updates on Thursdays")
        // Scattered releases give no confident weekday.
        let scattered: [Millis] = [0, 1, 9, 12, 25, 27].map { Millis($0) * 86_400_000 + dates[0] }
        let loose = ReleaseRhythmLogic.infer(dates: scattered, now: scattered[5] + 86_400_000, calendar: calendar)
        guard case .irregular = loose else {
            Issue.record("Expected an irregular rhythm, got \(loose)")
            return
        }
    }
}
