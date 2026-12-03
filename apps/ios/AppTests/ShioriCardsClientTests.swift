import Foundation
import Testing
@testable import Tachiyomi

/// Shiori Cards requests (backend/README.md v7) against a scripted transport.
struct ShioriCardsClientTests {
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
                userID: "U1"
            )),
            now: { [now] in now }
        )
    }

    private func body(_ request: URLRequest?) -> [String: Any] {
        request?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    private static let cardJSON = """
    {"id":"c1","owner":"u1","serial":42,"grade":"E","theme":"action","effects":["ember_particles","foil_noise"],
    "card_name":"The Crimson Swordsman","flavor":"One blade.","stats":{"power":70,"aura":60,"drama":40},
    "accent_hex":"#F97316","scores":{"composition":7,"emotion":8,"action":9,"iconic":7.5,"art_quality":8,
    "suggested_grade":"E","quality":7.85,"base_grade":"L","luck":"none"},"series_key":"abc",
    "series_title":"Solo Leveling","source_name":"MangaDex","chapter_name":"Chapter 201","chapter_number":201,
    "genres":["Action"],"art_path":"u1/x.jpg","created_at":"2026-11-12T10:00:00.123456+00:00","season":1,
    "favorite":false,"frame_status":"pending","frame_path":null,"frame_started_at":null}
    """

    private let context = CardSeriesContext(
        seriesTitle: "Solo Leveling",
        sourceName: "MangaDex",
        chapterName: "Chapter 201",
        chapterNumber: nil,
        genres: ["Action", "Fantasy"],
        seriesKey: "abc"
    )

    private var pullRequest: CardPullRequest {
        CardPullRequest(artPath: "u1/x.jpg", context: context)
    }

    @Test func artUploadsIntoTheOwnersFolder() async throws {
        let transport = FakeFriendsTransport { _, _ in (200, #"{"Key":"card-art/u1/x.jpg"}"#) }
        let path = try await client(transport).uploadCardArt(jpeg: Data([1, 2, 3]))
        let request = try #require(transport.requests.first)
        #expect(path.hasPrefix("u1/") && path.hasSuffix(".jpg"))
        #expect(request.url?.path == "/storage/v1/object/card-art/\(path)")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "image/jpeg")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer t")
        #expect(request.httpMethod == "POST")
    }

    @Test func pullSendsTheSeriesContextAndDecodesTheCard() async throws {
        let transport = FakeFriendsTransport { _, _ in
            (200, #"{"valid":true,"card":\#(Self.cardJSON),"pulls_today":3,"daily_limit":10,"frame_job":"client"}"#)
        }
        let result = try await client(transport).pullCard(pullRequest)
        let request = try #require(transport.requests.first)
        #expect(request.url?.path == "/functions/v1/pull-card")
        #expect(request.httpMethod == "POST")
        #expect(request.timeoutInterval == FriendsClient.pullTimeout)
        let sent = body(request)
        #expect(sent["art_path"] as? String == "u1/x.jpg")
        #expect(sent["series_title"] as? String == "Solo Leveling")
        #expect(sent["series_key"] as? String == "abc")
        #expect(sent["genres"] as? [String] == ["Action", "Fantasy"])
        #expect(sent["chapter_number"] is NSNull)
        guard case let .card(card, pulls, startFrame) = result else {
            Issue.record("expected a card")
            return
        }
        #expect(pulls == 3 && startFrame)
        #expect(card.grade == .epic && card.theme == .action)
        #expect(card.stats.total == 170)
        #expect(card.frameStatus == .pending)
        #expect(card.scores?.artQuality == 8)
    }

    @Test func cardNameIsSentOnlyWhenTyped() async throws {
        let transport = FakeFriendsTransport { _, _ in
            (200, #"{"valid":false,"reason":"No.","pulls_today":1,"daily_limit":10}"#)
        }
        let api = client(transport)
        _ = try await api.pullCard(pullRequest)
        _ = try await api.pullCard(CardPullRequest(artPath: "u1/x.jpg", context: context, cardName: ""))
        _ = try await api.pullCard(CardPullRequest(artPath: "u1/x.jpg", context: context, cardName: "  \n "))
        _ = try await api.pullCard(CardPullRequest(artPath: "u1/x.jpg", context: context, cardName: "  Sung Jinwoo "))
        let sent = transport.requests.map { body($0) }
        #expect(sent.count == 4)
        for omitted in sent.prefix(3) {
            #expect(omitted["card_name"] == nil)
            #expect(omitted["art_path"] as? String == "u1/x.jpg")
        }
        #expect(sent[3]["card_name"] as? String == "Sung Jinwoo")
    }

    @Test func cardNameIsCutToTheLimit() {
        let long = String(repeating: "a", count: 40)
        let request = CardPullRequest(artPath: "u1/x.jpg", context: context, cardName: long)
        #expect(request.cardName?.count == CardRules.nameLimit)
        #expect(CardRules.nameLimit == 28)
        #expect(CardRules.normalizedName(String(repeating: "b", count: 27) + "  c") == String(
            repeating: "b",
            count: 27
        ))
        #expect(CardRules.normalizedName(nil) == nil)
        #expect(CardRules.limitedNameInput(long).count == 28)
        #expect(CardRules.limitedNameInput("Ai\nHoshino") == "Ai Hoshino")
    }

    @Test func notAPanelIsNotACard() async throws {
        let transport = FakeFriendsTransport { _, _ in
            (200, #"{"valid":false,"reason":"That's a settings screen.","pulls_today":2,"daily_limit":10}"#)
        }
        let result = try await client(transport).pullCard(pullRequest)
        #expect(result == .invalid(reason: "That's a settings screen.", pullsToday: 2))
    }

    @Test func limitAndJudgeErrorsAreFriendly() async throws {
        let limited = FakeFriendsTransport { _, _ in
            (429, #"{"error":"daily_limit","message":"Come back tomorrow (10/10 today)"}"#)
        }
        await #expect(throws: CardPullError.dailyLimit(used: 10, limit: 10)) {
            _ = try await client(limited).pullCard(pullRequest)
        }
        #expect(CardPullError.dailyLimit(used: 10, limit: 10)
            .localizedDescription == "Come back tomorrow (10/10 today)")
        let busy = FakeFriendsTransport { _, _ in (502, #"{"error":"judge_unavailable","message":"Busy judge"}"#) }
        await #expect(throws: CardPullError.judgeUnavailable("Busy judge")) {
            _ = try await client(busy).pullCard(pullRequest)
        }
    }

    @Test func lockdownErrorsShowTheServersWords() async throws {
        let global = FakeFriendsTransport { _, _ in
            (429, #"{"error":"global_limit","message":"The card judge is resting for today. Try again tomorrow."}"#)
        }
        await #expect(throws: CardPullError.other("The card judge is resting for today. Try again tomorrow.")) {
            _ = try await client(global).pullCard(pullRequest)
        }
        let closed = FakeFriendsTransport { _, _ in
            (403, #"{"error":"league_private","message":"This League is private."}"#)
        }
        await #expect(throws: CardPullError.other(FriendsError.leaguePrivate)) {
            _ = try await client(closed).pullCard(pullRequest)
        }
    }

    @Test func albumFeedFavouriteDeleteAndImages() async throws {
        let transport = FakeFriendsTransport { request, _ in
            request.httpMethod == "GET" || request.url?.path.hasSuffix("card_feed") == true
                ? (200, "[\(Self.cardJSON)]") : (204, "")
        }
        let api = client(transport)
        let mine = try await api.cards(owner: "u1", limit: 500)
        #expect(mine.first?.serialText == "No. 0042")
        _ = try await api.cardFeed(limit: 50)
        try await api.setFavorite(cardID: "c1", true)
        try await api.deleteCard(mine[0])
        _ = try await api.cardImage(bucket: CardBucket.frames, path: "c1.png")
        let requests = transport.requests
        #expect(requests[0].url?.query?.contains("owner=eq.u1") == true)
        #expect(requests[1].url?.path == "/rest/v1/rpc/card_feed")
        #expect(body(requests[1])["p_limit"] as? Int == 50)
        #expect(requests[2].httpMethod == "PATCH")
        #expect(body(requests[2])["favorite"] as? Bool == true)
        #expect(requests[3].httpMethod == "DELETE")
        #expect(requests[3].url?.query?.contains("owner=eq.U1") == true)
        #expect(requests[4].url?.path == "/storage/v1/object/card-art/u1/x.jpg")
        #expect(requests[5].url?.path == "/storage/v1/object/authenticated/card-frames/c1.png")
    }

    @Test func frameStartIsOneCallWithTheCardID() async throws {
        let transport = FakeFriendsTransport { _, _ in (202, "{}") }
        try await client(transport).startCardFrame(cardID: "c1")
        #expect(transport.requests.first?.url?.path == "/functions/v1/frame-card")
        #expect(body(transport.requests.first)["card_id"] as? String == "c1")
    }
}
