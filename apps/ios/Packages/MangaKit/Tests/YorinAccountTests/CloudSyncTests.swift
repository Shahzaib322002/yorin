import GRDB
import Foundation
import MangaCore
import Testing
@testable import MangaData
@testable import YorinAccount

/// The server's sync side in memory: `sync_push` with the merge rule, `sync_pull` by rev with paging.
actor FakeSyncServer: CloudSyncRemote {
    struct Stored {
        var row: CloudRow
        var rev: Int64
    }

    private var rows: [String: Stored] = [:]
    private var rev: Int64 = 0
    private(set) var pushBatches: [Int] = []
    private(set) var pulls: [Int64] = []
    var serverTime: Millis?

    func pull(cursor: Int64, limit: Int) async throws -> CloudPullPage {
        pulls.append(cursor)
        let after = rows.values.filter { $0.rev > cursor }.sorted { $0.rev < $1.rev }
        let page = Array(after.prefix(limit))
        return CloudPullPage(
            rows: page.map(\.row),
            cursor: page.last?.rev ?? cursor,
            more: after.count > limit,
            serverTime: serverTime
        )
    }

    func push(_ batch: [CloudRow]) async throws -> Int {
        precondition(batch.count <= 2000)
        pushBatches.append(batch.count)
        var changed = 0
        for row in batch {
            let id = "\(row.table.rawValue)\u{1}\(row.key)"
            // The server keeps a row unless the incoming one is newer (no "ignore a tombstone" step there).
            let current = rows[id]?.row
            let wins = current == nil || CloudMerge.incomingWins(local: current, incoming: row)
            if wins {
                rev += 1
                rows[id] = Stored(row: row, rev: rev)
                changed += 1
            }
        }
        return changed
    }

    func row(_ table: CloudTable, _ key: String) -> CloudRow? {
        rows["\(table.rawValue)\u{1}\(key)"]?.row
    }

    var count: Int {
        rows.count
    }

    func setTime(_ time: Millis?) {
        serverTime = time
    }
}

/// Rows only, for batching and paging.
actor FakeLocal: CloudSyncLocal {
    var changed: [CloudRow]
    private(set) var applied: [[CloudRow]] = []
    private(set) var recorded = 0
    private(set) var sinceAsked: [Millis?] = []

    init(changed: [CloudRow]) {
        self.changed = changed
    }

    func changedRows(since: Millis?, offset _: Millis) async throws -> [CloudRow] {
        sinceAsked.append(since)
        return changed
    }

    func recordPushed(_ rows: [CloudRow]) async throws {
        recorded += rows.count
        changed.removeAll()
    }

    func apply(_ rows: [CloudRow], offset _: Millis) async throws -> CloudApplyReport {
        applied.append(rows)
        var report = CloudApplyReport()
        report.library = rows.count
        return report
    }

    func retryPending(offset _: Millis) async throws -> CloudApplyReport {
        CloudApplyReport()
    }
}

func libraryRows(_ count: Int, time: Millis = 1_700_000_000_000) -> [CloudRow] {
    (0 ..< count).map {
        CloudRow(table: .library, itemKey: "manga:1:/m/\($0)", kind: "manga", data: ["title": .string("M\($0)")],
                 updatedAt: time + Millis($0))
    }
}

struct CloudSyncEngineTests {
    @Test func pushesInBatchesOfAtMost2000() async throws {
        let server = FakeSyncServer()
        let local = FakeLocal(changed: libraryRows(4500))
        let engine = CloudSyncEngine(local: local, remote: server, now: { 1_800_000_000_000 })
        let (state, summary) = try await engine.sync(CloudSyncState())
        #expect(await server.pushBatches == [2000, 2000, 500])
        #expect(summary.pushed == 4500)
        #expect(await local.recorded == 4500)
        #expect(state.pushedUntil != nil)
        // First sync pushes everything.
        #expect(await local.sinceAsked == [nil])
    }

