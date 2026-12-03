import Foundation
import MangaCore
import Testing
@testable import MangaData

/// Recents' history and updates page through the database (J2K's endless Recents).
struct RecentsPagingTests {
    let database: AppDatabase

    init() throws {
        database = try .inMemory()
    }

    func insertManga(_ title: String, favorite: Bool = false) async throws -> MangaRecord {
        var manga = try await database.networkToLocalManga(SManga(url: "/m/\(title)", title: title), source: 2)
        if favorite, let id = manga.id {
            try await database.setFavorite(mangaID: id, true)
            manga = try #require(try await database.manga(id: id))
        }
        return manga
    }

    func chapters(_ count: Int) -> [SChapter] {
        (1 ... count).reversed().map { SChapter(url: "/c/\($0)", name: "Ch.\($0)") }
    }

    /// Every page in turn, until a short one.
    func allPages<T>(_ size: Int, _ page: (Int) async throws -> [T]) async throws -> [[T]] {
        var pages: [[T]] = []
        while true {
            let next = try await page(pages.count * size)
            pages.append(next)
            if next.count < size {
                return pages
            }
        }
    }

    @Test func historyPagesCoverEveryReadOnceInAStableOrder() async throws {
        let manga = try await insertManga("Blue Lock")
        try await database.syncChapters(chapters(23), manga: manga)
        let ids = try await database.chapters(mangaID: manga.requiredID()).map { try $0.requiredID() }
        // Many reads share a time: ties go to the higher chapter row, every time.
        for (index, id) in ids.enumerated() {
            try await database.recordRead(chapterID: id, at: Millis(1000 + index / 4))
        }
        let pages = try await allPages(5) { offset in
            try await database.historyUngrouped(limit: 5, offset: offset)
        }
        let paged = pages.flatMap(\.self)
        #expect(pages.count == 5)
        #expect(paged.count == ids.count)
        #expect(Set(paged.map(\.chapter.id)).count == ids.count)
        let whole = try await database.historyUngrouped(limit: 100)
        #expect(paged.map(\.chapter.id) == whole.map(\.chapter.id))
        let keys = whole.map { ($0.history.lastRead, $0.chapter.id ?? 0) }
        #expect(zip(keys, keys.dropFirst()).allSatisfy { $0.0 > $1.0 || ($0.0 == $1.0 && $0.1 > $1.1) })
    }

    @Test func historyIsNoLongerCappedAtFiveHundred() async throws {
        let manga = try await insertManga("Berserk")
        try await database.syncChapters(chapters(620), manga: manga)
        for (index, chapter) in try await database.chapters(mangaID: manga.requiredID()).enumerated() {
            try await database.recordRead(chapterID: chapter.requiredID(), at: Millis(10 + index))
        }
        let pages = try await allPages(100) { offset in
            try await database.historyUngrouped(limit: 100, offset: offset)
        }
        #expect(pages.flatMap(\.self).count == 620)
        #expect(try await database.historyUngrouped(limit: 100, offset: 600).count == 20)
    }

    @Test func historySearchRunsInTheDatabase() async throws {
        let blueLock = try await insertManga("Blue Lock")
        let berserk = try await insertManga("Berserk")
        let percent = try await insertManga("100% Rest")
        for manga in [blueLock, berserk, percent] {
            try await database.syncChapters(chapters(3), manga: manga)
        }
        var time: Millis = 1
        for manga in [blueLock, berserk, percent] {
            for chapter in try await database.chapters(mangaID: manga.requiredID()) {
                try await database.recordRead(chapterID: chapter.requiredID(), at: time)
                time += 1
            }
        }
        // Old reads beyond the first page are found too, case-insensitively.
        let found = try await database.historyUngrouped(limit: 2, query: "blue")
        #expect(found.map(\.manga.title) == ["Blue Lock", "Blue Lock"])
        #expect(try await database.historyUngrouped(limit: 10, offset: 2, query: "BLUE").count == 1)
        // LIKE wildcards in the search are taken literally.
        #expect(try await database.historyUngrouped(query: "0%").map(\.manga.title) == Array(
            repeating: "100% Rest",
            count: 3
        ))
        #expect(try await database.historyUngrouped(query: "_").isEmpty)
    }

    @Test func updatesPageStablyAndSearch() async throws {
        let manga = try await insertManga("Blue Lock", favorite: true)
        let other = try await insertManga("Berserk", favorite: true)
        let added = try #require(try await database.manga(id: manga.requiredID())).dateAdded
        // All fetched in the same instant: the order still never changes between pages.
        try await database.syncChapters(chapters(12), manga: manga, now: added + 1000)
        try await database.syncChapters(chapters(3), manga: other, now: added + 1000)
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE chapters SET date_fetch = ?", arguments: [added + 1000])
        }
        let pages = try await allPages(4) { offset in
            try await database.recentUpdates(limit: 4, offset: offset)
        }
        let paged = pages.flatMap(\.self).map(\.chapter.id)
        #expect(paged.count == 15)
        #expect(Set(paged).count == 15)
        #expect(paged == paged.sorted { ($0 ?? 0) > ($1 ?? 0) })
        #expect(try await database.recentUpdates(query: "bers").map(\.manga.title) == Array(
            repeating: "Berserk",
            count: 3
        ))
        #expect(try await database.recentlyAdded(query: "lock").map(\.title) == ["Blue Lock"])
    }
}
