import Foundation
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

/// v5: the 15-second read rule, reconciling my reads with the server, library stats, the
/// per-player activity feed.
struct ArenaReadRuleTests {
    private let start: Millis = 1_800_000_000_000

    private func entry(
        _ chapter: String,
        lastRead: Millis = 1_800_000_100_000,
        timeRead: Millis = 60000,
        read: Bool = true
    ) -> ReadChapterEntry {
        ReadChapterEntry(
            sourceID: 1,
            sourceName: "Source",
            mangaURL: "/manga/a",
            mangaTitle: "Manga A",
            thumbnailURL: nil,
            genre: "Action",
            chapterURL: chapter,
            chapterName: "Chapter",
            chapterNumber: 1,
            lastRead: lastRead,
            timeRead: timeRead,
            read: read
        )
    }

    private func id(_ chapter: String) -> String {
        FriendsHash.clientID(sourceID: 1, mangaURL: "/manga/a", chapterURL: chapter)
    }

    @Test func onlyFinishedChaptersReadForFifteenSecondsCount() {
        #expect(ReadRule.qualifies(entry("/a", timeRead: 15000)))
        #expect(!ReadRule.qualifies(entry("/a", timeRead: 14999)))
        #expect(!ReadRule.qualifies(entry("/a", read: false)))
        #expect(!ReadRule.qualifies(entry("/a", lastRead: 0)))
        #expect(ReadUploadBuilder.row(entry("/a", timeRead: 3000)) == nil)
        #expect(ReadUploadBuilder.row(entry("/a", read: false)) == nil)
        #expect(ReadUploadBuilder.row(entry("/a"))?.durationS == 60)
    }

    @Test func skimmedChaptersDontMoveTheCursor() {
        let state = ReadUploadState(cursor: start, arena: true)
        let plan = ReadUploadBuilder.plan(
            [
                entry("/opened", lastRead: start + 10, timeRead: 2000),
                entry("/unfinished", lastRead: start + 20, read: false),
            ],
            state: state
        )
        #expect(plan.rows.isEmpty)
        #expect(plan.state.cursor == start)
    }

    @Test func reconcileDeletesWhatNoLongerQualifiesAndResendsWhatIsMissing() {
        let entries = [
            entry("/good", lastRead: start + 1),
            entry("/unread-again", read: false),
            entry("/skimmed", timeRead: 4000),
            entry("/missing", lastRead: start + 50),
            entry("/old", lastRead: start - 50),
        ]
        let server = [
            ServerRead(clientID: id("/good")),
            ServerRead(clientID: id("/unread-again")),
            ServerRead(clientID: id("/skimmed")),
            ServerRead(clientID: "gone-from-history"),
        ]
        let diff = ReadReconcile.diff(entries: entries, server: server, start: start)
        #expect(diff.stale == [id("/unread-again"), id("/skimmed"), "gone-from-history"].sorted())
        // Before the Arena start nothing is re-sent; with no start, nothing at all.
        #expect(diff.missing.map(\.chapterURL) == ["/missing"])
        #expect(ReadReconcile.diff(entries: entries, server: server, start: nil).missing.isEmpty)
    }

    @Test func emptyHistoryDeletesNothing() {
        let diff = ReadReconcile.diff(entries: [], server: [ServerRead(clientID: "x")], start: start)
        #expect(diff == ReadReconcile.Diff(stale: [], missing: []))
    }
}

struct ArenaV5ClientTests {
    private let config = FriendsConfig(baseURL: URL(string: "https://x.supabase.co")!, key: "anon")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func client(_ transport: FakeFriendsTransport) -> FriendsClient {
        let session = FriendsSession(
            accessToken: "t",
            refreshToken: "r",
            expiresAt: now.addingTimeInterval(3000),
            userID: "u1"
        )
        return FriendsClient(
            config: config,
            transport: transport,
            storage: MemorySessionStorage(session),
            now: { [now] in now }
        )
    }

    private static func reads(_ range: Range<Int>) -> String {
        "[" + range.map { #"{"client_id":"c\#($0)","read_at":"2026-11-12T10:00:00+00:00"}"# }
            .joined(separator: ",") + "]"
    }

    @Test func ownReadsPagesUntilAShortPage() async throws {
        let transport = FakeFriendsTransport { request, _ in
            let offset = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "offset" }?.value
            return (200, offset == "0" ? Self.reads(0 ..< 1000) : Self.reads(1000 ..< 1003))
        }
        let reads = try await client(transport).ownReads()
        #expect(reads.count == 1003)
        #expect(transport.requests.count == 2)
        let query = try #require(transport.requests.first?.url?.query)
        #expect(query.contains("user_id=eq.u1"))
        #expect(query.contains("select=client_id,read_at"))
    }

