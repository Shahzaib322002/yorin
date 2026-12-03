import Foundation
import MangaData
import Testing
@testable import Tachiyomi

struct LeagueTitleTests {
    private func holder(_ kind: LeagueTitle.Kind, _ titles: [LeagueTitle], genre: String? = nil) -> String? {
        titles.first { $0.kind == kind && $0.genre == genre }?.holder
    }

    private func titles(
        board: [BoardEntry],
        daily: [DailyRow] = [],
        hours: [HourRow] = [],
        streaks: [String: Int] = [:]
    ) -> [LeagueTitle] {
        LeagueTitles.titles(monthBoard: board, monthDaily: daily, monthHours: hours, streaks: streaks)
    }

    @Test func championIsFirstUnlessTiedOrNobodyRead() {
        let entry = LeagueFixtures.quick
        #expect(holder(.champion, titles(board: [entry("a", 5, 0, 0, [:]), entry("b", 3, 0, 0, [:])])) == "a")
        #expect(holder(.champion, titles(board: [entry("a", 5, 9, 0, [:]), entry("b", 5, 9, 0, [:])])) == nil)
        #expect(holder(.champion, titles(board: [entry("a", 5, 9, 0, [:]), entry("b", 5, 10, 0, [:])])) == "b")
        #expect(holder(.champion, titles(board: [entry("a", 0, 0, 0, [:]), entry("b", 0, 0, 0, [:])])) == nil)
    }

    @Test func streakNeedsThreeDaysAndNoTie() {
        let board = [LeagueFixtures.entry("a", chapters: 1), LeagueFixtures.entry("b", chapters: 1)]
        #expect(holder(.streak, titles(board: board, streaks: ["a": 4, "b": 2])) == "a")
        #expect(holder(.streak, titles(board: board, streaks: ["a": 2, "b": 2])) == nil)
        #expect(holder(.streak, titles(board: board, streaks: ["a": 5, "b": 5])) == nil)
    }

    @Test func bingeLordHasTheBiggestDay() {
        let board = [LeagueFixtures.entry("a", chapters: 9), LeagueFixtures.entry("b", chapters: 9)]
        let daily = [
            DailyRow(userID: "a", day: "2026-11-01", chapters: 3, seconds: 0),
            DailyRow(userID: "a", day: "2026-11-02", chapters: 6, seconds: 0),
            DailyRow(userID: "b", day: "2026-11-01", chapters: 9, seconds: 0),
        ]
        #expect(holder(.bingeLord, titles(board: board, daily: daily)) == "b")
    }

    @Test func nightOwlAndEarlyBirdCountTheirHours() {
        let board = [LeagueFixtures.entry("a", chapters: 9), LeagueFixtures.entry("b", chapters: 9)]
        let hours = [
            HourRow(userID: "a", hour: 0, chapters: 2),
            HourRow(userID: "a", hour: 4, chapters: 2),
            HourRow(userID: "b", hour: 3, chapters: 3),
            HourRow(userID: "b", hour: 5, chapters: 1),
            HourRow(userID: "a", hour: 8, chapters: 1),
            HourRow(userID: "b", hour: 9, chapters: 5),
        ]
        let result = titles(board: board, hours: hours)
        #expect(holder(.nightOwl, result) == "a")
        // 05–08: a 1, b 1 (09:00 doesn't count) → tie, nobody.
        #expect(holder(.earlyBird, result) == nil)
    }

    @Test func marathonerAndExplorer() {
        let board = [
            LeagueFixtures.entry("a", chapters: 3, seconds: 900, series: 4),
            LeagueFixtures.entry("b", chapters: 5, seconds: 600, series: 2),
        ]
        let result = titles(board: board)
        #expect(holder(.marathoner, result) == "a")
        #expect(holder(.explorer, result) == "a")
    }

    @Test func speedReaderNeedsTwentyTimedChapters() {
        let board = [
            LeagueFixtures.entry("a", chapters: 20, seconds: 2000),
            LeagueFixtures.entry("b", chapters: 40, seconds: 6000),
            LeagueFixtures.entry("c", chapters: 19, seconds: 19),
            LeagueFixtures.entry("d", chapters: 50, seconds: 0),
        ]
        #expect(holder(.speedReader, titles(board: board)) == "a")
        let tie = [
            LeagueFixtures.entry("a", chapters: 20, seconds: 2000),
            LeagueFixtures.entry("b", chapters: 40, seconds: 4000),
        ]
        #expect(holder(.speedReader, titles(board: tie)) == nil)
    }

