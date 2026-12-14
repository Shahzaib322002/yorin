import Foundation
import GRDB
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

struct SourceSectionsTests {
    let sources = [
        SourceItem(id: 1, name: "Mangahere", lang: "en", supportsLatest: true),
        SourceItem(id: 2, name: "MangaDex", lang: "all", supportsLatest: true),
        SourceItem(id: 3, name: "Bato", lang: "en", supportsLatest: true),
        SourceItem(id: 4, name: "Lector", lang: "es", supportsLatest: false),
        SourceItem(id: 5, name: "Hidden", lang: "en", supportsLatest: false),
    ]

    @Test func groupsLastUsedPinnedThenLanguages() {
        let sections = SourceSections.make(
            sources: sources,
            pinned: ["3"],
            hidden: ["5"],
            languages: ["all", "en"],
            lastUsed: 1
        )
        // The last used source and the pinned one are not repeated under their language, so English is empty and
        // has no section; hidden and disabled sources are left out.
        #expect(sections.map(\.title) == ["Last used", "Pinned", "Multi"])
        #expect(sections[0].sources.map(\.id) == [1])
        #expect(sections[1].sources.map(\.id) == [3])
        #expect(sections[2].sources.map(\.id) == [2])
    }

    @Test func noLastUsedSectionWhenItIsNotVisible() {
        let sections = SourceSections.make(sources: sources, pinned: [], hidden: [], languages: ["en"], lastUsed: 4)
        #expect(sections.first?.title != "Last used")
    }

    @Test func globalSearchPutsPinnedFirstAndCanSearchOnlyPinned() {
        let all = GlobalSearchModel.searchableSources(
            sources, pinned: ["3"], hidden: ["5"], languages: ["all", "en"], onlyPinned: false
        )
        #expect(all.map(\.id) == [3, 2, 1])
        let pinnedOnly = GlobalSearchModel.searchableSources(
            sources, pinned: ["3"], hidden: [], languages: ["all", "en"], onlyPinned: true
        )
        #expect(pinnedOnly.map(\.id) == [3])
    }
}

struct ChapterListTests {
    func chapter(
        _ order: Int,
        number: Double,
        read: Bool = false,
        bookmark: Bool = false,
        upload: Int64 = 0
    ) -> ChapterRecord {
        var record = ChapterRecord(
            mangaID: 1,
            chapter: SChapter(
                url: "/c/\(order)",
                name: "Ch.\(number)",
                dateUpload: upload,
                chapterNumber: Float(number)
            ),
            sourceOrder: order
        )
        record.id = Int64(order + 1)
        record.read = read
        record.bookmark = bookmark
        return record
    }

    var chapters: [ChapterRecord] {
        // Source order 0 is the newest.
        [
            chapter(0, number: 3, upload: 300),
            chapter(1, number: 2, read: true, bookmark: true, upload: 200),
            chapter(2, number: 1, read: true, upload: 100),
        ]
    }

    @Test func sortsNewestFirstBySourceByDefault() {
        #expect(ChapterList.displayed(chapters, flags: ChapterFlags(rawValue: 0)).map(\.sourceOrder) == [0, 1, 2])
    }

    @Test func ascendingAndOtherSortKeys() {
        var flags = ChapterFlags(rawValue: 0)
        flags.sortDescending = false
        #expect(ChapterList.displayed(chapters, flags: flags).map(\.chapterNumber) == [1, 2, 3])
        flags.sorting = .uploadDate
        flags.sortDescending = true
        #expect(ChapterList.displayed(chapters, flags: flags).map(\.dateUpload) == [300, 200, 100])
    }

    @Test func filtersUnreadAndBookmarked() {
        var flags = ChapterFlags(rawValue: 0)
        flags.unreadFilter = .only
        #expect(ChapterList.displayed(chapters, flags: flags).map(\.chapterNumber) == [3])
        flags.unreadFilter = .exclude
        flags.bookmarkedFilter = .only
        #expect(ChapterList.displayed(chapters, flags: flags).map(\.chapterNumber) == [2])
    }