    @Test func deletesInChunksOfMyOwnRows() async throws {
        let transport = FakeFriendsTransport { _, _ in (204, "") }
        let ids = (0 ..< 250).map { String(format: "%032x", $0) }
        try await client(transport).deleteReads(clientIDs: ids)
        let requests = transport.requests
        #expect(requests.count == 3)
        #expect(requests.allSatisfy { $0.httpMethod == "DELETE" && $0.url?.path == "/rest/v1/reads" })
        let query = try #require(requests.first?.url?.query)
        #expect(query.contains("user_id=eq.u1"))
        #expect(query.contains("client_id=in.(\(ids[0]),\(ids[1])"))
        try await client(transport).deleteReads(clientIDs: [])
        #expect(transport.requests.count == 3)
    }

    @Test func savesStatsAndReadsThemBack() async throws {
        let transport = FakeFriendsTransport { request, _ in
            request.httpMethod == "POST" ? (201, "") : (
                200,
                #"[{"user_id":"u2","updated_at":"2026-11-12T10:00:00+00:00","stats":{"library_count":"#
                    + #"12,"mean_score":null,"top_genres":[{"name":"Action","count":5}],"app":"mihon"}}]"#
            )
        }
        var stats = LibraryStatsPayload()
        stats.libraryCount = 3
        stats.app = "tachiyomi-ios"
        let api = client(transport)
        try await api.saveStats(stats)
        let post = try #require(transport.requests.first)
        #expect(post.url?.path == "/rest/v1/profile_stats")
        #expect(post.value(forHTTPHeaderField: "Prefer")?.contains("resolution=merge-duplicates") == true)
        let body = try #require(post.httpBody.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect(body["user_id"] as? String == "u1")
        let sent = try #require(body["stats"] as? [String: Any])
        #expect(sent["library_count"] as? Int == 3)
        #expect(sent["mean_score"] is NSNull)
        #expect(sent.keys.count == 16)

        let rows = try await api.stats(users: ["u2"])
        #expect(rows.first?.stats.libraryCount == 12)
        #expect(rows.first?.stats.meanScore == nil)
        #expect(rows.first?.stats.topGenres == [NamedCount(name: "Action", count: 5)])
        #expect(rows.first?.stats.completedCount == 0)
    }

