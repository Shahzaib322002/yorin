import Foundation
import MangaCore
import Testing
@testable import MangaData

struct HabitsDatabaseTests {
    let database: AppDatabase

    init() throws {
        database = try .inMemory()
    }

    private func setUp() async throws -> (manga: MangaRecord, chapters: [Int64]) {
        var manga = try await database.networkToLocalManga(SManga(url: "/m/1", title: "Blue Lock"), source: 2)
        try await database.setFavorite(mangaID: manga.requiredID(), true)
        manga = try #require(try await database.manga(id: manga.requiredID()))
        let chapters = (1 ... 5).reversed().map {
            SChapter(url: "/c/\($0)", name: "Ch.\($0)", dateUpload: Int64($0) * 1000)
        }
        try await database.syncChapters(chapters, manga: manga)
        let ids = try await database.chapters(mangaID: manga.requiredID()).compactMap(\.id)
        return (manga, ids)
    }

    @Test func aChapterFinishesOnceEvenWhenReadAgain() async throws {
        let (_, ids) = try await setUp()
        let first = try await database.setProgress(
            chapterID: ids[0], lastPageRead: 9, pagesLeft: 0, read: true, finishedAt: 1000
        )
        let again = try await database.setProgress(
            chapterID: ids[0], lastPageRead: 9, pagesLeft: 0, read: true, finishedAt: 5000
        )
        #expect(first)
        #expect(!again)
        let finishes = try await database.chapterFinishes(from: 0, to: 10000)
        #expect(finishes.map(\.finishedAt) == [1000])
        #expect(finishes.first?.mangaTitle == "Blue Lock")
    }

    @Test func unfinishedPagesAndBulkMarksAreNotLogged() async throws {
        let (_, ids) = try await setUp()
        try await database.setProgress(chapterID: ids[1], lastPageRead: 3, pagesLeft: 6, read: false, finishedAt: 1000)
        try await database.setRead(chapterIDs: Array(ids[2...]), true)
        try await database.setRead(chapterIDs: [ids[0]], true, finishedAt: 2000)
        #expect(try await database.finishTimes() == [2000])
    }

    @Test func readingTimeAddsUpPerDay() async throws {
        try await database.addReadingTime(["2026-11-13": 60000, "2026-11-14": 30000])
        try await database.addReadingTime(["2026-11-14": 15000])
        #expect(try await database.readingTimes(since: "2026-11-14") == ["2026-11-14": 45000])
    }

    @Test func lastReadOfSeriesWithUnreadChapters() async throws {
        let (manga, ids) = try await setUp()
        try await database.setRead(chapterIDs: [ids[0]], true)
        try await database.recordRead(chapterID: ids[0], at: 1000)
        let series = try await database.seriesLastRead()
        #expect(series.map(\.lastRead) == [1000])
        #expect(series.first?.chapterID == ids[0])
        #expect(series.first?.unread == 4)
        #expect(try await database.seriesLastRead(mangaID: manga.requiredID()).count == 1)
    }
}