    @Test func nextToReadIsTheOldestUnread() {
        #expect(ChapterList.nextToRead(chapters)?.chapterNumber == 3)
        #expect(ChapterList.hasStarted(chapters))
        let unreadOnly = chapters.map { chapter -> ChapterRecord in
            var copy = chapter
            copy.read = false
            return copy
        }
        #expect(ChapterList.nextToRead(unreadOnly)?.chapterNumber == 1)
        #expect(!ChapterList.hasStarted(unreadOnly))
    }

    @Test func displaysNumbersWhenAsked() {
        var flags = ChapterFlags(rawValue: 0)
        flags.displayNumber = true
        #expect(ChapterList.title(chapter(0, number: 12), flags: flags) == "Chapter 12")
        #expect(ChapterList.title(chapter(0, number: 12.5), flags: flags) == "Chapter 12.5")
        #expect(ChapterList.title(chapter(0, number: 12), flags: ChapterFlags(rawValue: 0)) == "Ch.12.0")
    }
}

struct LibraryLogicTests {
    func item(
        _ id: Int64,
        _ title: String,
        unread: Int = 0,
        status: Int = 1,
        categories: [Int64] = [],
        lastRead: Millis = 0,
        added: Millis = 0
    ) throws -> LibraryManga {
        let row: Row = [
            "_id": id, "source": 2, "url": "/m/\(id)", "title": title, "status": status, "favorite": true,
            "initialized": true, "viewer": 0, "hideTitle": false, "chapter_flags": 0, "date_added": added,
            "last_update": 0, "update_strategy": 0, "memo": "{}", "author": "Author \(title)",
            "unread": unread, "read_count": 0, "bookmarks": 0, "total": unread, "last_read": lastRead,
            "latest_fetch": 0, "category_ids": categories.map(String.init).joined(separator: ","),
        ]
        return try LibraryManga(row: row)
    }

    @Test func filtersUnreadCompletedAndSearch() throws {
        let items = try [
            item(1, "Berserk", unread: 3, status: 1),
            item(2, "Akira", unread: 0, status: 2),
            item(3, "Blue Lock", unread: 1, status: 1),
        ]
        #expect(LibraryLogic.filter(items, .init(unread: 1)).map(\.id) == [1, 3])
        #expect(LibraryLogic.filter(items, .init(unread: 2)).map(\.id) == [2])
        #expect(LibraryLogic.filter(items, .init(completed: 1)).map(\.id) == [2])
        #expect(LibraryLogic.filter(items, .init(query: "b")).map(\.id) == [1, 3])
        #expect(LibraryLogic.filter(items, .init(query: "b -lock")).map(\.id) == [1])
    }

    @Test func sortsByTitleAndInvertedDateSorts() throws {
        let items = try [
            item(1, "Berserk", lastRead: 100),
            item(2, "Akira", lastRead: 300),
            item(3, "Claymore", lastRead: 200),
        ]
        #expect(LibraryLogic.sort(items, by: .title, ascending: true).map(\.id) == [2, 1, 3])
        #expect(LibraryLogic.sort(items, by: .title, ascending: false).map(\.id) == [3, 1, 2])
        // J2K inverts date sorts: "ascending" shows the most recent first.
        #expect(LibraryLogic.sort(items, by: .lastRead, ascending: true).map(\.id) == [2, 3, 1])
    }

    @Test func groupsByCategoryWithDefaultOnlyWhenNeeded() throws {
        var reading = CategoryRecord(name: "Reading", order: 0)
        reading.id = 10
        var later = CategoryRecord(name: "Later", order: 1)
        later.id = 11
        let items = try [item(1, "A", categories: [10]), item(2, "B", categories: [10, 11]), item(3, "C")]

        let groups = LibraryLogic.group(items, categories: [reading, later])
        #expect(groups.map(\.category.name) == ["Default", "Reading", "Later"])
        #expect(groups.map { $0.items.map(\.id) } == [[3], [1, 2], [2]])

        let allCategorized = LibraryLogic.group(Array(items.prefix(2)), categories: [reading, later])
        #expect(allCategorized.map(\.category.name) == ["Reading", "Later"])
        #expect(LibraryLogic.group([], categories: []).map(\.category.name) == ["Default"])
    }

