import Foundation
import GRDB
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

@MainActor
struct LibrarySectionsStoreTests {
    private func defaults() -> UserDefaults {
        let name = "sections-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func defaultsShowLeagueSummaryContinueReadingAndQueue() {
        let store = LibrarySectionsStore(defaults: defaults())
        #expect(store.order == LibrarySection.allCases)
        #expect(store.visible == [.league, .summary, .continueReading, .queue])
        #expect(store.upNextDays == 14)
    }

    @Test func togglesAndOrderPersist() {
        let defaults = defaults()
        let store = LibrarySectionsStore(defaults: defaults)
        store.set(.upNext, on: true)
        store.set(.summary, on: false)
        store.set(.league, on: false)
        store.move(fromOffsets: [3], toOffset: 0)
        store.upNextDays = 7
        let reloaded = LibrarySectionsStore(defaults: defaults)
        #expect(Array(reloaded.order.prefix(4)) == [.upNext, .league, .summary, .continueReading])
        #expect(reloaded.visible == [.upNext, .continueReading, .queue])
        #expect(reloaded.upNextDays == 7)
        reloaded.resetToDefaults()
        #expect(LibrarySectionsStore(defaults: defaults).visible == [.league, .summary, .continueReading, .queue])
    }

    @Test func carriesOverTheOldContinueReadingSwitch() {
        let defaults = defaults()
        defaults.set(false, forKey: LibrarySectionsStore.legacyContinueReadingKey)
        #expect(LibrarySectionsStore(defaults: defaults).visible == [.league, .summary, .queue])
    }

    @Test func storedOrderDropsUnknownAndAddsNewSections() {
        // The league goes on top; other new sections at the end.
        #expect(LibrarySectionsStore.parseOrder("upNext,bogus,upNext")
            == [.league, .upNext] + LibrarySection.allCases.filter { $0 != .league && $0 != .upNext })
        #expect(LibrarySectionsStore.parseOrder("summary,league")
            == [.summary, .league] + LibrarySection.allCases.filter { $0 != .summary && $0 != .league })
        #expect(LibrarySectionsStore.parseOrder(nil) == LibrarySection.allCases)
    }
}

struct UpNextLogicTests {
    private let day: Millis = 86_400_000
    private let now: Millis = 1_800_000_000_000

    private func item(_ id: Int64, unread: Int, lastRead: Millis, latestFetch: Millis) throws -> LibraryManga {
        let row: Row = [
            "_id": id, "source": 2, "url": "/m/\(id)", "title": "Manga \(id)", "status": 1,
            "favorite": true, "initialized": true, "viewer": 0, "hideTitle": false, "chapter_flags": 0,
            "date_added": 0, "last_update": 0, "update_strategy": 0, "memo": "{}",
            "unread": unread, "read_count": 1, "bookmarks": 0, "total": unread + 1,
            "last_read": lastRead, "latest_fetch": latestFetch, "category_ids": "",
        ]
        return try LibraryManga(row: row)
    }

    /// `order` is the source order (0 newest).
    private func chapter(_ id: Int64, manga: Int64, order: Int, read: Bool, fetched: Millis) -> ChapterRecord {
        var chapter = ChapterRecord(
            mangaID: manga,
            chapter: SChapter(url: "/c/\(id)", name: "Chapter \(id)"),
            sourceOrder: order
        )
        chapter.id = id
        chapter.read = read
        chapter.dateFetch = fetched
        return chapter
    }

    @Test func candidatesNeedRecentReadingAndNewerFetches() throws {
        let items = try [
            item(1, unread: 2, lastRead: now - 2 * day, latestFetch: now - day), // qualifies
            item(2, unread: 2, lastRead: now - 20 * day, latestFetch: now - day), // read too long ago
            item(3, unread: 0, lastRead: now - day, latestFetch: now), // nothing unread
            item(4, unread: 3, lastRead: now - day, latestFetch: now - 3 * day), // nothing fetched since
            item(5, unread: 3, lastRead: 0, latestFetch: now), // never read
        ]
        #expect(UpNextLogic.candidates(items, now: now, days: 14).map(\.id) == [1])
        #expect(UpNextLogic.candidates(items, now: now, days: 30).map(\.id) == [1, 2])
    }

    @Test func entryOpensAfterTheFurthestReadChapterAndCountsNewOnes() throws {
        let lastRead = now - 2 * day
        let manga = try item(1, unread: 3, lastRead: lastRead, latestFetch: now - day)
        let chapters = [
            chapter(14, manga: 1, order: 0, read: false, fetched: now - day),
            chapter(13, manga: 1, order: 1, read: false, fetched: now - day),
            chapter(12, manga: 1, order: 2, read: false, fetched: now - 10 * day), // older, not new
            chapter(11, manga: 1, order: 3, read: true, fetched: now - 10 * day),
            chapter(10, manga: 1, order: 4, read: true, fetched: now - 10 * day),
        ]
        let entries = UpNextLogic.entries([manga], chapters: [1: chapters], now: now, days: 14)
        #expect(entries.count == 1)
        #expect(entries.first?.next.id == 12)
        #expect(entries.first?.newCount == 2)
        #expect(entries.first?.newestFetch == now - day)
    }

    @Test func entriesSortNewestArrivalsFirstAndSkipThoseWithoutNewUnread() throws {
        let first = try item(1, unread: 1, lastRead: now - 3 * day, latestFetch: now - 2 * day)
        let second = try item(2, unread: 1, lastRead: now - 3 * day, latestFetch: now - day)
        // Its newer fetch is a chapter already read, so nothing is new.
        let third = try item(3, unread: 1, lastRead: now - 3 * day, latestFetch: now - day)
        let chapters: [Int64: [ChapterRecord]] = [
            1: [chapter(101, manga: 1, order: 0, read: false, fetched: now - 2 * day)],
            2: [chapter(201, manga: 2, order: 0, read: false, fetched: now - day)],
            3: [
                chapter(302, manga: 3, order: 0, read: true, fetched: now - day),
                chapter(301, manga: 3, order: 1, read: false, fetched: now - 9 * day),
            ],
        ]
        let entries = UpNextLogic.entries([first, second, third], chapters: chapters, now: now, days: 14)
        #expect(entries.map(\.id) == [2, 1])
    }

    @Test func nextChapterFallsBackToTheFirstUnread() {
        let chapters = [
            chapter(3, manga: 1, order: 0, read: true, fetched: 0),
            chapter(2, manga: 1, order: 1, read: false, fetched: 0),
            chapter(1, manga: 1, order: 2, read: false, fetched: 0),
        ]
        // The newest is read, so nothing follows it; the first unread in reading order is 1.
        #expect(UpNextLogic.nextChapter(in: chapters)?.id == 1)
    }
}