    @Test func genreKingsForTheLeaguesTopThreeGenres() {
        let board = [
            LeagueFixtures.entry("a", chapters: 30, genres: ["Action": 10, "Drama": 4, "Comedy": 6, "Horror": 1]),
            LeagueFixtures.entry("b", chapters: 30, genres: ["Action": 7, "Drama": 6, "Comedy": 6, "Romance": 2]),
        ]
        let result = titles(board: board)
        let kings = result.filter { $0.kind == .genreKing }
        #expect(kings.map(\.genre) == ["Action", "Comedy", "Drama"])
        #expect(holder(.genreKing, result, genre: "Action") == "a")
        #expect(holder(.genreKing, result, genre: "Comedy") == nil)
        #expect(holder(.genreKing, result, genre: "Drama") == "b")
        #expect(kings.first?.label == "🎭 Genre King · Action")
    }

    @Test func genreKingNeedsFiveChapters() {
        let board = [LeagueFixtures.entry("a", chapters: 4, genres: ["Action": 4])]
        #expect(holder(.genreKing, titles(board: board), genre: "Action") == nil)
    }
}

extension LeagueFixtures {
    static func quick(_ id: String, _ chapters: Int, _ seconds: Int, _ series: Int, _ genres: [String: Int])
        -> BoardEntry {
        entry(id, chapters: chapters, seconds: seconds, series: series, genres: genres)
    }
}

