import Foundation
import GRDB
import MangaCore
import Testing
@testable import MangaData

struct MigrationTests {
    struct Setup {
        let database: AppDatabase
        let old: Int64
        let new: Int64
    }

    func setUp() async throws -> Setup {
        let database = try AppDatabase.inMemory()
        let category = try await database.createCategory(named: "Reading")
        let old = try await database.networkToLocalManga(SManga(url: "/old", title: "Series"), source: 1)
        let oldID = try #require(old.id)
        try await database.setFavorite(mangaID: oldID, true, categories: [#require(category.id)])
        try await database.syncChapters(
            (1 ... 3).reversed().map { SChapter(url: "/old/\($0)", name: "Ch.\($0)") },
            manga: #require(try await database.manga(id: oldID))
        )
        let oldChapters = try await database.chapters(mangaID: oldID)
        let ch1 = try #require(oldChapters.first { $0.chapterNumber == 1 }?.id)
        let ch2 = try #require(oldChapters.first { $0.chapterNumber == 2 }?.id)
        try await database.setRead(chapterIDs: [ch1, ch2], true)
        try await database.setBookmark(chapterIDs: [ch1], true)
        try await database.recordRead(chapterID: ch2, at: 777, timeRead: 9)
        try await database.saveTrack(TrackRecord(mangaID: oldID, syncID: 2, mediaID: 5, title: "Series"))

        // The new source has 1, 2, 2.5 and 3.
        let new = try await database.networkToLocalManga(SManga(url: "/new", title: "Series"), source: 2)
        let newID = try #require(new.id)
        try await database.syncChapters(
            ["3", "2.5", "2", "1"].map { SChapter(url: "/new/\($0)", name: "Chapter \($0)") },
            manga: #require(try await database.manga(id: newID))
        )
        return Setup(database: database, old: oldID, new: newID)
    }

    @Test func migratesChaptersCategoriesTrackingAndReplaces() async throws {
        let setup = try await setUp()
        let (database, oldID, newID) = (setup.database, setup.old, setup.new)
        try await database.migrate(from: oldID, to: newID, replace: true)

        let chapters = try await database.chapters(mangaID: newID)
        func chapter(_ number: Double) -> ChapterRecord? {
            chapters.first { $0.chapterNumber == number }
        }
        #expect(chapter(1)?.read == true)
        #expect(chapter(1)?.bookmark == true)
        #expect(chapter(2)?.read == true)
        // 2.5 has no match and is above the highest read chapter (2), so it stays unread.
        #expect(chapter(2.5)?.read == false)
        #expect(chapter(3)?.read == false)

        let library = try await database.library()
        #expect(library.map(\.id) == [newID])
        #expect(library.first?.categoryIDs.count == 1)
        #expect(try await database.tracks(mangaID: newID).map(\.mediaID) == [5])
        let history = try await database.recentHistory()
        #expect(history.first?.manga.id == newID)
        #expect(history.first?.history.lastRead == 777)
    }

    @Test func copyKeepsBothInTheLibrary() async throws {
        let setup = try await setUp()
        let (database, oldID, newID) = (setup.database, setup.old, setup.new)
        try await database.migrate(from: oldID, to: newID, options: [.chapters], replace: false)
        #expect(try await Set(database.library().map(\.id)) == [oldID, newID])
        #expect(try await database.tracks(mangaID: newID).isEmpty)
    }

    @Test func unmatchedChaptersUpToTheHighestReadAreRead() async throws {
        let setup = try await setUp()
        let (database, oldID, newID) = (setup.database, setup.old, setup.new)
        // Mark old chapter 3 read: then new 2.5 (no match, below 3) becomes read too.
        let three = try #require(try await database.chapters(mangaID: oldID).first { $0.chapterNumber == 3 }?.id)
        try await database.setRead(chapterIDs: [three], true)
        try await database.migrate(from: oldID, to: newID, replace: true)
        let chapters = try await database.chapters(mangaID: newID)
        #expect(chapters.first { $0.chapterNumber == 2.5 }?.read == true)
    }
}
