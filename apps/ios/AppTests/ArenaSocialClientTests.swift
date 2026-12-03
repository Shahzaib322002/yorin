import Foundation
import Testing
@testable import Tachiyomi

/// v6 requests: reactions, comments, alerts, races and bets.
struct ArenaSocialClientTests {
    private let config = FriendsConfig(baseURL: URL(string: "https://x.supabase.co")!, key: "anon")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func client(_ transport: FakeFriendsTransport) -> FriendsClient {
        FriendsClient(
            config: config,
            transport: transport,
            storage: MemorySessionStorage(FriendsSession(
                accessToken: "t",
                refreshToken: "r",
                expiresAt: now.addingTimeInterval(3000),
                userID: "u1"
            )),
            now: { [now] in now }
        )
    }

    private func query(_ request: URLRequest?) -> [String: String] {
        let items = request?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { lhs, _ in lhs })
    }

    private func body(_ request: URLRequest?) -> [String: Any] {
        request?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    @Test func reactingUpsertsOnTheReadAndReactor() async throws {
        let transport = FakeFriendsTransport { _, _ in (201, "") }
        let api = client(transport)
        try await api.react(to: ReadRef(owner: "u2", clientID: "c1"), emoji: "🔥")
        try await api.removeReaction(from: ReadRef(owner: "u2", clientID: "c1"))
        let upsert = transport.requests.first
        #expect(upsert?.url?.path == "/rest/v1/feed_reactions")
        #expect(upsert?.httpMethod == "POST")
        #expect(query(upsert)["on_conflict"] == "owner_id,client_id,reactor_id")
        #expect(upsert?.value(forHTTPHeaderField: "Prefer") == "resolution=merge-duplicates,return=minimal")
        let sent = body(upsert)
        #expect(sent["owner_id"] as? String == "u2")
        #expect(sent["reactor_id"] as? String == "u1")
        #expect(sent["emoji"] as? String == "🔥")
        let delete = transport.requests.last
        #expect(delete?.httpMethod == "DELETE")
        #expect(query(delete) == ["owner_id": "eq.u2", "client_id": "eq.c1", "reactor_id": "eq.u1"])
    }

    @Test func reactionsForReadsAreChunkedByClientID() async throws {
        let transport = FakeFriendsTransport { _, _ in (200, "[]") }
        let ids = (0 ..< 150).map { "c\($0)" }
        _ = try await client(transport).reactions(clientIDs: ids + ids)
        #expect(transport.requests.count == 2)
        #expect(query(transport.requests.first)["client_id"]?.hasPrefix("in.(") == true)
    }

    @Test func newReactionsAskForOthersOnMyReadsWithTheRead() async throws {
        let transport = FakeFriendsTransport { _, _ in
            (
                200,
                #"[{"owner_id":"u1","client_id":"c1","reactor_id":"u2","emoji":"🔥","#
                    + #""created_at":"2026-11-12T10:00:00.123456+00:00","#
                    + #""reads":{"series_title":"One Piece","chapter_number":40,"chapter_name":"Ch 40"}}]"#
            )
        }
        let rows = try await client(transport).newReactions(since: "2026-11-12T09:00:00.000001+00:00")
        let sent = query(transport.requests.first)
        #expect(sent["created_at"] == "gt.2026-11-12T09:00:00.000001Z")
        #expect(transport.requests.first?.url?.query?.contains("+") == false)
        #expect(rows.first?.createdAtText == "2026-11-12T10:00:00.123456+00:00")
        #expect(sent["owner_id"] == "eq.u1")
        #expect(sent["reactor_id"] == "neq.u1")
        #expect(sent["created_at"]?.hasPrefix("gt.") == true)
        #expect(sent["select"]?.contains("reads(series_title,chapter_number,chapter_name)") == true)
        #expect(rows.first?.read?.label == "One Piece Ch. 40")
        #expect(SocialAlerts.messages(reactions: rows, comments: [], names: ["u2": "Riku"])
            == ["Riku reacted 🔥 to One Piece Ch. 40"])
    }

    @Test func commentsAreTrimmedAndRejectedWhenEmpty() async throws {
        let transport = FakeFriendsTransport { _, _ in
            (
                201,
                #"[{"id":"k","owner_id":"u2","client_id":"c1","author_id":"u1","body":"wow","#
                    + #""created_at":"2026-11-12T10:00:00+00:00"}]"#
            )
        }
        let api = client(transport)
        let saved = try await api.comment(on: ReadRef(owner: "u2", clientID: "c1"), body: "  wow \n")
        #expect(saved?.body == "wow")
        #expect(body(transport.requests.first)["body"] as? String == "wow")
        #expect(try await api.comment(on: ReadRef(owner: "u2", clientID: "c1"), body: "   ") == nil)
        #expect(transport.requests.count == 1)
    }

    @Test func betsAndRaces() async throws {
        let transport = FakeFriendsTransport { request, _ in
            switch request.url?.path {
            case "/rest/v1/rpc/arena_races":
                (
                    200,
                    #"[{"series_key":"k","user_id":"u2","series_title":"Solo Leveling","cover_url":null,"#
                        + #""chapter_number":43,"chapter_name":"Ch. 43","last_read_at":"2026-11-12T10:00:00+00:00","#
                        + #""chapters":12}]"#
                )
            default:
                (200, #"[{"user_id":"u1","challenge_id":101,"stake":50,"created_at":"2026-11-16T08:00:00+00:00"}]"#)
            }
        }
        let api = client(transport)
        let races = try await api.races()
        #expect(races.first?.chapterNumber == 43)
        let bets = try await api.bets()
        #expect(try bets == [Bet(
            userID: "u1",
            challengeID: 101,
            stake: 50,
            createdAt: #require(FriendsJSON.parseDate("2026-11-16T08:00:00+00:00"))
        )])
        let placed = try await api.placeBet(challenge: 101, stake: 50)
        #expect(placed?.stake == 50)
        let request = transport.requests.last
        #expect(request?.url?.path == "/rest/v1/bets")
        #expect(request?.httpMethod == "POST")
        #expect(body(request)["challenge_id"] as? Int == 101)
        #expect(body(request)["user_id"] as? String == "u1")
    }

    @Test func feedRowsCarryTheClientID() throws {
        let data = Data(
            (#"[{"user_id":"u2","read_at":"2026-11-12T10:00:00+00:00","series_title":"A","cover_url":null,"#
                + #""chapter_name":null,"chapter_number":1,"source_name":"S","series_key":"k","client_id":"c9"}]"#)
                .utf8
        )
        let rows = try FriendsJSON.decoder().decode([FeedRow].self, from: data)
        #expect(rows.first?.ref == ReadRef(owner: "u2", clientID: "c9"))
    }
}
