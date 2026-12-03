import Foundation
import GRDB
import MangaData
import Testing
@testable import Tachiyomi

struct LibraryFilterTests {
    func item(
        _ id: Int64,
        unread: Int = 0,
        read: Int = 0,
        bookmarks: Int = 0,
        status: Int = 1,
        genre: String? = nil,
        source: Int64 = 2
    ) throws -> LibraryManga {
        let row: Row = [
            "_id": id, "source": source, "url": "/m/\(id)", "title": "Manga \(id)", "status": status,
            "favorite": true, "initialized": true, "viewer": 0, "hideTitle": false, "chapter_flags": 0,
            "date_added": 0, "last_update": 0, "update_strategy": 0, "memo": "{}", "genre": genre,
            "unread": unread, "read_count": read, "bookmarks": bookmarks, "total": unread + read,
            "last_read": 0, "latest_fetch": 0, "category_ids": "",
        ]
        return try LibraryManga(row: row)
    }

    @Test func trackedFilterUsesTrackedIDs() throws {
        let items = try [item(1), item(2), item(3)]
        let context = LibraryLogic.Context(trackedIDs: [2])
        #expect(LibraryLogic.filter(items, .init(tracked: 1), context: context).map(\.id) == [2])
        #expect(LibraryLogic.filter(items, .init(tracked: 2), context: context).map(\.id) == [1, 3])
        #expect(LibraryLogic.filter(items, .init(tracked: 1)).isEmpty)
    }

    @Test func downloadedFilterCountsLocalMangaAsDownloaded() throws {
        let items = try [item(1), item(2), item(3, source: LocalSource.sourceID)]
        let context = LibraryLogic.Context(downloadedIDs: [1])
        #expect(LibraryLogic.filter(items, .init(downloaded: 1), context: context).map(\.id) == [1, 3])
        #expect(LibraryLogic.filter(items, .init(downloaded: 2), context: context).map(\.id) == [2])
    }

    @Test func readProgressAndBookmarkedFilters() throws {
        let items = try [
            item(1, unread: 5, read: 0),
            item(2, unread: 3, read: 2, bookmarks: 1),
            item(3, unread: 0, read: 4),
        ]
        // J2K's read progress shares `filterUnread`: 3 not started, 4 in progress.
        #expect(LibraryLogic.filter(items, .init(unread: 3)).map(\.id) == [1])
        #expect(LibraryLogic.filter(items, .init(unread: 4)).map(\.id) == [2])
        #expect(LibraryLogic.filter(items, .init(bookmarked: 1)).map(\.id) == [2])
        #expect(LibraryLogic.filter(items, .init(bookmarked: 2)).map(\.id) == [1, 3])
    }

    @Test func seriesTypeMatchesJ2K() {
        #expect(LibraryLogic.seriesType(genre: "Action, Manhwa", sourceName: "MangaDex") == .manhwa)
        #expect(LibraryLogic.seriesType(genre: "Chinese, Action", sourceName: "MangaDex") == .manhua)
        #expect(LibraryLogic.seriesType(genre: "Comic", sourceName: "MangaDex") == .comic)
        #expect(LibraryLogic.seriesType(genre: "Action", sourceName: "Webtoons.com (EN)") == .webtoon)
        #expect(LibraryLogic.seriesType(genre: "Manga, Long Strip", sourceName: "Toonily") == .manga)
        #expect(LibraryLogic.seriesType(genre: "Action", sourceName: "Toonily") == .manhwa)
        #expect(LibraryLogic.seriesType(genre: nil, sourceName: "MangaDex") == .manga)
    }

    @Test func seriesTypeFilterTreatsWebtoonAsManhwa() throws {
        let items = try [
            item(1, genre: "Action"),
            item(2, genre: "Manhwa"),
            item(3, genre: "Webtoon"),
            item(4, genre: "Manhua"),
        ]
        let context = LibraryLogic.Context(sourceNames: [2: "MangaDex"])
        #expect(LibraryLogic.filter(items, .init(mangaType: 2), context: context).map(\.id) == [2, 3])
        #expect(LibraryLogic.filter(items, .init(mangaType: 3), context: context).map(\.id) == [4])
        #expect(LibraryLogic.filter(items, .init(mangaType: 1), context: context).map(\.id) == [1])
    }

    @Test func activeCountIgnoresQuery() {
        #expect(LibraryLogic.Filters(query: "x").activeCount == 0)
        #expect(LibraryLogic.Filters(unread: 3, downloaded: 2, mangaType: 2).activeCount == 3)
    }

    @Test func barShowsActiveGroupsFirstAndHidesUnavailableOnes() {
        let filters = LibraryLogic.Filters(completed: 2, downloaded: 1)
        let groups = LibraryFilterBar.groups(filters, seriesTypes: [], hasTracking: false, order: "urdcmbt")
        #expect(groups.map(\.key) == ["d", "c", "u", "r", "b"])
        #expect(groups[0].selected == 0)
        #expect(groups[1].selected == 1)

        let withTypes = LibraryFilterBar.groups(.init(), seriesTypes: [.manhua], hasTracking: true, order: "tb")
        #expect(withTypes.map(\.key) == ["t", "b", "u", "r", "d", "c", "m"])
        #expect(withTypes.last?.options == ["Manga", "Manhua"])
    }

    @Test func barTapsWriteJ2KValues() {
        var filters = LibraryLogic.Filters(unread: 1)
        LibraryFilterBar.apply("u", index: 1, seriesTypes: [], to: &filters)
        #expect(filters.unread == 4)
        LibraryFilterBar.apply("r", index: 1, seriesTypes: [], to: &filters)
        #expect(filters.unread == 2)
        LibraryFilterBar.apply("r", index: nil, seriesTypes: [], to: &filters)
        #expect(filters.unread == 0)
        LibraryFilterBar.apply("m", index: 1, seriesTypes: [.manhwa, .comic], to: &filters)
        #expect(filters.mangaType == LibraryLogic.SeriesType.manhwa.rawValue)
        LibraryFilterBar.apply("t", index: 0, seriesTypes: [], to: &filters)
        #expect(filters.tracked == 1)
    }
}

struct UpdateOrderTests {
    func item(_ id: Int64) throws -> LibraryManga {
        let row: Row = [
            "_id": id, "source": 2, "url": "/m/\(id)", "title": "Manga \(id)", "status": 1,
            "favorite": true, "initialized": true, "viewer": 0, "hideTitle": false, "chapter_flags": 0,
            "date_added": 0, "last_update": 0, "update_strategy": 0, "memo": "{}", "genre": nil as String?,
            "unread": 0, "read_count": 0, "bookmarks": 0, "total": 0,
            "last_read": 0, "latest_fetch": 0, "category_ids": "",
        ]
        return try LibraryManga(row: row)
    }

    /// Interrupted background runs take turns: never-checked first, then the oldest check.
    @Test func neverCheckedThenOldestFirst() throws {
        let items = try [item(1), item(2), item(3), item(4)]
        let checked: [Int64: Double] = [1: 300, 2: 100, 4: 200]
        #expect(LibraryUpdateLogic.oldestCheckedFirst(items, checked: checked).map(\.id) == [3, 2, 4, 1])
        #expect(LibraryUpdateLogic.oldestCheckedFirst(items, checked: [:]).map(\.id) == [1, 2, 3, 4])
    }
}