struct ReadUploadTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func read(_ chapter: String, lastRead: Millis, timeRead: Millis = 60000) -> ReadChapterEntry {
        ReadChapterEntry(
            sourceID: 1,
            sourceName: "Source",
            mangaURL: "/manga/a",
            mangaTitle: "Manga A",
            thumbnailURL: "https://example.com/a.jpg",
            genre: "Action, Comedy",
            chapterURL: chapter,
            chapterName: "Chapter 1",
            chapterNumber: 1,
            lastRead: lastRead,
            timeRead: timeRead
        )
    }

    @Test func buildsRowsPerTheContract() throws {
        var entry = read("/chapter/1", lastRead: 1_799_000_000_000, timeRead: 125_900)
        entry.genre = " Action ,, Comedy ,a,b,c,d,e,f,g,h,i,j,k "
        let row = try #require(ReadUploadBuilder.row(entry))
        #expect(row.clientID == "086c33067f5f5487e526196cc6d0c70d")
        #expect(row.seriesKey == "80f68ee5e91633713878aea2a16fa352")
        #expect(row.readAt == Date(timeIntervalSince1970: 1_799_000_000))
        #expect(row.durationS == 125)
        #expect(row.genres.count == 12)
        #expect(row.genres.prefix(3) == ["Action", "Comedy", "a"])
        #expect(row.coverURL == "https://example.com/a.jpg")
        #expect(row.chapterNumber == 1)
    }

    @Test func clampsAndFallsBack() throws {
        var entry = read("/chapter/1", lastRead: 1_799_000_000_000, timeRead: 200_000_000)
        entry.chapterNumber = -1
        entry.thumbnailURL = "file:///cover.jpg"
        entry.sourceName = nil
        let row = try #require(ReadUploadBuilder.row(entry, fallbackSourceName: "Local source"))
        #expect(row.durationS == 86400)
        #expect(row.chapterNumber == nil)
        #expect(row.coverURL == nil)
        #expect(row.sourceName == "Local source")
        #expect(ReadUploadBuilder.duration(millis: -5000) == 0)
        #expect(ReadUploadBuilder.cover("HTTP://x.com/a.png") == "HTTP://x.com/a.png")
        #expect(ReadUploadBuilder.cover(nil) == nil)
    }

    @Test func chaptersWithoutHistoryAreNeverSent() {
        #expect(ReadUploadBuilder.row(read("/marked", lastRead: 0)) == nil)
        let plan = ReadUploadBuilder.plan([read("/marked", lastRead: 0)], state: ReadUploadState(arena: true))
        #expect(plan.rows.isEmpty)
        #expect(plan.state.cursor == 0)
    }

    @Test func batchesOfAtMost500() {
        let batches = ReadUploadBuilder.batches(Array(0 ..< 1201))
        #expect(batches.map(\.count) == [500, 500, 201])
        #expect(ReadUploadBuilder.batches([Int]()).isEmpty)
    }

    @Test func newPlayersStartAtZero() {
        // Registration (or the join time): the cursor starts there, nothing older is ever sent.
        let start = ReadUploadBuilder.started(ReadUploadState(), at: now)
        let joined = ReadUploadBuilder.millis(now)
        #expect(start == ReadUploadState(cursor: joined, arena: true))
        let entries = [
            read("/before", lastRead: joined - 1),
            read("/c1", lastRead: joined + 10),
            read("/c2", lastRead: joined + 20),
            read("/marked", lastRead: 0),
        ]
        let first = ReadUploadBuilder.plan(entries, state: start)
        #expect(first.rows.count == 2)
        #expect(first.state.cursor == joined + 20)

        // Next run: the newest is re-sent (idempotent); chapters without history never are.
        let second = ReadUploadBuilder.plan(entries + [read("/c3", lastRead: joined + 30)], state: first.state)
        #expect(second.rows.map(\.clientID).sorted() == [
            FriendsHash.clientID(sourceID: 1, mangaURL: "/manga/a", chapterURL: "/c2"),
            FriendsHash.clientID(sourceID: 1, mangaURL: "/manga/a", chapterURL: "/c3"),
        ].sorted())
        #expect(second.state.cursor == joined + 30)
    }

    @Test func v1BackfillMovesTheCursorToTheArenaStartOnce() throws {
        // A v1 file: backfilled, cursor at the newest read sent, no arena flag.
        let legacy = try JSONDecoder().decode(
            ReadUploadState.self,
            from: Data(#"{"cursor":1700000000000,"backfilled":true}"#.utf8)
        )
        #expect(legacy == ReadUploadState(cursor: 1_700_000_000_000, backfilled: true, arena: false))
        let moved = ReadUploadBuilder.started(legacy, at: now)
        #expect(moved.cursor == ReadUploadBuilder.millis(now))
        #expect(moved.arena)
        // Later runs keep their own cursor, even past the start.
        let later = ReadUploadState(cursor: ReadUploadBuilder.millis(now) + 5000, backfilled: true, arena: true)
        #expect(ReadUploadBuilder.started(later, at: now.addingTimeInterval(86400)) == later)
        // A cursor already past the start is never moved back.
        let ahead = ReadUploadState(cursor: ReadUploadBuilder.millis(now) + 9000, backfilled: true)
        #expect(ReadUploadBuilder.started(ahead, at: now).cursor == ReadUploadBuilder.millis(now) + 9000)
    }

    @Test func uploaderStartsAtTheJoinTimeAndRemembers() async throws {
        let database = try AppDatabase.inMemory()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let uploader = ReadUploader(directory: directory)
        let service = RecordingService()
        let sent = try await uploader.sync(
            database: database,
            service: service,
            userID: "u",
            localSourceName: nil,
            start: now,
            now: now.addingTimeInterval(60)
        )
        #expect(sent == ReadSyncResult())
        #expect(await uploader.state(userID: "u") == ReadUploadState(
            cursor: ReadUploadBuilder.millis(now),
            arena: true
        ))
        await uploader.reset(userID: "u")
        #expect(await uploader.state(userID: "u") == ReadUploadState())
        await uploader.begin(userID: "u", at: now)
        #expect(await uploader.state(userID: "u").cursor == ReadUploadBuilder.millis(now))
    }
}

/// Records uploads; everything else is unused.
private actor RecordingService: FriendsService {
    var uploads: [[ReadRow]] = []

    func userID() -> String? {
        "u"
    }

    func signUp() -> String {
        "u"
    }

    func signOut() {}
    func profile(id _: String) -> FriendsProfile? {
        nil
    }

    func saveProfile(_ profile: FriendsProfile) -> FriendsProfile {
        profile
    }

    func uploadAvatar(jpeg _: Data) -> String {
        ""
    }

    func leagues() -> [FriendsLeague] {
        []
    }

    func members(league _: String) -> [MemberRow] {
        []
    }

    func challenges() -> [Challenge] {
        []
    }

    func challengeBoard(id _: Int) -> [ChallengeScore] {
        []
    }

    func leave(league _: String) {}

    func uploadReads(_ rows: [ReadRow]) {
        uploads.append(rows)
    }

    func board(league _: String, from _: Date, to _: Date) -> [BoardEntry] {
        []
    }

    func daily(league _: String, from _: Date, to _: Date) -> [DailyRow] {
        []
    }

    func hours(league _: String, from _: Date, to _: Date) -> [HourRow] {
        []
    }

    func feed(league _: String, limit _: Int) -> [FeedRow] {
        []
    }
}