    @Test func categorySortCodesMatchJ2K() {
        // J2K: 'a' + catValue * 2, plus one when descending; last read's catValue is 3.
        #expect(LibraryLogic.categorySortCode(.init(sort: .title, ascending: true)) == "a")
        #expect(LibraryLogic.categorySortCode(.init(sort: .title, ascending: false)) == "b")
        #expect(LibraryLogic.categorySortCode(.init(sort: .lastRead, ascending: true)) == "g")
        #expect(LibraryLogic.categorySortCode(.init(sort: .latestChapter, ascending: false)) == "d")
        #expect(LibraryLogic.categorySortCode(.init(sort: .dateFetched, ascending: true)) == "m")
        for sort in LibrarySort.allCases where sort != .dragAndDrop {
            for ascending in [true, false] {
                let mode = LibraryLogic.SortMode(sort: sort, ascending: ascending)
                #expect(LibraryLogic.categorySort(LibraryLogic.categorySortCode(mode)) == mode)
            }
        }
        // Manual orders and empty codes fall back to the library sort.
        #expect(LibraryLogic.categorySort("12/4/7") == nil)
        #expect(LibraryLogic.categorySort("") == nil)
    }

    @Test func eachCategoryUsesItsOwnSort() throws {
        var reading = CategoryRecord(name: "Reading", order: 0, mangaOrder: "b")
        reading.id = 10
        var later = CategoryRecord(name: "Later", order: 1)
        later.id = 11
        let items = try [
            item(1, "Akira", categories: [10, 11], lastRead: 100),
            item(2, "Berserk", categories: [10, 11], lastRead: 300),
            item(3, "Claymore", lastRead: 200),
        ]
        let groups = LibraryLogic.sorted(
            LibraryLogic.group(items, categories: [reading, later]),
            fallback: .init(sort: .title, ascending: true),
            defaultCode: "g"
        )
        // Reading: title descending; Later: the library sort; Default: its own code.
        #expect(groups.map { $0.items.map(\.id) } == [[3], [2, 1], [1, 2]])
    }
}

struct ReaderNavigationTests {
    @Test func lShapedRegionsMatchJ2K() {
        let nav = TapNavigation.lShaped
        #expect(nav.region(at: CGPoint(x: 0.5, y: 0.1)) == .previous)
        #expect(nav.region(at: CGPoint(x: 0.1, y: 0.5)) == .previous)
        #expect(nav.region(at: CGPoint(x: 0.9, y: 0.5)) == .next)
        #expect(nav.region(at: CGPoint(x: 0.5, y: 0.9)) == .next)
        #expect(nav.region(at: CGPoint(x: 0.5, y: 0.5)) == .menu)
    }

    @Test func inversionFlipsRegions() {
        #expect(TapNavigation.lShaped.region(at: CGPoint(x: 0.9, y: 0.5), inversion: .horizontal) == .previous)
        #expect(TapNavigation.lShaped.region(at: CGPoint(x: 0.5, y: 0.1), inversion: .vertical) == .next)
    }

    @Test func defaultNavigationDependsOnTheViewerAsInJ2K() {
        #expect(TapNavigation.resolved(.default, mode: .rightToLeft) == .rightAndLeft)
        #expect(TapNavigation.resolved(.default, mode: .vertical) == .lShaped)
        #expect(TapNavigation.resolved(.default, mode: .webtoon) == .lShaped)
        #expect(TapNavigation.resolved(.edge, mode: .rightToLeft) == .edge)
    }

    @Test func leftAndRightArePhysicalSides() {
        let left = TapNavigation.rightAndLeft.region(at: CGPoint(x: 0.1, y: 0.5))
        #expect(left == .left)
        // Tapping left goes forward in right-to-left, back in left-to-right.
        #expect(TapNavigation.step(for: left, mode: .rightToLeft) == 1)
        #expect(TapNavigation.step(for: left, mode: .leftToRight) == -1)
        #expect(TapNavigation.step(for: .menu, mode: .leftToRight) == 0)
    }

    @Test func readingModeFallsBackToTheDefault() {
        #expect(ReadingMode.effective(viewerFlags: 0, default: .webtoon) == .webtoon)
        #expect(ReadingMode.effective(viewerFlags: 1, default: .webtoon) == .leftToRight)
        // Other bits in viewer flags (orientation) do not leak into the mode.
        #expect(ReadingMode.effective(viewerFlags: 0x18 | 4, default: .rightToLeft) == .webtoon)
        #expect(ReadingMode.effective(viewerFlags: 0, default: .default) == .rightToLeft)
    }
}

