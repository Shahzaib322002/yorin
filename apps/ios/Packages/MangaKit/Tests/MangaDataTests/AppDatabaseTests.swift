import Foundation
import GRDB
import MangaCore
import Testing
@testable import MangaData

struct AppDatabaseTests {
    let database: AppDatabase

    init() throws {
        database = try .inMemory()
    }

    func insertManga(_ title: String = "Blue Lock", favorite: Bool = false) async throws -> MangaRecord {
        var manga = try await database.networkToLocalManga(SManga(url: "/m/\(title)", title: title), source: 2)
        if favorite, let id = manga.id {
            try await database.setFavorite(mangaID: id, true)
            manga = try #require(try await database.manga(id: id))
        }
        return manga
    }

    func chapters(_ numbers: ClosedRange<Int>) -> [SChapter] {
        numbers.reversed().map { SChapter(url: "/c/\($0)", name: "Ch.\($0)", dateUpload: Int64($0) * 1000) }
    }

    // MARK: Schema

    @Test func createsJ2KTables() async throws {
        let tables = try await database.writer.read { db in
            try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name")
        }
        for table in ["categories", "chapters", "history", "manga_sync", "mangas", "mangas_categories"] {
            #expect(tables.contains(table))
        }
    }

    // MARK: Manga

    @Test func networkToLocalReturnsTheSameRowForTheSameURL() async throws {
        let first = try await database.networkToLocalManga(SManga(url: "/m/1", title: "A"), source: 2)
        let second = try await database.networkToLocalManga(
            SManga(url: "/m/1", title: "Changed", thumbnailURL: "https://img/1.jpg"),
            source: 2
        )
        #expect(first.id == second.id)
        #expect(second.title == "A")
        // A missing thumbnail is filled in for manga outside the library.
        #expect(second.thumbnailURL == "https://img/1.jpg")
        let otherSource = try await database.networkToLocalManga(SManga(url: "/m/1", title: "A"), source: 3)
        #expect(otherSource.id != first.id)
    }