    @Test func playerFeedSendsTheCursor() async throws {
        let transport = FakeFriendsTransport { _, _ in
            (
                200,
                #"[{"user_id":"u2","read_at":"2026-11-12T10:00:00+00:00","series_title":"A","cover_url":null,"#
                    + #""chapter_name":"Ch 1","chapter_number":1,"source_name":"S","series_key":"k","duration_s":300}]"#
            )
        }
        let api = client(transport)
        let rows = try await api.playerFeed(user: "u2", before: nil, limit: 100)
        #expect(rows.first?.durationS == 300)
        _ = try await api.playerFeed(user: "u2", before: now, limit: 100)
        let bodies = transport.requests.compactMap { request in
            request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
        try #require(bodies.count == 2)
        #expect(transport.requests.first?.url?.path == "/rest/v1/rpc/player_feed")
        #expect(bodies[0]["p_before"] is NSNull)
        #expect(bodies[0]["p_user"] as? String == "u2")
        #expect((bodies[1]["p_before"] as? String)?.hasPrefix("2027-01-15T08:00:00") == true)
    }

    @Test func uploaderDeletesStaleRowsAndResendsMissingOnes() async throws {
        let database = try AppDatabase.inMemory()
        let manga = try await database.networkToLocalManga(SManga(url: "/m/a", title: "A"), source: 2)
        try await database.syncChapters(
            ["/c/1", "/c/2", "/c/3"].map { SChapter(url: $0, name: $0) },
            manga: manga
        )
        let chapters = try await database.chapters(mangaID: #require(manga.id))
        let byURL = Dictionary(uniqueKeysWithValues: chapters.compactMap { chapter in
            chapter.id.map { (chapter.url, $0) }
        })
        let start = ReadUploadBuilder.millis(now)
        // c1 finished and read a minute; c2 finished but skimmed; c3 opened only.
        try await database.recordRead(chapterID: #require(byURL["/c/1"]), at: start + 1000, timeRead: 60000)
        try await database.recordRead(chapterID: #require(byURL["/c/2"]), at: start + 2000, timeRead: 3000)
        try await database.recordRead(chapterID: #require(byURL["/c/3"]), at: start + 3000, timeRead: 60000)
        let finished = try [#require(byURL["/c/1"]), #require(byURL["/c/2"])]
        try await database.setRead(chapterIDs: finished, true)
        let key = { (url: String) in FriendsHash.clientID(sourceID: 2, mangaURL: "/m/a", chapterURL: url) }
        let server = #"[{"client_id":"\#(key("/c/2"))","read_at":null},{"client_id":"\#(key("/c/3"))","read_at":null}]"#
        let transport = FakeFriendsTransport { request, _ in
            request.httpMethod == "GET" ? (200, server) : (201, "")
        }
        let uploader = ReadUploader(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString))
        let result = try await uploader.sync(
            database: database,
            service: client(transport),
            userID: "u1",
            localSourceName: nil,
            start: now
        )
        #expect(result == ReadSyncResult(sent: 1, deleted: 2))
        let post = try #require(transport.requests.first { $0.httpMethod == "POST" })
        let rows = try #require(post.httpBody
            .flatMap { try JSONSerialization.jsonObject(with: $0) as? [[String: Any]] })
        #expect(rows.map { $0["client_id"] as? String } == [key("/c/1")])
        let delete = try #require(transport.requests.first { $0.httpMethod == "DELETE" })
        #expect(delete.url?.query?.contains(key("/c/2")) == true)
        #expect(delete.url?.query?.contains(key("/c/3")) == true)
    }
}

struct ArenaProfileExtrasTests {
    private let zone = TimeZone(identifier: "Europe/Belgrade")!

    private func row(_ iso: String, seconds: Int = 600, title: String = "A") -> FeedRow {
        FeedRow(
            userID: "u",
            readAt: FriendsJSON.parseDate(iso)!,
            seriesTitle: title,
            chapterName: "Ch",
            seriesKey: "k",
            durationS: seconds
        )
    }

    @Test func groupsByDayInTheArenaZone() throws {
        // 23:30 UTC on the 11th is 00:30 on the 12th in Belgrade.
        let rows = [
            row("2026-11-11T23:30:00Z", seconds: 1800),
            row("2026-11-12T09:00:00Z", seconds: 1080),
            row("2026-11-11T12:00:00Z"),
            row("2026-11-09T12:00:00Z", seconds: 4320),
        ]
        let days = ActivityDay.group(rows, zone: zone)
        #expect(days.map(\.id) == ["2026-11-12", "2026-11-11", "2026-11-09"])
        #expect(days[0].chapters == 2)
        #expect(days[0].rows.first?.readAt == FriendsJSON.parseDate("2026-11-12T09:00:00Z"))
        let now = try #require(FriendsJSON.parseDate("2026-11-12T15:00:00Z"))
        #expect(days[0].header(now: now, zone: zone) == "Today · 2 chapters · 48 min")
        #expect(days[1].header(now: now, zone: zone) == "Yesterday · 1 chapter · 10 min")
        #expect(days[2].header(now: now, zone: zone) == "Monday, 9 Nov · 1 chapter · 1 h 12 min")
    }

    @Test func publishesAtMostEveryThirtyMinutesUnlessForced() {
        let last = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(ArenaProfileExtras.due(last: nil, now: last, force: false))
        #expect(!ArenaProfileExtras.due(last: last, now: last.addingTimeInterval(29 * 60), force: false))
        #expect(ArenaProfileExtras.due(last: last, now: last.addingTimeInterval(30 * 60), force: false))
        #expect(ArenaProfileExtras.due(last: last, now: last.addingTimeInterval(60), force: true))
    }

    @Test func pagesMergeWithoutDuplicates() {
        let first = [row("2026-11-12T09:00:00Z"), row("2026-11-12T08:00:00Z")]
        let merged = ArenaProfileExtras.merge(first, [row("2026-11-12T08:00:00Z"), row("2026-11-11T08:00:00Z")])
        #expect(merged.count == 3)
        #expect(merged.last?.readAt == FriendsJSON.parseDate("2026-11-11T08:00:00Z"))
    }

    @Test func topCountsAreLargestFirstThenByName() {
        let top = LibraryStatsPayload.top(["B": 2, "A": 2, "C": 9, "D": 1, "E": 1, "F": 1])
        #expect(top.map(\.name) == ["C", "A", "B", "D", "E"])
    }
}