struct DownloadPathsTests {
    @Test func cleansNamesLikeJ2K() {
        #expect(DownloadPaths.validFilename("  Re:Zero / Part 2?  ") == "Re_Zero _ Part 2_")
        #expect(DownloadPaths.validFilename("...") == "(invalid)")
        #expect(DownloadPaths.validFilename(String(repeating: "a", count: 300)).count == 240)
    }

    @Test func chapterFoldersIncludeTheScanlator() {
        var chapter = ChapterRecord(mangaID: 1, chapter: SChapter(url: "/c/1", name: "Ch. 1"), sourceOrder: 0)
        #expect(DownloadPaths.chapterDirectoryName(chapter) == "Ch. 1")
        chapter.scanlator = "Group"
        #expect(DownloadPaths.chapterDirectoryName(chapter) == "Group_Ch. 1")
    }

    @Test func detectsImageTypes() {
        #expect(DownloadManager.fileExtension(for: Data([0x89, 0x50, 0x4E, 0x47, 0, 0])) == "png")
        #expect(DownloadManager.fileExtension(for: Data([0x47, 0x49, 0x46, 0x38])) == "gif")
        let webp: [UInt8] = [0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50]
        #expect(DownloadManager.fileExtension(for: Data(webp)) == "webp")
        #expect(DownloadManager.fileExtension(for: Data([0xFF, 0xD8, 0xFF])) == "jpg")
    }
}

struct RecentsLogicTests {
    func manga(_ id: Int64, _ title: String, favorite: Bool = true) -> MangaRecord {
        var record = MangaRecord(source: 2, manga: SManga(url: "/m/\(id)", title: title))
        record.id = id
        record.favorite = favorite
        return record
    }

    /// `order` is the source order: 0 is the newest chapter.
    func chapter(_ id: Int64, manga: Int64, order: Int = 0, fetched: Millis = 0, read: Bool = false) -> ChapterRecord {
        var record = ChapterRecord(
            mangaID: manga,
            chapter: SChapter(url: "/c/\(id)", name: "Ch.\(id)"),
            sourceOrder: order
        )
        record.id = id
        record.dateFetch = fetched
        record.read = read
        return record
    }

    func read(_ chapter: ChapterRecord, _ manga: MangaRecord, at time: Millis) -> HistoryEntry {
        HistoryEntry(history: HistoryRecord(chapterID: chapter.id ?? 0, lastRead: time), chapter: chapter, manga: manga)
    }

    var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    @Test func updatesFoldEachMangasChaptersPerDay() {
        let day: Millis = 86_400_000
        let one = manga(1, "A")
        let updates = [
            UpdateEntry(chapter: chapter(11, manga: 1, order: 1, fetched: 10 * day + 5), manga: one),
            UpdateEntry(chapter: chapter(12, manga: 1, order: 0, fetched: 10 * day + 6), manga: one),
            UpdateEntry(chapter: chapter(13, manga: 1, order: 2, fetched: 9 * day), manga: one),
            UpdateEntry(chapter: chapter(21, manga: 2, fetched: 10 * day + 9), manga: manga(2, "B")),
        ]
        let sections = RecentsLogic.sections(
            type: .updates,
            input: .init(updates: updates),
            query: "",
            calendar: utc,
            now: RecentsLogic.date(20 * day)
        )
        #expect(sections.map(\.items.count) == [2, 1])
        let first = sections[0].items
        #expect(first.map(\.manga.id) == [2, 1])
        // Newest chapter on top, the other one of that day folded under it.
        #expect(first[1].chapter?.id == 12)
        #expect(first[1].extra.map(\.chapter.id) == [11])
        #expect(RecentsLogic.body(first[1], expanded: false).hasSuffix("and 1 more"))
    }