/// Answers requests from a handler and records them.
final class FakeFriendsTransport: FriendsTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [URLRequest] = []
    private let handler: @Sendable (URLRequest, Int) -> (Int, String)

    init(handler: @escaping @Sendable (URLRequest, Int) -> (Int, String)) {
        self.handler = handler
    }

    var requests: [URLRequest] {
        lock.withLock { log }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let index = lock.withLock {
            log.append(request)
            return log.count - 1
        }
        let (status, body) = handler(request, index)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), response)
    }
}

struct FriendsSessionTests {
    private let config = FriendsConfig(baseURL: URL(string: "https://x.supabase.co")!, key: "anon")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private static func tokenBody(_ access: String) -> String {
        #"{"access_token":"\#(access)","refresh_token":"r-\#(access)","expires_in":3600,"user":{"id":"u1"}}"#
    }

    private func session(expiresIn: TimeInterval) -> FriendsSession {
        FriendsSession(
            accessToken: "old",
            refreshToken: "r-old",
            expiresAt: now.addingTimeInterval(expiresIn),
            userID: "u1"
        )
    }

    @Test func signUpStoresTheSession() async throws {
        let storage = MemorySessionStorage()
        let transport = FakeFriendsTransport { _, _ in (200, Self.tokenBody("new")) }
        let client = FriendsClient(config: config, transport: transport, storage: storage, now: { [now] in now })
        #expect(try await client.signUp() == "u1")
        #expect(storage.load()?.accessToken == "new")
        #expect(transport.requests.first?.url?.path == "/auth/v1/signup")
        #expect(transport.requests.first?.value(forHTTPHeaderField: "apikey") == "anon")
    }

    @Test func refreshesBeforeAnExpiringToken() async throws {
        let storage = MemorySessionStorage(session(expiresIn: 30))
        let transport = FakeFriendsTransport { request, _ in
            request.url?.path == "/auth/v1/token" ? (200, Self.tokenBody("fresh")) : (200, "[]")
        }
        let client = FriendsClient(config: config, transport: transport, storage: storage, now: { [now] in now })
        _ = try await client.leagues()
        let requests = transport.requests
        #expect(requests.count == 2)
        #expect(requests[0].url?.query == "grant_type=refresh_token")
        #expect(requests[1].value(forHTTPHeaderField: "Authorization") == "Bearer fresh")
        #expect(storage.load()?.refreshToken == "r-fresh")
    }

    @Test func retriesOnceAfter401() async throws {
        let storage = MemorySessionStorage(session(expiresIn: 3000))
        let transport = FakeFriendsTransport { request, _ in
            if request.url?.path == "/auth/v1/token" {
                return (200, Self.tokenBody("fresh"))
            }
            let token = request.value(forHTTPHeaderField: "Authorization")
            return token == "Bearer old" ? (401, #"{"message":"JWT expired"}"#) : (200, "[]")
        }
        let client = FriendsClient(config: config, transport: transport, storage: storage, now: { [now] in now })
        #expect(try await client.leagues().isEmpty)
        #expect(transport.requests.map { $0.url?.path ?? "" }
            == ["/rest/v1/leagues", "/auth/v1/token", "/rest/v1/leagues"])
    }

