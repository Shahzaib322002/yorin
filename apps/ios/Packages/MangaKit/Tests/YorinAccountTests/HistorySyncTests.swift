import Foundation
import GRDB
import MangaCore
import Testing
@testable import MangaData
@testable import YorinAccount

/// Progress rows carry the history time (`read_at` / `seen_at`, contracts/fixtures/sync/README.md) so Recents and
/// Continue reading/watching follow the last thing done on any device.
struct HistorySyncTests {
    private func device(_ clock: Millis) async throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try await database.writer.write { try $0.execute(sql: "UPDATE sync_flags SET clock = ?", arguments: [clock]) }
        return database
    }

    private func mangaWithChapters(_ database: AppDatabase) async throws -> Int64 {
        let manga = try await database.networkToLocalManga(SManga(url: "/m/1", title: "Blue Period"), source: 7)
        try await database.syncChapters([SChapter(url: "/m/1/c/2", name: "Ch. 2", chapterNumber: 2),
                                         SChapter(url: "/m/1/c/1", name: "Ch. 1", chapterNumber: 1)], manga: manga)
        return try #require(manga.id)
    }

    private func setHistory(_ database: AppDatabase, chapterURL: String, _ time: Millis) async throws {
        try await database.writer.write { db in
            try db.execute(sql: """
            INSERT INTO history(history_chapter_id, history_last_read, history_time_read)
            VALUES ((SELECT _id FROM chapters WHERE url = ?), ?, 0)
            ON CONFLICT(history_chapter_id) DO UPDATE SET history_last_read = excluded.history_last_read
            """, arguments: [chapterURL, time])
        }
    }

    private func history(_ database: AppDatabase, chapterURL: String) async throws -> Millis? {
        try await database.writer.read { db in
            try Millis.fetchOne(db, sql: """
            SELECT history_last_read FROM history JOIN chapters c ON c._id = history_chapter_id WHERE c.url = ?
            """, arguments: [chapterURL])
        }
    }

    private func progress(_ chapter: String, readAt: Millis?, updatedAt: Millis) -> CloudRow {
        var data: [String: CloudJSON] = [
            "read": .bool(true), "last_page": .number(0), "chapter_number": .number(1), "name": .string("Ch."),
        ]
        if let readAt {
            data["read_at"] = .number(Double(readAt))
        }
        return CloudRow(table: .progress, itemKey: "manga:7:/m/1", unitKey: "ch:\(chapter)", data: data, updatedAt: updatedAt)
    }

    // MARK: Out

    @Test func readAtIsPushedAndARereadAloneIsPushedAgain() async throws {
        let server = FakeSyncServer()
        let phone = try await device(1_799_999_000_000)
        let mangaID = try await mangaWithChapters(phone)
        let chapter = try #require(try await phone.chapters(mangaID: mangaID).first { $0.url == "/m/1/c/1" })
        try await phone.setRead(chapterIDs: [try #require(chapter.id)], true)
        try await setHistory(phone, chapterURL: "/m/1/c/1", 1_799_999_500_000)

        let state = try await CloudSyncEngine(local: phone, remote: server, now: { 1_800_000_000_000 })
            .sync(CloudSyncState()).0
        let key = "manga:7:/m/1\nch:/m/1/c/1"
        #expect(await server.row(.progress, key)?.data["read_at"] == .number(1_799_999_500_000))

        // Read again later: only the history time moves (the chapter was already read), and that alone is pushed.
        try await setHistory(phone, chapterURL: "/m/1/c/1", 1_800_000_900_000)
        let (_, summary) = try await CloudSyncEngine(local: phone, remote: server, now: { 1_800_001_000_000 })
            .sync(state)
        #expect(summary.pushed == 1)
        #expect(await server.row(.progress, key)?.data["read_at"] == .number(1_800_000_900_000))
        #expect(await server.row(.progress, key)?.data["read"] == .bool(true))
    }

    @Test func seenAtIsPushedFromTheEpisodesHistory() async throws {
        let server = FakeSyncServer()
        let phone = try await device(1_799_999_000_000)
        let media = try await phone.writer.write { db -> Int64 in
            var record = MediaRecord(sourceID: 9, url: "/frieren", title: "Frieren")
            record.favorite = true
            try record.insert(db)
            let mediaID = try #require(record.id)
            var episode = MediaEpisodeRecord(mediaID: mediaID, url: "/frieren/3", name: "Episode 3", episodeNumber: 3)
            episode.positionMs = 600_000
            try episode.insert(db)
            try db.execute(
                sql: "INSERT INTO media_history(episode_id, last_seen) VALUES (?, ?)",
                arguments: [episode.id, 1_799_999_700_000]
            )
            return mediaID
        }
        _ = media
        _ = try await CloudSyncEngine(local: phone, remote: server, now: { 1_800_000_000_000 }).sync(CloudSyncState())
        #expect(await server.row(.progress, "media:9:/frieren\nep:1:3")?.data["seen_at"] == .number(1_799_999_700_000))
    }

    // MARK: In

    @Test func incomingReadAtFillsHistoryWithoutMovingALaterOneBackOrEchoing() async throws {
        let tablet = try await device(1_800_000_000_000)
        _ = try await mangaWithChapters(tablet)
        // Ch. 2 was read here later than the other device's read.
        try await setHistory(tablet, chapterURL: "/m/1/c/2", 1_800_500_000_000)

        let report = try await tablet.cloudApply([
            // The sender's history time is a little after the server's time (clock skew): still no push back.
            progress("/m/1/c/1", readAt: 1_800_000_000_500, updatedAt: 1_800_000_000_000),
            progress("/m/1/c/2", readAt: 1_799_000_000_000, updatedAt: 1_801_000_000_000),
        ], offset: 0)
        #expect(report.progress == 2)
        #expect(try await history(tablet, chapterURL: "/m/1/c/1") == 1_800_000_000_500)
        #expect(try await history(tablet, chapterURL: "/m/1/c/2") == 1_800_500_000_000)

        // Applying is not a local change: nothing goes back to the server.
        let changed = try await tablet.cloudChangedRows(since: nil, offset: 0)
        #expect(changed.filter { $0.table == .progress }.isEmpty)

        // A row without read_at (an older app) leaves history alone.
        try await setHistory(tablet, chapterURL: "/m/1/c/1", 1_700_000_000_000)
        _ = try await tablet.cloudApply([progress("/m/1/c/1", readAt: nil, updatedAt: 1_802_000_000_000)], offset: 0)
        #expect(try await history(tablet, chapterURL: "/m/1/c/1") == 1_700_000_000_000)
    }

    @Test func incomingSeenAtFillsOneHistoryEntryPerEpisode() async throws {
        let tablet = try await device(1_800_000_000_000)
        try await tablet.writer.write { db in
            var record = MediaRecord(sourceID: 9, url: "/frieren", title: "Frieren")
            record.favorite = true
            try record.insert(db)
            for url in ["/frieren/sub/3", "/frieren/dub/3"] {
                var episode = MediaEpisodeRecord(mediaID: try #require(record.id), url: url, name: "Episode 3", episodeNumber: 3)
                try episode.insert(db)
            }
        }
        let row = CloudRow(
            table: .progress,
            itemKey: "media:9:/frieren",
            unitKey: "ep:1:3",
            data: ["watched": .bool(false), "position_ms": .number(1000), "seen_at": .number(1_800_000_000_000)],
            updatedAt: 1_800_000_000_000
        )
        _ = try await tablet.cloudApply([row], offset: 0)
        let seen = try await tablet.writer.read { try Millis.fetchAll($0, sql: "SELECT last_seen FROM media_history") }
        #expect(seen == [1_800_000_000_000])
        let changed = try await tablet.cloudChangedRows(since: nil, offset: 0)
        #expect(changed.filter { $0.table == .progress }.isEmpty)
    }
}