    @Test func finishedChapterShowsTheNextOne() {
        let one = manga(1, "A")
        let chapters = [
            chapter(3, manga: 1, order: 0),
            chapter(2, manga: 1, order: 1, read: true),
            chapter(1, manga: 1, order: 2, read: true),
        ]
        let input = RecentsLogic.Input(history: [read(chapters[1], one, at: 100)], chapters: [1: chapters])
        let items = RecentsLogic.latestPerManga(input)
        #expect(items.first?.chapter?.id == 3)
        #expect(items.first?.lastReadChapter?.id == 2)

        // Nothing left to read: the manga drops out of "continue reading".
        let done = RecentsLogic.Input(
            history: [read(chapters[1], one, at: 100)],
            chapters: [1: Array(chapters.dropFirst())]
        )
        #expect(RecentsLogic.latestPerManga(done).isEmpty)
    }

    @Test func groupedHasJ2KsBlocksWithOneRowPerManga() {
        let input = RecentsLogic.Input(
            history: [read(chapter(1, manga: 1), manga(1, "A"), at: 100)],
            updates: [
                UpdateEntry(chapter: chapter(2, manga: 1, fetched: 200), manga: manga(1, "A")),
                UpdateEntry(chapter: chapter(3, manga: 2, fetched: 50), manga: manga(2, "B")),
            ],
            added: [{ var record = manga(4, "D"); record.dateAdded = 10; return record }()]
        )
        let sections = RecentsLogic.sections(type: .grouped, input: input, query: "")
        #expect(sections.map(\.kind) == [.newChapters, .newAdditions])
        #expect(sections[0].items.compactMap(\.chapter?.id) == [2, 3])
        #expect(RecentsLogic.sections(type: .grouped, input: input, query: "b").flatMap(\.items).map(\.manga.id) == [2])
    }

    @Test func historyGroupsAMangasReadsInAWeek() {
        let day: Millis = 86_400_000
        let one = manga(1, "A")
        let history = [
            read(chapter(1, manga: 1, order: 1), one, at: 3 * day),
            read(chapter(2, manga: 1, order: 0), one, at: 3 * day + 10),
        ]
        let items = RecentsLogic.historyItems(.init(history: history), calendar: utc)
        #expect(items.count == 1)
        #expect(items[0].chapter?.id == 2)
        #expect(items[0].extra.map(\.chapter.id) == [1])
    }

    @Test func historyHasDayHeadersAndJ2KsGroupings() {
        let day: Millis = 86_400_000
        let one = manga(1, "A")
        let two = manga(2, "B")
        let history = [
            read(chapter(1, manga: 1, order: 2), one, at: 18 * day + 10),
            read(chapter(2, manga: 1, order: 1), one, at: 19 * day + 10),
            read(chapter(3, manga: 1, order: 0), one, at: 19 * day + 20),
            read(chapter(4, manga: 2), two, at: 19 * day + 15),
        ]
        func sections(_ grouping: RecentsHistoryGrouping) -> [RecentSection] {
            RecentsLogic.sections(
                type: .history,
                input: .init(history: history),
                query: "",
                options: .init(historyGrouping: grouping),
                calendar: utc,
                now: RecentsLogic.date(19 * day + 100)
            )
        }
        let byDay = sections(.byDay)
        #expect(byDay.map(\.title) == ["Today", "Yesterday"])
        #expect(byDay.map { $0.items.compactMap(\.chapter?.id) } == [[3, 4], [1]])
        #expect(byDay[0].items[0].extra.map(\.chapter.id) == [2])

        // By series folds everything into one row per manga, under its latest day.
        #expect(sections(.bySeries).map { $0.items.map(\.extra.count) } == [[2, 0]])
        // Never: one row per chapter.
        #expect(sections(.never).flatMap(\.items).count == 4)
    }

    @Test func showReadKeepsFinishedMangaInAll() {
        let one = manga(1, "A")
        let chapters = [chapter(2, manga: 1, order: 0, read: true), chapter(1, manga: 1, order: 1, read: true)]
        let input = RecentsLogic.Input(history: [read(chapters[0], one, at: 100)], chapters: [1: chapters])
        #expect(RecentsLogic.sections(type: .all, input: input, query: "").isEmpty)
        let shown = RecentsLogic.sections(type: .all, input: input, query: "", options: .init(showRead: true))
        #expect(shown.flatMap(\.items).compactMap(\.chapter?.id) == [2])
    }

