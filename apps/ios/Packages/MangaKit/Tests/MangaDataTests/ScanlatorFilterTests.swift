import Foundation
import MangaCore
import Testing
@testable import MangaData

struct ScanlatorFilterTests {
    func chapter(_ order: Int, scanlator: String?, read: Bool = false) -> ChapterRecord {
        var record = ChapterRecord(
            mangaID: 1,
            chapter: SChapter(url: "/c/\(order)", name: "Ch.\(order)", scanlator: scanlator),
            sourceOrder: order
        )
        record.id = Int64(order + 1)
        record.read = read
        return record
    }

    @Test func encodesAsJ2KBracketsAndBack() {
        let stored = ScanlatorFilter.encode(["Beta Scans", "Alpha"])
        #expect(stored == "[Alpha][Beta Scans]")
        #expect(ScanlatorFilter.decode(stored) == ["Alpha", "Beta Scans"])
        #expect(ScanlatorFilter.encode([]) == nil)
        #expect(ScanlatorFilter.decode(nil).isEmpty)
        #expect(ScanlatorFilter.decode("Solo") == ["Solo"])
    }

    @Test func hidesOnlyExcludedScanlatorsAndKeepsUnnamedChapters() {
        let chapters = [
            chapter(0, scanlator: "Alpha"),
            chapter(1, scanlator: "Beta"),
            chapter(2, scanlator: nil),
            chapter(3, scanlator: " "),
        ]
        let visible = ScanlatorFilter.visible(chapters, excluded: ["Beta"])
        #expect(visible.map(\.sourceOrder) == [0, 2, 3])
        #expect(ScanlatorFilter.scanlators(in: chapters) == ["Alpha", "Beta"])
    }

    @Test func keepsTheChapterBeingRead() {
        var manga = MangaRecord(source: 1, manga: SManga(url: "/m", title: "M"))
        manga.excludedScanlators = ["Beta"]
        let chapters = [chapter(0, scanlator: "Alpha"), chapter(1, scanlator: "Beta"), chapter(2, scanlator: "Beta")]
        let visible = ScanlatorFilter.visible(chapters, manga: manga, keeping: 2)
        #expect(visible.map(\.sourceOrder) == [0, 1])
    }
}

struct ScanlatorFilterDatabaseTests {
    let database: AppDatabase

    init() throws {
        database = try .inMemory()
    }

    func libraryManga() async throws -> MangaRecord {
        let manga = try await database.networkToLocalManga(SManga(url: "/m/1", title: "Berserk"), source: 2)
        let mangaID = try #require(manga.id)
        try await database.setFavorite(mangaID: mangaID, true)
        try await database.syncChapters(
            [
                SChapter(url: "/c/3", name: "Ch.3", scanlator: "Beta"),
                SChapter(url: "/c/2", name: "Ch.2", scanlator: "Alpha"),
                SChapter(url: "/c/1", name: "Ch.1"),
            ],
            manga: #require(try await database.manga(id: mangaID))
        )
        return try #require(try await database.manga(id: mangaID))
    }

    @Test func persistsExcludedScanlatorsPerManga() async throws {
        let manga = try await libraryManga()
        let mangaID = try #require(manga.id)
        try await database.setExcludedScanlators(["Beta"], mangaID: mangaID)
        #expect(try await database.manga(id: mangaID)?.excludedScanlators == ["Beta"])
        #expect(try await database.manga(id: mangaID)?.filteredScanlators == "[Beta]")
        try await database.setExcludedScanlators([], mangaID: mangaID)
        #expect(try await database.manga(id: mangaID)?.filteredScanlators == nil)
    }

    @Test func libraryUnreadSkipsExcludedScanlators() async throws {
        let manga = try await libraryManga()
        let mangaID = try #require(manga.id)
        #expect(try await database.library().first?.unread == 3)
        try await database.setExcludedScanlators(["Beta"], mangaID: mangaID)
        let entry = try #require(try await database.library().first)
        #expect(entry.unread == 2)
        #expect(entry.totalChapters == 3)
    }

    @Test func backupCarriesExcludedScanlators() async throws {
        let manga = try await libraryManga()
        try await database.setExcludedScanlators(["Alpha", "Beta"], mangaID: #require(manga.id))
        let backup = try await database.createBackup()
        #expect(backup.manga.first?.excludedScanlators == ["Alpha", "Beta"])

        let decoded = try Backup.decode(backup.encoded())
        let fresh = try AppDatabase.inMemory()
        try await fresh.restore(decoded)
        #expect(try await fresh.library().first?.manga.excludedScanlators == ["Alpha", "Beta"])
    }
}