    @Test func detailsKeepFieldsTheSourceLeftOut() async throws {
        let manga = try await insertManga()
        let updated = try #require(try await database.updateDetails(
            mangaID: manga.requiredID(),
            from: SManga(url: "", title: "", author: "Kaneshiro", status: .ongoing)
        ))
        #expect(updated.title == "Blue Lock")
        #expect(updated.author == "Kaneshiro")
        #expect(updated.status == MangaStatus.ongoing.rawValue)
        #expect(updated.initialized)
    }

    // MARK: Library and categories

    @Test func libraryCountsChaptersAndCategories() async throws {
        let manga = try await insertManga(favorite: true)
        let mangaID = try manga.requiredID()
        try await database.syncChapters(chapters(1 ... 5), manga: manga)
        let stored = try await database.chapters(mangaID: mangaID)
        try await database.setRead(chapterIDs: [#require(stored.last?.id)], true)
        try await database.setBookmark(chapterIDs: [#require(stored.first?.id)], true)
        let category = try await database.createCategory(named: "Reading")
        try await database.setCategories(mangaIDs: [mangaID], categoryIDs: [category.requiredID()])

        let library = try await database.library()
        let entry = try #require(library.first)
        #expect(library.count == 1)
        #expect(entry.unread == 4)
        #expect(entry.read == 1)
        #expect(entry.bookmarks == 1)
        #expect(entry.totalChapters == 5)
        #expect(entry.categoryIDs == [category.id])
    }

    @Test func removingFromTheLibraryClearsCategories() async throws {
        let manga = try await insertManga(favorite: true)
        let mangaID = try manga.requiredID()
        let category = try await database.createCategory(named: "Reading")
        try await database.setCategories(mangaIDs: [mangaID], categoryIDs: [category.requiredID()])
        try await database.setFavorite(mangaID: mangaID, false)
        #expect(try await database.library().isEmpty)
        #expect(try await database.categoryIDs(mangaID: mangaID).isEmpty)
    }

    @Test func categoriesKeepTheirOrder() async throws {
        let first = try await database.createCategory(named: "A")
        let second = try await database.createCategory(named: "B")
        #expect(try await database.categories().map(\.name) == ["A", "B"])
        try await database.reorderCategories([second.requiredID(), first.requiredID()])
        #expect(try await database.categories().map(\.name) == ["B", "A"])
        try await database.renameCategory(id: first.requiredID(), to: "Z")
        try await database.deleteCategory(id: second.requiredID())
        #expect(try await database.categories().map(\.name) == ["Z"])
    }

    @Test func categorySortCodesClearButManualOrdersStay() async throws {
        let sorted = try await database.createCategory(named: "A")
        let manual = try await database.createCategory(named: "B")
        try await database.setCategorySort(id: sorted.requiredID(), code: "d")
        try await database.setCategorySort(id: manual.requiredID(), code: "3/1/2")
        #expect(try await database.categories().map(\.mangaOrder) == ["d", "3/1/2"])
        try await database.clearCategorySorts()
        #expect(try await database.categories().map(\.mangaOrder) == ["", "3/1/2"])
    }

    // MARK: Chapter sync

    @Test func syncInsertsNewChaptersWithNumbersAndFetchOrder() async throws {
        let manga = try await insertManga()
        let result = try await database.syncChapters(chapters(1 ... 3), manga: manga, now: 1000)
        #expect(result.added.count == 3)
        let stored = try await database.chapters(mangaID: manga.requiredID())
        #expect(stored.map(\.name) == ["Ch.3", "Ch.2", "Ch.1"])
        #expect(stored.map(\.chapterNumber) == [3, 2, 1])
        // The oldest chapter gets the earliest fetch time.
        #expect(stored.map(\.dateFetch) == [1002, 1001, 1000])
        #expect(try await database.manga(id: manga.requiredID())?.lastUpdate == 3000)
    }

    @Test func syncUpdatesChangesAndRemovesMissingChapters() async throws {
        let manga = try await insertManga()
        try await database.syncChapters(chapters(1 ... 3), manga: manga)
        var updated = chapters(2 ... 4)
        updated[1].name = "Ch.3 (fixed)"
        let result = try await database.syncChapters(updated, manga: manga)
        #expect(result.added.map(\.url) == ["/c/4"])
        #expect(result.removed.map(\.url) == ["/c/1"])
        let stored = try await database.chapters(mangaID: manga.requiredID())
        #expect(stored.map(\.name) == ["Ch.4", "Ch.3 (fixed)", "Ch.2"])
    }

    @Test func reuploadedChaptersKeepReadStateAndAreNotNew() async throws {
        let manga = try await insertManga()
        try await database.syncChapters(chapters(1 ... 2), manga: manga, now: 1000)
        let original = try await database.chapters(mangaID: manga.requiredID())
        try await database.setRead(chapterIDs: original.compactMap(\.id), true)

        // The source replaces chapter 2 with a new URL.
        let replaced = [SChapter(url: "/c/2-new", name: "Ch.2", dateUpload: 2000), chapters(1 ... 1)[0]]
        let result = try await database.syncChapters(replaced, manga: manga, now: 9000)
        // Not reported as new; the old URL is reported as removed, as in J2K (equality by URL).
        #expect(result.added.isEmpty)
        #expect(result.removed.map(\.url) == ["/c/2"])
        let stored = try await database.chapters(mangaID: manga.requiredID())
        let readded = try #require(stored.first { $0.url == "/c/2-new" })
        #expect(readded.read)
        #expect(readded.dateFetch == original.first { $0.url == "/c/2" }?.dateFetch)
    }

    @Test func duplicateReadChaptersCanBeMarkedRead() async throws {
        let manga = try await insertManga()
        try await database.syncChapters(chapters(1 ... 1), manga: manga)
        let first = try await database.chapters(mangaID: manga.requiredID())
        try await database.setRead(chapterIDs: first.compactMap(\.id), true)
        let alternate = [SChapter(url: "/c/1-other-group", name: "Ch.1"), chapters(1 ... 1)[0]]
        let result = try await database.syncChapters(alternate, manga: manga, markDuplicateReadAsRead: true)
        #expect(result.added.isEmpty)
        let stored = try await database.chapters(mangaID: manga.requiredID())
        #expect(stored.filter { !$0.read }.isEmpty)
    }

    @Test func syncWithNoChaptersFails() async throws {
        let manga = try await insertManga()
        await #expect(throws: ChapterSyncError.noChapters) {
            try await database.syncChapters([], manga: manga)
        }
    }

    // MARK: Progress and history

    @Test func markingUnreadResetsProgress() async throws {
        let manga = try await insertManga()
        try await database.syncChapters(chapters(1 ... 1), manga: manga)
        let chapterID = try #require(try await database.chapters(mangaID: manga.requiredID()).first?.id)
        try await database.setProgress(chapterID: chapterID, lastPageRead: 7, pagesLeft: 3, read: false)
        try await database.setRead(chapterIDs: [chapterID], false)
        let chapter = try #require(try await database.chapters(mangaID: manga.requiredID()).first)
        #expect(chapter.lastPageRead == 0)
        #expect(chapter.pagesLeft == 0)
    }

    @Test func historyKeepsTheLatestReadPerMangaAndAddsTime() async throws {
        let blueLock = try await insertManga("Blue Lock")
        let berserk = try await insertManga("Berserk")
        try await database.syncChapters(chapters(1 ... 2), manga: blueLock)
        try await database.syncChapters(chapters(1 ... 1), manga: berserk)
        let blueChapters = try await database.chapters(mangaID: blueLock.requiredID())
        let berserkChapter = try #require(try await database.chapters(mangaID: berserk.requiredID()).first)

        try await database.recordRead(chapterID: blueChapters[1].requiredID(), at: 100, timeRead: 10)
        try await database.recordRead(chapterID: blueChapters[0].requiredID(), at: 300, timeRead: 10)
        try await database.recordRead(chapterID: berserkChapter.requiredID(), at: 200, timeRead: 5)
        try await database.recordRead(chapterID: blueChapters[0].requiredID(), at: 400, timeRead: 20)

        let recent = try await database.recentHistory()
        #expect(recent.map(\.manga.title) == ["Blue Lock", "Berserk"])
        #expect(recent.first?.chapter.url == blueChapters[0].url)
        #expect(recent.first?.history.lastRead == 400)
        #expect(recent.first?.history.timeRead == 30)

        try await database.deleteHistory(mangaID: blueLock.requiredID())
        #expect(try await database.recentHistory().map(\.manga.title) == ["Berserk"])
    }

    @Test func updatesAreChaptersFetchedAfterTheMangaWasAdded() async throws {
        let manga = try await insertManga(favorite: true)
        let added = try #require(try await database.manga(id: manga.requiredID())).dateAdded
        // Chapters that came with the manga are not updates…
        try await database.syncChapters(chapters(1 ... 2), manga: manga, now: added - 10)
        #expect(try await database.recentUpdates().isEmpty)
        // …new ones fetched later are, newest first.
        let current = try #require(try await database.manga(id: manga.requiredID()))
        try await database.syncChapters(chapters(1 ... 4), manga: current, now: added + 1000)
        let updates = try await database.recentUpdates()
        #expect(updates.map(\.chapter.url) == ["/c/4", "/c/3"])
        #expect(updates.first?.manga.title == "Blue Lock")
    }

    @Test func chapterFlagsMatchJ2KBits() {
        var flags = ChapterFlags(rawValue: 0)
        #expect(flags.sortDescending)
        flags.sortDescending = false
        flags.sorting = .uploadDate
        flags.unreadFilter = .only
        flags.bookmarkedFilter = .exclude
        flags.displayNumber = true
        // CHAPTER_SORT_ASC | CHAPTER_SORTING_UPLOAD_DATE | CHAPTER_SHOW_UNREAD
        // | CHAPTER_SHOW_NOT_BOOKMARKED | CHAPTER_DISPLAY_NUMBER
        #expect(flags.rawValue == 0x01 | 0x200 | 0x02 | 0x40 | 0x100000)
        #expect(flags.unreadFilter == .only)
        #expect(flags.downloadedFilter == .all)
    }
}

struct MissingID: Error {}

extension MangaRecord {
    /// The ID, or a test failure: records under test are always inserted.
    func requiredID() throws -> Int64 {
        guard let id else { throw MissingID() }
        return id
    }
}

extension ChapterRecord {
    func requiredID() throws -> Int64 {
        guard let id else { throw MissingID() }
        return id
    }
}

extension CategoryRecord {
    func requiredID() throws -> Int64 {
        guard let id else { throw MissingID() }
        return id
    }
}

struct StatsTests {
    @Test func statsAndClearingTheDatabase() async throws {
        let database = try AppDatabase.inMemory()
        let kept = try await database.networkToLocalManga(SManga(url: "/a", title: "A"), source: 1)
        let keptID = try kept.requiredID()
        try await database.setFavorite(mangaID: keptID, true)
        try await database.syncChapters(
            [SChapter(url: "/a/1", name: "Ch.1")],
            manga: #require(try await database.manga(id: keptID))
        )
        let chapterID = try #require(try await database.chapters(mangaID: keptID).first?.id)
        try await database.recordRead(chapterID: chapterID, at: 10, timeRead: 120_000)
        try await database.saveTrack(TrackRecord(mangaID: keptID, syncID: 2, mediaID: 1, title: "A", score: 80))

        let browsed = try await database.networkToLocalManga(SManga(url: "/b", title: "B"), source: 1)
        let readOutside = try await database.networkToLocalManga(SManga(url: "/c", title: "C"), source: 1)
        try await database.syncChapters([SChapter(url: "/c/1", name: "Ch.1")], manga: readOutside)
        let outsideChapter = try #require(try await database.chapters(mangaID: readOutside.requiredID()).first?.id)
        try await database.recordRead(chapterID: outsideChapter, at: 20)

        let stats = try await database.libraryStats()
        #expect(stats.readDuration == 120_000)
        #expect(stats.trackedManga == 1)
        #expect(stats.meanScore == 80)
        #expect(stats.trackerCounts == [2: 1])

        #expect(try await database.deleteNonLibraryManga() == 1)
        #expect(try await database.manga(id: browsed.requiredID()) == nil)
        // Kept: the library manga and the one with reading history.
        #expect(try await database.manga(id: readOutside.requiredID()) != nil)
    }

    @Test func readingSessionsCarryTheSeriesOldestFirst() async throws {
        let database = try AppDatabase.inMemory()
        let manga = try await database.networkToLocalManga(
            SManga(url: "/a", title: "A", genre: "Action, Drama"), source: 1
        )
        let chapters = [SChapter(url: "/a/1", name: "Ch.1"), SChapter(url: "/a/2", name: "Ch.2")]
        try await database.syncChapters(chapters, manga: manga)
        let ids = try await database.chapters(mangaID: manga.requiredID()).compactMap(\.id)
        try await database.recordRead(chapterID: ids[0], at: 50, timeRead: 1000)
        try await database.recordRead(chapterID: ids[1], at: 20, timeRead: 2000)

        let sessions = try await database.readingSessions()
        #expect(sessions.map(\.lastRead) == [20, 50])
        #expect(sessions.allSatisfy { $0.title == "A" && $0.genre == "Action, Drama" })
        #expect(try await database.readingSessions(since: 30).count == 1)
    }
}

struct TrackSaveTests {
    /// Saving a changed entry (reading progress) replaces it instead of failing on the existing row.
    @Test func savingATrackAgainUpdatesIt() async throws {
        let database = try AppDatabase.inMemory()
        let mangaID = try await database.networkToLocalManga(SManga(url: "/a", title: "A"), source: 1).requiredID()
        var track = try await database.saveTrack(TrackRecord(mangaID: mangaID, syncID: 2, mediaID: 1, title: "A"))
        track.lastChapterRead = 144
        try await database.saveTrack(track)
        let saved = try await database.tracks(mangaID: mangaID)
        #expect(saved.count == 1)
        #expect(saved.first?.lastChapterRead == 144)

        // Binding again (a fresh record for the same manga and tracker) keeps one row.
        try await database.saveTrack(TrackRecord(
            mangaID: mangaID,
            syncID: 2,
            mediaID: 1,
            title: "A",
            lastChapterRead: 150
        ))
        #expect(try await database.tracks(mangaID: mangaID).map(\.lastChapterRead) == [150])
    }
}