    @Test func updatesGroupingModes() {
        let day: Millis = 86_400_000
        func update(_ id: Int64, manga mangaID: Int64, fetched: Millis) -> UpdateEntry {
            UpdateEntry(
                chapter: chapter(id, manga: mangaID, order: Int(10 - id), fetched: fetched),
                manga: manga(mangaID, "M\(mangaID)")
            )
        }
        // Days 20 and 21 share a week; day 30 is a later one.
        let updates = [
            update(1, manga: 1, fetched: 20 * day + 10),
            update(2, manga: 1, fetched: 20 * day + 20),
            update(3, manga: 1, fetched: 21 * day + 10),
            update(5, manga: 1, fetched: 30 * day + 10),
            update(4, manga: 2, fetched: 21 * day + 15),
        ]
        func sections(_ grouping: RecentsHistoryGrouping) -> [RecentSection] {
            RecentsLogic.updateSections(
                updates, byFetched: true, grouping: grouping, calendar: utc, now: RecentsLogic.date(40 * day)
            )
        }
        // By day: per manga and day.
        let byDay = sections(.byDay)
        #expect(byDay.map { $0.items.map(\.extra.count) } == [[0], [0, 0], [1]])
        // By week: manga 1 folds days 20 and 21 into the row of day 21.
        let byWeek = sections(.byWeek)
        #expect(byWeek.map { $0.items.compactMap(\.chapter?.id) } == [[5], [4, 3]])
        let folded: [Int64] = byWeek[1].items[1].extra.compactMap(\.chapter.id).sorted()
        #expect(folded == [1, 2])
        // By series: one row per manga, under its newest chapter's day.
        let bySeries = sections(.bySeries)
        #expect(bySeries.map { $0.items.compactMap(\.chapter?.id) } == [[5], [4]])
        #expect(bySeries[0].items[0].extra.count == 3)
        // Never: every chapter its own row.
        let never = sections(.never)
        #expect(never.flatMap(\.items).count == 5)
        #expect(never.flatMap(\.items).allSatisfy { $0.extra.isEmpty })
    }

    @Test func updatesSortByUploadUnlessByFetchTime() {
        func update(_ id: Int64, manga mangaID: Int64, fetched: Millis, uploaded: Millis) -> UpdateEntry {
            var record = chapter(id, manga: mangaID, fetched: fetched)
            record.dateUpload = uploaded
            return UpdateEntry(chapter: record, manga: manga(mangaID, "M\(mangaID)"))
        }
        let updates = [update(1, manga: 1, fetched: 10, uploaded: 500), update(2, manga: 2, fetched: 20, uploaded: 100)]
        let order = { (byFetched: Bool) in
            RecentsLogic.updateSections(updates, byFetched: byFetched, calendar: utc, now: RecentsLogic.date(30))
                .flatMap(\.items).map(\.manga.id)
        }
        #expect(order(false) == [1, 2])
        #expect(order(true) == [2, 1])
        #expect(!RecentsLogic.body(
            RecentsLogic.updateSections(updates, calendar: utc, now: Date())[0].items[0],
            expanded: false,
            showUpdatedTime: false
        ).contains("Fetched"))
    }

    @Test func downloadButtonOptionsMatchJ2K() {
        #expect(!RecentsDownloadButtons.none.shows(read: false, downloaded: true))
        #expect(RecentsDownloadButtons.onlyUnread.shows(read: false, downloaded: false))
        #expect(!RecentsDownloadButtons.onlyUnread.shows(read: true, downloaded: true))
        #expect(RecentsDownloadButtons.unreadOrDownloaded.shows(read: true, downloaded: true))
        #expect(!RecentsDownloadButtons.onlyDownloaded.shows(read: false, downloaded: false))
        #expect(RecentsDownloadButtons.all.shows(read: true, downloaded: false))
    }
}

struct RecentsTitleTests {
    @Test func todayYesterdayThenDate() throws {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(RecentsLogic.title(for: calendar.startOfDay(for: now), calendar: calendar, now: now) == "Today")
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: now))
        #expect(RecentsLogic.title(for: yesterday, calendar: calendar, now: now) == "Yesterday")
        let recent = try #require(calendar.date(byAdding: .day, value: -5, to: now))
        #expect(RecentsLogic.title(for: recent, calendar: calendar, now: now) == recent.formatted(
            .dateTime.weekday(.wide)
        ))
        let older = try #require(calendar.date(byAdding: .day, value: -10, to: now))
        #expect(RecentsLogic.title(for: older, calendar: calendar, now: now) == older.formatted(
            .dateTime.weekday(.wide).month(.wide).day()
        ))
    }
}