    @Test func pullsPageByPageAndKeepsTheCursor() async throws {
        let server = FakeSyncServer()
        try await server.push(libraryRows(2000))
        try await server.push(libraryRows(500, time: 1_710_000_000_000).map {
            var row = $0
            row.itemKey += "b"
            return row
        })
        let local = FakeLocal(changed: [])
        let engine = CloudSyncEngine(local: local, remote: server, pageSize: 1000, now: { 1_800_000_000_000 })
        let (state, summary) = try await engine.sync(CloudSyncState())
        #expect(summary.pulled == 2500)
        #expect(state.cursor == 2500)
        // Three pages, then the final pull after the push.
        #expect(await server.pulls == [0, 1000, 2000, 2500])
        #expect(await local.applied.map(\.count) == [1000, 1000, 500])

        // The next sync starts at the cursor and asks only for changes since the last push.
        let (_, again) = try await engine.sync(state)
        #expect(again.pulled == 0)
        #expect(await local.sinceAsked.last == state.pushedUntil)
    }

    @Test func clockOffsetComesFromTheServer() async throws {
        let server = FakeSyncServer()
        await server.setTime(1_800_000_005_000)
        let engine = CloudSyncEngine(local: FakeLocal(changed: []), remote: server, now: { 1_800_000_000_000 })
        let (state, _) = try await engine.sync(CloudSyncState())
        #expect(state.offset == 5000)
    }

    @Test func stuckCursorDoesNotLoop() async throws {
        struct Stuck: CloudSyncRemote {
            func pull(cursor: Int64, limit _: Int) async throws -> CloudPullPage {
                CloudPullPage(rows: [], cursor: cursor, more: true, serverTime: nil)
            }

            func push(_: [CloudRow]) async throws -> Int {
                0
            }
        }
        let engine = CloudSyncEngine(local: FakeLocal(changed: []), remote: Stuck())
        let (state, _) = try await engine.sync(CloudSyncState(cursor: 7))
        #expect(state.cursor == 7)
    }
}

struct CloudKeyTests {
    @Test func keysFollowTheContract() {
        #expect(CloudKeys.manga(source: 2_499_283_573_021_220_255, url: "/manga/a:b") == "manga:2499283573021220255:/manga/a:b")
        #expect(CloudKeys.media(source: 1, url: "/a") == "media:1:/a")
        #expect(CloudKeys.chapter(url: "/m/1") == "ch:/m/1")
        #expect(CloudKeys.episode(kind: .anime, season: 1, number: 3) == "ep:1:3")
        #expect(CloudKeys.episode(kind: .anime, season: -1, number: 12.5) == "ep:1:12.5")
        #expect(CloudKeys.episode(kind: .tv, season: 2, number: 10) == "ep:2:10")
        #expect(CloudKeys.episode(kind: .tv, season: -1, mediaSeason: 3, number: 1) == "ep:3:1")
        #expect(CloudKeys.episode(kind: .movie, season: -1, number: -1) == "ep:0:1")
        #expect(CloudKeys.episode(kind: .anime, season: 1, number: -1) == nil)
        #expect(CloudKeys.category(kind: "anime", name: "Watching") == "anime:watching")
        let parsed = CloudKeys.parseItem("manga:2499283573021220255:/manga/a:b")
        #expect(parsed?.manga == true)
        #expect(parsed?.source == 2_499_283_573_021_220_255)
        #expect(parsed?.url == "/manga/a:b")
        #expect(CloudKeys.parseItem("book:1:/x") == nil)
    }

    @Test func timesRoundTripWithMilliseconds() {
        let time: Millis = 1_764_583_200_121
        #expect(CloudTime.format(time) == "2025-12-01T10:00:00.121Z")
        #expect(CloudTime.parse("2025-12-01T10:00:00.121Z") == time)
        #expect(CloudTime.parse("2025-12-01T10:00:00.121456+00:00") == time)
        #expect(CloudTime.parse("2025-12-01 11:00:00.121+01:00") == time)
        #expect(CloudTime.parse("2025-12-01T10:00:00Z") == time - 121)
        #expect(CloudTime.format(0) == "1970-01-01T00:00:00.000Z")
        #expect(CloudTime.parse("not a date") == nil)
    }
}