    @Test func refusedRefreshMeansSessionExpired() async {
        let storage = MemorySessionStorage(session(expiresIn: -10))
        let transport = FakeFriendsTransport { _, _ in (400, #"{"error_description":"Invalid Refresh Token"}"#) }
        let client = FriendsClient(config: config, transport: transport, storage: storage, now: { [now] in now })
        await #expect(throws: FriendsError.sessionExpired) { try await client.leagues() }
    }

    @Test func notRegisteredWithoutASession() async {
        let transport = FakeFriendsTransport { _, _ in (200, "[]") }
        let client = FriendsClient(config: config, transport: transport, storage: MemorySessionStorage())
        await #expect(throws: FriendsError.notRegistered) { try await client.leagues() }
        #expect(transport.requests.isEmpty)
    }

    @Test func concurrentCallersShareOneRefresh() async throws {
        let storage = MemorySessionStorage(session(expiresIn: 0))
        let transport = FakeFriendsTransport { request, _ in
            request.url?.path == "/auth/v1/token" ? (200, Self.tokenBody("fresh")) : (200, "[]")
        }
        let client = FriendsClient(config: config, transport: transport, storage: storage, now: { [now] in now })
        async let first = client.leagues()
        async let second = client.leagues()
        _ = try await (first, second)
        #expect(transport.requests.count { $0.url?.path == "/auth/v1/token" } == 1)
    }

    @Test func uploadsReadsWithTheOwnerAndUpsertHeader() async throws {
        let storage = MemorySessionStorage(session(expiresIn: 3000))
        let transport = FakeFriendsTransport { _, _ in (201, "") }
        let client = FriendsClient(config: config, transport: transport, storage: storage, now: { [now] in now })
        let row = ReadRow(
            clientID: "c",
            readAt: now,
            seriesKey: "s",
            seriesTitle: "T",
            coverURL: nil,
            sourceName: nil,
            chapterName: "Ch",
            chapterNumber: nil,
            genres: ["A"],
            durationS: 5
        )
        try await client.uploadReads([row])
        let request = try #require(transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "Prefer")?.contains("resolution=merge-duplicates") == true)
        let body = try #require(request.httpBody)
        let objects = try #require(try JSONSerialization.jsonObject(with: body) as? [[String: Any]])
        #expect(objects.first?["user_id"] as? String == "u1")
        #expect(objects.first?["client_id"] as? String == "c")
        #expect(objects.first?["duration_s"] as? Int == 5)
    }

    @Test func readsChallengesAndMembersAndLeaves() async throws {
        let storage = MemorySessionStorage(session(expiresIn: 3000))
        let transport = FakeFriendsTransport { request, _ in
            switch request.url?.path {
            case "/rest/v1/challenges":
                (
                    200,
                    #"[{"id":1,"title":"Grand Opening","emoji":"🎉","description":"d","metric":"best_day","#
                        + #""genre":null,"starts_at":"2026-11-11T10:00:00+00:00","ends_at":"2026-11-15T23:00:00+00:00"}]"#
                )
            case "/rest/v1/rpc/challenge_board":
                (200, #"[{"user_id":"u1","score":12.5},{"user_id":"u2","score":"3"}]"#)
            case "/rest/v1/league_members":
                (
                    200,
                    request.httpMethod == "DELETE" ? "" : #"[{"user_id":"u1","joined_at":"2026-11-11T10:00:00+00:00"}]"#
                )
            default:
                (404, "")
            }
        }
        let client = FriendsClient(config: config, transport: transport, storage: storage, now: { [now] in now })
        let challenges = try await client.challenges()
        #expect(challenges.first?.metric == .bestDay)
        #expect(challenges.first?.startsAt == Date(timeIntervalSince1970: 1_794_391_200))
        #expect(try await client.challengeBoard(id: 1) == [
            ChallengeScore(userID: "u1", score: 12.5), ChallengeScore(userID: "u2", score: 3),
        ])
        #expect(try await client.members(league: Arena.leagueID).first?.userID == "u1")
        try await client.leave(league: Arena.leagueID)
        let requests = transport.requests
        let board = try #require(requests.first { $0.url?.path == "/rest/v1/rpc/challenge_board" })
        let body = try #require(board.httpBody.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Int] })
        #expect(body == ["p_challenge": 1])
        let leave = try #require(requests.last)
        #expect(leave.httpMethod == "DELETE")
        #expect(leave.url?.query?.contains("user_id=eq.u1") == true)
    }

    @Test func arenaLeagueHasNoCreator() throws {
        let json = #"[{"id":"0a12e000-0000-4000-8000-000000000001","name":"The Reading Arena","#
            + #""invite_code":"ARENA1","timezone":"Europe/Belgrade","created_by":null,"#
            + #""created_at":"2026-11-11T10:00:00+00:00"}]"#
        let leagues = try FriendsJSON.decoder().decode([FriendsLeague].self, from: Data(json.utf8))
        #expect(FriendsStore.pickArena(leagues)?.timeZone.identifier == "Europe/Belgrade")
        #expect(leagues.first?.createdBy == nil)
    }
}