struct LibraryUpdateLogicTests {
    func item(
        _ id: Int64,
        status: Int = 1,
        unread: Int = 0,
        read: Int = 0,
        total: Int = 0,
        onlyOnce: Bool = false,
        initialized: Bool = true,
        categories: [Int64] = []
    ) throws -> LibraryManga {
        let row: Row = [
            "_id": id, "source": 2, "url": "/m/\(id)", "title": "M\(id)", "status": status, "favorite": true,
            "initialized": initialized, "viewer": 0, "hideTitle": false, "chapter_flags": 0, "date_added": 0,
            "last_update": 0, "update_strategy": onlyOnce ? 1 : 0, "memo": "{}",
            "unread": unread, "read_count": read, "bookmarks": 0, "total": total, "last_read": 0,
            "latest_fetch": 0, "category_ids": categories.map(String.init).joined(separator: ","),
        ]
        return try LibraryManga(row: row)
    }

    @Test func appliesJ2KRestrictions() throws {
        let items = try [
            item(1, status: 2), // completed
            item(2, unread: 3, read: 1, total: 4), // has unread
            item(3, read: 0, total: 5), // not started
            item(4, read: 5, total: 5), // fully read, ongoing
            item(5, onlyOnce: true), // only fetch once
        ]
        let all = Set(UpdateRestriction.allCases.map(\.rawValue))
        #expect(LibraryUpdateLogic.candidates(items, restrictions: all).map(\.id) == [4])
        // "Only fetch once" always applies; the others only when enabled.
        #expect(LibraryUpdateLogic.candidates(items, restrictions: []).map(\.id) == [1, 2, 3, 4])
    }

    @Test func limitsToOneCategory() throws {
        let items = try [item(1, categories: [10]), item(2)]
        #expect(LibraryUpdateLogic.candidates(items, restrictions: [], categoryID: 10).map(\.id) == [1])
        #expect(LibraryUpdateLogic.candidates(items, restrictions: [], categoryID: 0).map(\.id) == [2])
    }

    @Test func summarisesNewChapters() {
        #expect(LibraryUpdateLogic.summary([("A", 0)]) == nil)
        let summary = LibraryUpdateLogic.summary([("A", 2), ("B", 0), ("C", 1)])
        #expect(summary?.title == "3 new chapters")
        #expect(summary?.body == "A (2), C (1)")
    }
}

struct AniListTests {
    @Test func scoreConversionsMatchJ2K() {
        #expect(AniListScoreFormat.point10.score(forIndex: 7) == 70)
        #expect(AniListScoreFormat.point5.score(forIndex: 3) == 50)
        #expect(AniListScoreFormat.point5.display(50) == "3 ★")
        #expect(AniListScoreFormat.point3.score(forIndex: 3) == 85)
        #expect(AniListScoreFormat.point3.display(85) == "😊")
        #expect(AniListScoreFormat.point10Decimal.display(85) == "8.5")
        #expect(AniListScoreFormat.point5.index(forScore: 70) == 4)
        #expect(AniListScoreFormat.point100.choices.count == 101)
    }

    @Test func statusesMapToAPINames() {
        #expect(AniListStatus.planToRead.apiName == "PLANNING")
        #expect(AniListStatus(apiName: "REPEATING") == .rereading)
        #expect(AniListStatus(apiName: "UNKNOWN") == .reading)
        #expect(AniListStatus.ordered.first == .reading)
    }

