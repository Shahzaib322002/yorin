import Foundation
import GRDB
import Testing
@testable import MangaData

struct NovelSchemaTests {
    private func changes(_ db: AppDatabase, entity: String) async throws -> [String: Int64] {
        try await db.writer.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT key, field, updated_at FROM novel_sync_changes WHERE entity = ?",
                arguments: [entity]
            )
            return Dictionary(uniqueKeysWithValues: rows.map { ($0["field"] as String, $0["updated_at"] as Int64) })
        }
    }

    private func setClock(_ db: AppDatabase, _ time: Millis) async throws {
        try await db.writer.write { try $0.execute(sql: "UPDATE sync_flags SET clock = ?", arguments: [time]) }
    }

    private func novel(_ db: AppDatabase, chapters: Int = 3) async throws -> Int64 {
        let stored = try await db.networkToLocalNovel(NovelRecord(sourceID: 5, url: "/n/1", title: "A Novel"))
        let id = try #require(stored.id)
        try await db.syncNovelChapters(
            (1 ... chapters).map { NovelChapterRecord(
                novelID: id,
                url: "/n/1/c/\($0)",
                name: "C\($0)",
                number: Double($0)
            ) },
            novelID: id
        )
        return id
    }

    @Test func freshDatabaseHasNovelTables() async throws {
        let db = try AppDatabase.inMemory()
        let names = try await db.writer.read { try String.fetchAll(
            $0,
            sql: "SELECT name FROM sqlite_master WHERE type='table'"
        ) }
        for table in [
            "novel", "novel_chapter", "novel_history", "novel_category", "novel_categories",
            "novel_external_id", "novel_track", "novel_source_repo", "novel_sync_changes",
            "novel_sync_position_devices", "novel_annotation",
        ] {
            #expect(names.contains(table), "\(table)")
        }
    }

    @Test func migratesAnExistingMediaDatabase() async throws {
        let queue = try DatabaseQueue()
        var migrator = Schema.migrator()
        // Stop before the novels migration: a database as the previous release left it.
        try migrator.migrate(queue, upTo: "v9-cloud-sync")
        try await queue
            .write { try $0.execute(sql: "INSERT INTO media(source_id, url, title) VALUES (1, '/m', 'Show')") }
        migrator = Schema.migrator()
        try migrator.migrate(queue)
        let counts = try await queue.read { db in
            try (
                Int.fetchOne(db, sql: "SELECT COUNT(*) FROM media") ?? -1,
                Int.fetchOne(db, sql: "SELECT COUNT(*) FROM novel") ?? -1
            )
        }
        #expect(counts.0 == 1)
        #expect(counts.1 == 0)
    }

    @Test func queriesRoundTrip() async throws {
        let db = try AppDatabase.inMemory()
        let id = try await novel(db)
        let details = NovelDetails(title: "Renamed", author: "Someone", genres: ["Fantasy", "Slice"], status: 1)
        let updated = try await db.updateNovel(id: id, with: details, now: 50)
        #expect(updated?.title == "Renamed")
        #expect(updated?.genres == ["Fantasy", "Slice"])
        #expect(updated?.initialized == true)

        let category = try await db.createNovelCategory(named: "Reading")
        try await db.setNovelFavorite(novelID: id, true, categories: [#require(category.id)], now: 100)
        var library = try await db.novelLibrary()
        #expect(library.count == 1)
        #expect(library[0].totalChapters == 3)
        #expect(library[0].unread == 3)
        #expect(try library[0].categoryIDs == [#require(category.id)])

        let chapters = try await db.novelChapters(novelID: id)
        try await db.saveNovelProgress(
            chapterID: #require(chapters[0].id),
            NovelProgress(locator: "{\"p\":1}", progress: 1, markRead: true, readMs: 500),
            at: 200
        )
        try await db.saveNovelProgress(
            chapterID: #require(chapters[1].id),
            NovelProgress(locator: "{\"p\":2}", progress: 0.5),
            at: 300
        )
        library = try await db.novelLibrary(kinds: [.web])
        #expect(library[0].readCount == 1)
        #expect(library[0].unread == 2)
        #expect(library[0].lastRead == 300)
        #expect(abs(library[0].progress - 1.5 / 3) < 0.0001)
        #expect(try await db.novelLibrary(kinds: [.book]).isEmpty)

        try await db.setNovelChaptersRead(chapterIDs: [#require(chapters[0].id)], false)
        let reset = try await db.novelChapter(id: #require(chapters[0].id))
        #expect(reset?.read == false && reset?.locator == nil && reset?.progress == 0)

        try await db.setNovelExternalIDs(novelID: id, ["anilist": "21", "isbn": "123"])
        #expect(try await db.novelExternalIDs(novelID: id) == ["anilist": "21", "isbn": "123"])
    }

    @Test func updatesListOnlyLibraryChaptersFoundByARefresh() async throws {
        let db = try AppDatabase.inMemory()
        let id = try await novel(db)
        let more = (1 ... 5).map {
            NovelChapterRecord(novelID: id, url: "/n/1/c/\($0)", name: "C\($0)", number: Double($0))
        }
        try await db.syncNovelChapters(more, novelID: id, now: 900)
        #expect(try await db.novelUpdates().isEmpty)
        try await db.setNovelFavorite(novelID: id, true)
        let updates = try await db.novelUpdates()
        #expect(updates.map(\.chapterName) == ["C5", "C4"])
        #expect(updates.allSatisfy { $0.fetched == 900 && $0.novel.id == id })
        #expect(try await db.novelUpdates(since: 900).isEmpty)
    }

    @Test func chapterMergeKeepsState() async throws {
        let db = try AppDatabase.inMemory()
        let id = try await novel(db)
        let first = try await db.novelChapters(novelID: id)
        #expect(first.allSatisfy { $0.dateFetch == 0 })
        try await db.saveNovelProgress(
            chapterID: #require(first[0].id),
            NovelProgress(locator: "{}", progress: 1, markRead: true)
        )
        let added = try await db.syncNovelChapters(
            [
                NovelChapterRecord(novelID: id, url: "/n/1/c/4", name: "C4", number: 4),
                NovelChapterRecord(novelID: id, url: "/n/1/c/1", name: "C1 renamed", number: 1),
                NovelChapterRecord(novelID: id, url: "/n/1/c/2", name: "C2", number: 2),
            ],
            novelID: id,
            now: 900
        )
        #expect(added == 1)
        let merged = try await db.novelChapters(novelID: id)
        #expect(merged.map(\.url) == ["/n/1/c/4", "/n/1/c/1", "/n/1/c/2"])
        let kept = try #require(merged.first { $0.url == "/n/1/c/1" })
        #expect(kept.read && kept.name == "C1 renamed" && kept.locator == "{}")
        #expect(merged.first { $0.url == "/n/1/c/4" }?.dateFetch == 900)
    }

    @Test func downloadsAndRecents() async throws {
        let db = try AppDatabase.inMemory()
        let id = try await novel(db)
        let chapters = try await db.novelChapters(novelID: id)
        try await db.setNovelChaptersDownloaded(chapterIDs: [#require(chapters[1].id)], true)
        #expect(try await db.novelIDsWithDownloads() == [id])
        try await db.setNovelChaptersDownloaded(chapterIDs: [#require(chapters[1].id)], false)
        #expect(try await db.novelIDsWithDownloads().isEmpty)

        #expect(try await db.novelRecents().isEmpty)
        try await db.saveNovelProgress(
            chapterID: #require(chapters[0].id),
            NovelProgress(locator: "{}", progress: 0.4),
            at: 1000
        )
        try await db.saveNovelProgress(
            chapterID: #require(chapters[2].id),
            NovelProgress(locator: "{}", progress: 0.1),
            at: 2000
        )
        let recents = try await db.novelRecents()
        #expect(recents.count == 1)
        #expect(recents.first?.chapterName == "C3")
        #expect(recents.first?.lastRead == 2000)
    }

    @Test func libraryFilterAndSort() async throws {
        let db = try AppDatabase.inMemory()
        let first = try await novel(db)
        try await db.setNovelFavorite(novelID: first, true, now: 10)
        var book = NovelRecord(kind: .book, sourceID: 9, url: "sha256:aa", title: "Zebra Book")
        book = try await db.networkToLocalNovel(book)
        let bookID = try #require(book.id)
        try await db.setNovelFavorite(novelID: bookID, true, now: 20)
        let items = try await db.novelLibrary()
        #expect(items.count == 2)

        var filter = NovelLibraryFilter()
        #expect(filter.apply(to: items, downloaded: [], localSourceID: 9).map(\.novel.title) == [
            "A Novel",
            "Zebra Book",
        ])
        filter.kinds = [.book]
        #expect(filter.apply(to: items, downloaded: [], localSourceID: 9).map(\.id) == [bookID])
        filter.kinds = []
        filter.unreadOnly = true
        #expect(filter.apply(to: items, downloaded: [], localSourceID: 9).map(\.id) == [first])
        filter.unreadOnly = false
        filter.downloadedOnly = true
        #expect(filter.apply(to: items, downloaded: [], localSourceID: 9).map(\.id) == [bookID])
        filter.downloadedOnly = false
        filter.sort = .dateAdded
        #expect(filter.apply(to: items, downloaded: [], localSourceID: 9).first?.id == bookID)
        filter.query = "zeb"
        #expect(filter.apply(to: items, downloaded: [], localSourceID: 9).count == 1)
    }

    @Test func categoriesAndReposCRUD() async throws {
        let db = try AppDatabase.inMemory()
        let first = try await db.createNovelCategory(named: "A")
        let second = try await db.createNovelCategory(named: "B")
        try await db.renameNovelCategory(id: #require(first.id), to: "A2")
        try await db.reorderNovelCategories([#require(second.id), #require(first.id)])
        #expect(try await db.novelCategories().map(\.name) == ["B", "A2"])
        try await db.deleteNovelCategory(id: #require(second.id))
        #expect(try await db.novelCategories().map(\.name) == ["A2"])

        try await db.saveNovelSourceRepo(NovelSourceRepoRecord(url: "https://novels.example/a.json", name: "One"))
        try await db.saveNovelSourceRepo(NovelSourceRepoRecord(url: "https://novels.example/b.json", name: "Two"))
        try await db.saveNovelSourceRepo(NovelSourceRepoRecord(url: "https://novels.example/a.json", name: "One!"))
        var repos = try await db.novelSourceRepos()
        #expect(repos.map(\.name) == ["One!", "Two"])
        #expect(repos.allSatisfy { $0.kind == "lnreader" })
        try await db.reorderNovelSourceRepos(["https://novels.example/b.json", "https://novels.example/a.json"])
        repos = try await db.novelSourceRepos()
        #expect(repos.map(\.name) == ["Two", "One!"])
        try await db.removeNovelSourceRepo(url: "https://novels.example/b.json")
        #expect(try await db.novelSourceRepos().count == 1)
    }

    @Test func syncTriggersRecordChanges() async throws {
        let db = try AppDatabase.inMemory()
        try await setClock(db, 1000)
        let id = try await novel(db)
        #expect(try await changes(db, entity: "chapter").isEmpty)
        #expect(try await changes(db, entity: "novel").isEmpty)

        try await setClock(db, 2000)
        try await db.setNovelFavorite(novelID: id, true, now: 5)
        #expect(try await changes(db, entity: "novel")["favorite"] == 2000)

        try await setClock(db, 3000)
        let chapters = try await db.novelChapters(novelID: id)
        let chapterID = try #require(chapters[0].id)
        try await db.saveNovelProgress(chapterID: chapterID, NovelProgress(locator: "{}", progress: 1, markRead: true))
        let chapterChanges = try await changes(db, entity: "chapter")
        #expect(chapterChanges["read"] == 3000)
        #expect(chapterChanges["locator"] == 3000)
        #expect(chapterChanges["bookmark"] == nil)

        try await setClock(db, 4000)
        try await db.setNovelChaptersBookmark(chapterIDs: [chapterID], true)
        #expect(try await changes(db, entity: "chapter")["bookmark"] == 4000)

        try await setClock(db, 5000)
        try await db.removeNovelHistory(novelID: id)
        #expect(try await changes(db, entity: "chapter")["historyCleared"] == 5000)

        try await setClock(db, 6000)
        let category = try await db.createNovelCategory(named: "Shelf")
        #expect(try await changes(db, entity: "category")["name"] == 6000)
        try await setClock(db, 7000)
        try await db.setNovelCategories(novelID: id, [#require(category.id)])
        #expect(try await changes(db, entity: "novel")["categories"] == 7000)

        try await setClock(db, 8000)
        var track = NovelTrackRecord(novelID: id, trackerID: 7702, remoteID: 9)
        track.score = 8
        try await db.saveNovelTrack(track)
        #expect(try await changes(db, entity: "track")["score"] == 8000)
        try await setClock(db, 9000)
        try await db.deleteNovelTrack(novelID: id, trackerID: 7702)
        #expect(try await changes(db, entity: "track")["deleted"] == 9000)
    }

    @Test func suppressedWritesAreNotRecorded() async throws {
        let db = try AppDatabase.inMemory()
        try await db.writer.write { try $0.execute(sql: "UPDATE sync_flags SET suppress = 1") }
        let id = try await novel(db)
        try await db.setNovelFavorite(novelID: id, true)
        #expect(try await changes(db, entity: "novel").isEmpty)
    }
}
