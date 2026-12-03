import Foundation
import Testing
@testable import Tachiyomi

/// Suggestions (backend/README.md, "v3"): JSON, requests and the shared rules.
struct SuggestionCodingTests {
    static let row = #"""
    {"id":"a1","from_user":"u2","to_user":"u1","source_id":"8531542650987673943","source_name":"Flame Comics",
     "manga_url":"/series/abc","title":"Omniscient Reader","cover_url":"https://x/c.jpg","genres":["Action"],
     "note":"read it","status":"added","created_at":"2026-11-12T10:20:00.123456+00:00",
     "responded_at":"2026-11-12 11:00:00+00"}
    """#

    @Test func decodesARowKeepingTheFull64BitSourceID() throws {
        let decoded = try FriendsJSON.decoder().decode(Suggestion.self, from: Data(Self.row.utf8))
        #expect(decoded.sourceID == "8531542650987673943")
        #expect(decoded.source == 8_531_542_650_987_673_943)
        #expect(decoded.status == .added)
        #expect(decoded.note == "read it")
        #expect(decoded.createdAt == FriendsJSON.parseDate("2026-11-12T10:20:00.123Z"))
        #expect(decoded.respondedAt == FriendsJSON.parseDate("2026-11-12T11:00:00Z"))
        #expect(decoded.matches(source: 8_531_542_650_987_673_943, url: "/series/abc"))
        #expect(!decoded.matches(source: 8_531_542_650_987_673_942, url: "/series/abc"))
    }

    @Test func toleratesNullsAndANumericSourceID() throws {
        let json = #"""
        {"id":"a","from_user":"u2","to_user":"u1","source_id":7,"source_name":null,"manga_url":"/m",
         "title":"T","cover_url":null,"genres":null,"note":null,"status":"pending",
         "created_at":"2026-11-12T10:20:00Z","responded_at":null}
        """#
        let decoded = try FriendsJSON.decoder().decode(Suggestion.self, from: Data(json.utf8))
        #expect(decoded.sourceID == "7")
        #expect(decoded.genres.isEmpty)
        #expect(decoded.respondedAt == nil)
        #expect(decoded.status == .pending)
    }

    @Test func draftAppliesTheValueRules() {
        let draft = SuggestionDraft(
            sourceID: 2_499_283_573_021_220_255,
            sourceName: "  MangaDex ",
            mangaURL: "/title/x",
            title: "X",
            coverURL: "file:///local.jpg",
            genre: " Action, , Drama ,"
        )
        #expect(draft.sourceName == "MangaDex")
        #expect(draft.coverURL == nil)
        #expect(draft.genres == ["Action", "Drama"])
        let long = String(repeating: "a", count: 250)
        #expect(SuggestionDraft.normalizedNote("  hi  ") == "hi")
        #expect(SuggestionDraft.normalizedNote("   ") == nil)
        #expect(SuggestionDraft.normalizedNote(long)?.count == 200)
        let rows = draft.rows(from: "me", to: ["a", "me", "b"], note: "")
        #expect(rows.map(\.toUser) == ["a", "b"])
        #expect(rows.allSatisfy { $0.sourceID == "2499283573021220255" && $0.fromUser == "me" && $0.note == nil })
    }

    @Test func uploadEncodesEveryKeyWithNulls() throws {
        let row = SuggestionUpload(
            fromUser: "me", toUser: "a", sourceID: "1", sourceName: nil, mangaURL: "/m", title: "T",
            coverURL: nil, genres: [], note: nil
        )
        let object = try #require(try JSONSerialization.jsonObject(with: FriendsJSON.encoder().encode(row))
            as? [String: Any])
        #expect(Set(object.keys) == [
            "from_user", "to_user", "source_id", "source_name", "manga_url", "title", "cover_url", "genres", "note",
        ])
        #expect(object["note"] is NSNull)
        #expect(object["source_id"] as? String == "1")
    }
}

struct SuggestionRulesTests {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func suggestion(
        _ id: String,
        from: String,
        to: String,
        status: SuggestionStatus = .pending,
        ago: TimeInterval,
        source: String = "5",
        url: String? = nil
    ) -> Suggestion {
        Suggestion(
            id: id, fromUser: from, toUser: to, sourceID: source, mangaURL: url ?? "/\(id)", title: id.uppercased(),
            status: status, createdAt: base.addingTimeInterval(-ago),
            respondedAt: status == .pending ? nil : base.addingTimeInterval(-ago / 2)
        )
    }

    private var sample: [Suggestion] {
        [
            suggestion("a", from: "k", to: "me", status: .added, ago: 10),
            suggestion("b", from: "k", to: "me", ago: 100),
            suggestion("c", from: "me", to: "k", status: .added, ago: 50),
            suggestion("d", from: "k", to: "me", status: .dismissed, ago: 5),
            suggestion("e", from: "k", to: "me", ago: 20),
            suggestion("f", from: "me", to: "k", ago: 1),
        ]
    }

    @Test func listsBadgeAndAccepted() {
        #expect(SuggestionRules.forMe(sample, me: "me").map(\.id) == ["e", "b", "d", "a"])
        #expect(SuggestionRules.sent(sample, me: "me").map(\.id) == ["f", "c"])
        #expect(SuggestionRules.badge(sample, me: "me") == 2)
        #expect(SuggestionRules.accepted(sample, by: "me") == 1)
        #expect(SuggestionRules.accepted(sample, by: "k") == 1)
    }

    @Test func pendingSuggestionsAlreadyInTheLibraryCountAsAdded() {
        let all = sample + [suggestion("g", from: "k", to: "me", ago: 3, source: "bad")]
        let library: Set = ["5|/b", "5|/a", "5|/f", "5|/g"]
        let added = SuggestionRules.alreadyAdded(all, me: "me") { library.contains("\($0)|\($1)") }
        // Only pending ones to me: not "a" (answered), not "f" (sent by me), not "g" (no numeric id).
        #expect(added == ["b"])
        let answered = SuggestionRules.answering(all, ids: Set(added), status: .added, at: base)
        #expect(answered.first { $0.id == "b" }?.status == .added)
        #expect(answered.first { $0.id == "b" }?.respondedAt == base)
        #expect(SuggestionRules.answering(all, ids: ["a"], status: .pending, at: base).first?.respondedAt == nil)
    }

    @Test func pendingSuggestionsAddedFromAnotherSourceMatchByTitle() {
        var other = suggestion("g", from: "k", to: "me", ago: 3, source: "bad")
        other.title = "Swordmaster's Youngest Son"
        let all = sample + [other]
        let titles: Set = [SuggestionRules.titleKey("SWORDMASTERS youngest son!")]
        let added = SuggestionRules.alreadyAdded(all, me: "me", libraryTitles: titles) { _, _ in false }
        #expect(added == ["g"])
        #expect(SuggestionRules.titleKey("Swordmaster's Youngest Son") == "swordmastersyoungestson")
        #expect(SuggestionRules.alreadyAdded(all, me: "me", libraryTitles: [""]) { _, _ in false }.isEmpty)
    }

    @Test func eventsAndTasteMaker() {
        let events = SuggestionRules.events(sample, me: "me", name: { $0 == "k" ? "Kai" : $0 })
        #expect(events.map(\.text) == [
            "You suggested F to Kai", "Kai suggested D", "Kai suggested A",
        ])
        #expect(SuggestionRules.events(sample, me: "me", name: { $0 }, limit: 20)
            .contains { $0.emoji == "✅" && $0.text == "k added C" })
        let achievements = SuggestionRules.withTasteMaker(AchievementStats().all, accepted: 3)
        #expect(achievements.first { $0.achievement == .tasteMaker }?.unlocked == true)
        #expect(AchievementStats(suggestionsAccepted: 2).progress(.tasteMaker).unlocked == false)
        #expect(SuggestionRules.sentMessage(names: ["Kai"]) == "Suggested to Kai")
        #expect(SuggestionRules.sentMessage(names: ["Kai", "Mo"]) == "Suggested to 2 friends")
    }
}

struct SuggestionsClientTests {
    private let config = FriendsConfig(baseURL: URL(string: "https://x.supabase.co")!, key: "anon")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func client(_ transport: FakeFriendsTransport) -> FriendsClient {
        let storage = MemorySessionStorage(FriendsSession(
            accessToken: "t",
            refreshToken: "r",
            expiresAt: now.addingTimeInterval(3000),
            userID: "me"
        ))
        return FriendsClient(config: config, transport: transport, storage: storage, now: { [now] in now })
    }

    private func query(_ request: URLRequest) -> [String: String] {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    @Test func sendsAnUpsertPerFriend() async throws {
        let transport = FakeFriendsTransport { _, _ in (201, "[\(SuggestionCodingTests.row)]") }
        let draft = SuggestionDraft(
            sourceID: 9_007_199_254_740_993, sourceName: "S", mangaURL: "/m", title: "T", coverURL: nil, genre: nil
        )
        let saved = try await client(transport).sendSuggestions(draft.rows(from: "me", to: ["a", "b"], note: "x"))
        #expect(saved.count == 1)
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/rest/v1/suggestions")
        #expect(query(request)["on_conflict"] == "from_user,to_user,source_id,manga_url")
        #expect(request.value(forHTTPHeaderField: "Prefer") == "resolution=merge-duplicates,return=representation")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer t")
        let body = try #require(request.httpBody)
        let objects = try #require(try JSONSerialization.jsonObject(with: body) as? [[String: Any]])
        #expect(objects.map { $0["to_user"] as? String } == ["a", "b"])
        // 2^53 + 1 survives as text.
        #expect(objects.first?["source_id"] as? String == "9007199254740993")
        #expect(objects.first?["note"] as? String == "x")
    }

    @Test func listsAnswersMarksAndWithdraws() async throws {
        let transport = FakeFriendsTransport { request, _ in
            request.httpMethod == "GET" ? (200, "[\(SuggestionCodingTests.row)]") : (200, "[]")
        }
        let client = client(transport)
        #expect(try await client.suggestions().map(\.id) == ["a1"])
        try await client.answerSuggestion(id: "a1", status: .dismissed)
        try await client.markSuggestionsAdded(ids: ["a1", "a2"])
        try await client.markSuggestionsAdded(ids: [])
        try await client.withdrawSuggestion(id: "a3")
        let requests = transport.requests
        #expect(requests.map(\.httpMethod) == ["GET", "PATCH", "PATCH", "DELETE"])
        #expect(query(requests[0]) == ["select": "*", "order": "created_at.desc", "limit": "500"])
        #expect(query(requests[1]) == ["id": "eq.a1", "to_user": "eq.me"])
        let answer = try #require(requests[1].httpBody.flatMap {
            try JSONSerialization.jsonObject(with: $0) as? [String: String]
        })
        #expect(answer == ["status": "dismissed"])
        #expect(query(requests[2]) == ["id": "in.(a1,a2)", "to_user": "eq.me", "status": "eq.pending"])
        #expect(query(requests[3]) == ["id": "eq.a3", "from_user": "eq.me", "status": "eq.pending"])
    }

    @Test func serverRefusalsBecomeErrors() async {
        let transport = FakeFriendsTransport { _, _ in
            (403, #"{"message":"new row violates row-level security policy"}"#)
        }
        await #expect(throws: FriendsError.http(status: 403, message: FriendsError.leaguePrivate)) {
            try await client(transport).withdrawSuggestion(id: "x")
        }
        let hook = FakeFriendsTransport { _, _ in
            (403, #"{"code":"PT403","message":"This League is private.","details":"league_private"}"#)
        }
        let hookError = FriendsError.http(status: 403, message: FriendsError.leaguePrivate, code: "league_private")
        await #expect(throws: hookError) {
            try await client(hook).withdrawSuggestion(id: "x")
        }
    }
}