/// Two devices syncing through the fake server, end to end through their databases.
struct CloudSyncDatabaseTests {
    func device(_ clock: Millis) async throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try await database.writer.write { try $0.execute(sql: "UPDATE sync_flags SET clock = ?", arguments: [clock]) }
        return database
    }

    func engine(_ database: AppDatabase, _ server: FakeSyncServer, now: Millis) -> CloudSyncEngine {
        CloudSyncEngine(local: database, remote: server, now: { now })
    }

    @Test func libraryProgressAndCategoriesReachTheOtherDevice() async throws {
        let server = FakeSyncServer()
        let phone = try await device(1_799_999_000_000)
        let manga = try await phone.networkToLocalManga(SManga(url: "/m/1", title: "Blue Period"), source: 7)
        let mangaID = try #require(manga.id)
        try await phone.syncChapters([SChapter(url: "/m/1/c/2", name: "Ch. 2", chapterNumber: 2),
                                      SChapter(url: "/m/1/c/1", name: "Ch. 1", chapterNumber: 1)], manga: manga)
        let reading = try await phone.createCategory(named: "Reading")
        try await phone.setFavorite(mangaID: mangaID, true, categories: [try #require(reading.id)])
        let chapter = try #require(try await phone.chapters(mangaID: mangaID).first { $0.url == "/m/1/c/1" })
        try await phone.setRead(chapterIDs: [try #require(chapter.id)], true)

        var phoneState = try await engine(phone, server, now: 1_800_000_000_000).sync(CloudSyncState()).0
        #expect(await server.row(.library, "manga:7:/m/1")?.data["categories"] == .array([.string("manga:reading")]))
        #expect(await server.row(.progress, "manga:7:/m/1\nch:/m/1/c/1")?.data["read"] == .bool(true))
        #expect(await server.row(.categories, "manga:reading") != nil)

        let tablet = try await device(1_800_000_000_000)
        let (_, summary) = try await engine(tablet, server, now: 1_800_000_000_000).sync(CloudSyncState())
        #expect(summary.applied.added == 1)
        let copy = try #require(try await tablet.manga(url: "/m/1", source: 7))
        #expect(copy.favorite)
        #expect(copy.title == "Blue Period")
        let read = try await tablet.chapters(mangaID: try #require(copy.id)).filter(\.read).map(\.url)
        #expect(read == ["/m/1/c/1"])
        #expect(try await tablet.categories().map(\.name) == ["Reading"])
        #expect(try await tablet.categoryIDs(mangaID: try #require(copy.id)).count == 1)

        // Nothing changed: the next sync pushes nothing back.
        let (_, quiet) = try await engine(tablet, server, now: 1_800_000_001_000).sync(CloudSyncState(cursor: 0))
        #expect(quiet.pushed == 0)

        // Removing it on the tablet reaches the phone as favorite = false.
        try await tablet.writer.write { try $0.execute(sql: "UPDATE sync_flags SET clock = ?", arguments: [1_800_000_100_000]) }
        try await tablet.setFavorite(mangaID: try #require(copy.id), false)
        _ = try await engine(tablet, server, now: 1_800_000_100_000).sync(CloudSyncState(cursor: 0, pushedUntil: 1_800_000_050_000))
        phoneState = try await engine(phone, server, now: 1_800_000_200_000).sync(phoneState).0
        #expect(try await phone.manga(url: "/m/1", source: 7)?.favorite == false)
        _ = phoneState
    }

    @Test func subAndDubShareOneEpisodeRowAndUnknownFieldsSurvive() async throws {
        let server = FakeSyncServer()
        // Another app already stored the row with a field this one doesn't know.
        try await server.push([CloudRow(
            table: .library,
            itemKey: "media:9:/frieren",
            kind: "anime",
            data: ["title": .string("Frieren"), "favorite": .bool(true), "rating": .number(9)],
            updatedAt: 1_700_000_000_000
        )])
        let phone = try await device(1_799_999_000_000)
        var state = try await engine(phone, server, now: 1_800_000_000_000).sync(CloudSyncState()).0
        let mediaID = try #require(try await phone.cloudLocalRowID("/frieren"))
        try await phone.writer.write { db in
            for url in ["/frieren/sub/3", "/frieren/dub/3"] {
                var episode = MediaEpisodeRecord(mediaID: mediaID, url: url, name: "Episode 3", episodeNumber: 3)
                episode.positionMs = url.contains("dub") ? 0 : 600_000
                try episode.insert(db)
            }
            try db.execute(sql: "UPDATE sync_flags SET clock = ?", arguments: [1_800_000_500_000])
            try db.execute(sql: "UPDATE media_episode SET seen = 1 WHERE url = '/frieren/sub/3'")
            try db.execute(sql: "UPDATE media SET favorite = 1, title = 'Frieren!' WHERE _id = ?", arguments: [mediaID])
            try db.execute(sql: "UPDATE media SET date_added = 5 WHERE _id = ?", arguments: [mediaID])
        }
        state = try await engine(phone, server, now: 1_800_000_600_000).sync(state).0
        let episode = try #require(await server.row(.progress, "media:9:/frieren\nep:1:3"))
        #expect(episode.data["watched"] == .bool(true))
        #expect(episode.data["position_ms"] == .number(600_000))
        let library = try #require(await server.row(.library, "media:9:/frieren"))
        #expect(library.data["rating"] == .number(9))
        #expect(library.data["title"] == .string("Frieren!"))

        // A newer watch on another device marks both local copies.
        try await server.push([CloudRow(
            table: .progress,
            itemKey: "media:9:/frieren",
            unitKey: "ep:1:3",
            data: ["watched": .bool(false), "position_ms": .number(1000)],
            updatedAt: 1_800_001_000_000
        )])
        _ = try await engine(phone, server, now: 1_800_001_000_000).sync(state)
        let seen = try await phone.writer.read { db in
            try Bool.fetchAll(db, sql: "SELECT seen FROM media_episode ORDER BY url")
        }
        let positions = try await phone.writer.read { db in
            try Int64.fetchAll(db, sql: "SELECT position_ms FROM media_episode ORDER BY url")
        }
        #expect(seen == [false, false])
        #expect(positions == [1000, 1000])
    }

    @Test func renamedCategoryLeavesATombstone() async throws {
        let server = FakeSyncServer()
        let phone = try await device(1_799_999_000_000)
        let category = try await phone.createCategory(named: "Plan")
        let state = try await engine(phone, server, now: 1_800_000_000_000).sync(CloudSyncState()).0
        try await phone.writer.write { try $0.execute(sql: "UPDATE sync_flags SET clock = ?", arguments: [1_800_000_100_000]) }
        try await phone.renameCategory(id: try #require(category.id), to: "Later")
        _ = try await engine(phone, server, now: 1_800_000_200_000).sync(state)
        #expect(await server.row(.categories, "manga:plan")?.deleted == true)
        #expect(await server.row(.categories, "manga:later")?.deleted == false)
    }

    @Test func progressBeforeItsTitleWaitsAndLands() async throws {
        let database = try await device(1_800_000_000_000)
        let progress = CloudRow(
            table: .progress,
            itemKey: "manga:7:/m/9",
            unitKey: "ch:/m/9/c/1",
            data: ["read": .bool(true), "last_page": .number(0), "chapter_number": .number(1), "name": .string("Ch. 1")],
            updatedAt: 1_800_000_000_000
        )
        let first = try await database.cloudApply([progress], offset: 0)
        #expect(first.pending == 1)
        _ = try await database.cloudApply([CloudRow(
            table: .library,
            itemKey: "manga:7:/m/9",
            kind: "manga",
            data: ["title": .string("Later"), "favorite": .bool(true)],
            updatedAt: 1_800_000_000_000
        )], offset: 0)
        let retried = try await database.cloudRetryPending(offset: 0)
        #expect(retried.pending == 0)
        #expect(retried.progress == 1)
        let manga = try #require(try await database.manga(url: "/m/9", source: 7))
        #expect(try await database.chapters(mangaID: try #require(manga.id)).first?.read == true)
    }
}

extension AppDatabase {
    func cloudLocalRowID(_ url: String) async throws -> Int64? {
        try await writer.read { try Int64.fetchOne($0, sql: "SELECT _id FROM media WHERE url = ?", arguments: [url]) }
    }
}