    @Test func readsTheTokenFromTheRedirect() throws {
        let url =
            try #require(
                URL(string: "tachiyomi-ios://anilist-auth#access_token=abc.def&token_type=Bearer&expires_in=31536000")
            )
        #expect(AniListAPI.token(fromRedirect: url) == "abc.def")
        #expect(AniListAPI.authorizeURL.absoluteString.contains("client_id=56585"))
        #expect(AniListAPI.authorizeURL.absoluteString.contains("response_type=token"))
    }

    @Test func readingRaisesProgressAndCompletes() {
        let track = TrackRecord(
            mangaID: 1,
            syncID: 2,
            mediaID: 9,
            title: "T",
            lastChapterRead: 3,
            totalChapters: 5,
            status: AniListStatus.planToRead.rawValue
        )
        #expect(TrackingManager.progressed(track, chapter: 2) == nil)
        let reading = TrackingManager.progressed(track, chapter: 4.5)
        #expect(reading?.lastChapterRead == 4)
        #expect(reading?.status == AniListStatus.reading.rawValue)
        #expect((reading?.startDate ?? 0) > 0)
        let done = TrackingManager.progressed(track, chapter: 5)
        #expect(done?.status == AniListStatus.completed.rawValue)
        #expect((done?.finishDate ?? 0) > 0)
    }

    @Test func fuzzyDatesRoundTrip() {
        let date = FuzzyDate(year: 2024, month: 3, day: 9)
        #expect(FuzzyDate.from(millis: date.millis) == date)
        #expect(FuzzyDate.from(millis: 0) == nil)
        #expect(FuzzyDate.from(millis: -1) == FuzzyDate())
    }
}

struct SecurityAndSettingsTests {
    @Test func locksAfterTheChosenTimeAway() {
        let away = Date(timeIntervalSince1970: 1000)
        func lock(_ minutes: Int, after seconds: Double, enabled: Bool = true) -> Bool {
            SecurityGate.shouldLock(
                enabled: enabled,
                lockAfterMinutes: minutes,
                awaySince: away,
                now: away.addingTimeInterval(seconds)
            )
        }
        #expect(lock(0, after: 1))
        #expect(!lock(5, after: 60))
        #expect(lock(5, after: 301))
        #expect(!lock(-1, after: 10000))
        #expect(!lock(0, after: 1, enabled: false))
    }

    @Test func everySettingsSectionIsSearchable() {
        #expect(SettingsView.Section.allCases.allSatisfy { !$0.searchTerms.isEmpty })
        #expect(SettingsView.Section.security.searchTerms.contains("Require unlock"))
    }

    @Test func formatsDatesWithAPattern() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = try #require(calendar.date(from: DateComponents(year: 2024, month: 3, day: 9)))
        #expect(formattedDate(date, pattern: "yyyy-MM-dd") == "2024-03-09")
        #expect(!formattedDate(date, pattern: "").isEmpty)
    }
}

struct AutomaticBackupTests {
    @Test func dueAfterTheIntervalOrWhenNeverRun() {
        let last = Date(timeIntervalSince1970: 0)
        #expect(AutomaticBackups.isDue(interval: 12, last: nil))
        #expect(!AutomaticBackups.isDue(interval: 12, last: last, now: last.addingTimeInterval(3600)))
        #expect(AutomaticBackups.isDue(interval: 12, last: last, now: last.addingTimeInterval(12 * 3600)))
        #expect(!AutomaticBackups.isDue(interval: 0, last: nil))
    }

    @Test func prunesOnlyOurOldestBackups() {
        let folder = URL(fileURLWithPath: "/tmp/backups")
        let files = [
            "tachiyomi_2026-11-01_10-00.tachibk", "tachiyomi_2026-11-03_10-00.tachibk",
            "tachiyomi_2026-11-02_10-00.tachibk", "eu.kanade.tachiyomi.j2k_2026-08-11_11-19.tachibk", "notes.txt",
        ].map { folder.appendingPathComponent($0) }
        let pruned = AutomaticBackups.toPrune(files, keep: 2).map(\.lastPathComponent)
        #expect(pruned == ["tachiyomi_2026-11-01_10-00.tachibk"])
    }

    @Test @MainActor func writesBackupsIntoTheFolderAndKeepsTheNewest() async throws {
        let app = AppModel.preview()
        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        let backups = AutomaticBackups(defaults: defaults)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        backups.setFolder(folder)
        let manga = try await app.database.networkToLocalManga(SManga(url: "/m", title: "M"), source: 1)
        try await app.database.setFavorite(mangaID: #require(manga.id), true)

        let file = try await backups.backUpNow(app: app)
        #expect(file.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
        let restored = try Backup.decode(backups.read(file))
        #expect(restored.manga.map(\.title) == ["M"])
        #expect(backups.backups().count == 1)
        #expect(backups.lastBackup != nil)
    }
}
