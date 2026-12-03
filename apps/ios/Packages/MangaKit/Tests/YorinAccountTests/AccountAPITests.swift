import Foundation
import MangaData
import TestSupport
import Testing
@testable import YorinAccount

/// A fixed clock for the API's expiry checks.
final class TestNow: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(_ date: Date) {
        value = date
    }

    var date: Date {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// Each test talks to its own host through `StubURLProtocol`.
struct StubServer {
    let host: String

    init(_ name: String = UUID().uuidString.lowercased()) {
        host = "\(name).yorin.test"
    }

    var config: AccountConfig {
        AccountConfig(baseURL: URL(string: "https://\(host)")!, key: "sb_publishable_test")
    }

    func api(session: AccountSession? = nil, now: TestNow = TestNow(Date(timeIntervalSince1970: 1_800_000_000)))
        -> AccountAPI {
        AccountAPI(
            config: config,
            http: StubURLProtocol.session(),
            store: MemoryTokenStore(session),
            now: { now.date }
        )
    }

    func handle(_ handler: @escaping @Sendable (URLRequest) -> StubURLProtocol.Reply) {
        StubURLProtocol.register(host: host, handler: handler)
    }

    var requests: [URLRequest] {
        StubURLProtocol.requests(to: host)
    }

    static func json(_ text: String, status: Int = 200) -> StubURLProtocol.Reply {
        .init(status: status, headers: ["Content-Type": "application/json"], body: Data(text.utf8))
    }
}

func body(_ request: URLRequest) -> CloudJSON? {
    request.httpBody.flatMap { try? JSONDecoder().decode(CloudJSON.self, from: $0) }
}

func query(_ request: URLRequest, _ name: String) -> String? {
    request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
        .queryItems?.first { $0.name == name }?.value
}

let tokenReply = """
{"access_token":"access-1","refresh_token":"refresh-1","expires_in":3600,"token_type":"bearer",
 "user":{"id":"user-1","email":"reader@example.com","user_metadata":{"full_name":"Reader","avatar_url":"https://a/b.png"}}}
"""

struct PKCETests {
    /// RFC 7636, appendix B.
    @Test func challengeMatchesTheRFCExample() {
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(pkce.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func randomVerifiersAreURLSafeAndDifferent() {
        let first = PKCE.random()
        let second = PKCE.random()
        #expect(first.verifier != second.verifier)
        #expect(first.verifier.count == 43)
        #expect(first.verifier.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        #expect(!first.challenge.contains("="))
    }
}

struct AccountAuthTests {
    @Test func authorizeURLCarriesTheChallengeAndRedirect() {
        let server = StubServer()
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        let url = server.api().authorizeURL(provider: .discord, pkce: pkce)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        #expect(url.path == "/auth/v1/authorize")
        #expect(value("provider") == "discord")
        #expect(value("redirect_to") == "yorin://auth-callback")
        #expect(value("code_challenge") == pkce.challenge)
        #expect(value("code_challenge_method") == "s256")
    }

    @Test func callbackCodeIsExchangedWithTheVerifier() async throws {
        let server = StubServer()
        server.handle { _ in StubServer.json(tokenReply) }
        let store = MemoryTokenStore()
        let api = AccountAPI(config: server.config, http: StubURLProtocol.session(), store: store)
        let pkce = PKCE.random()
        let session = try await api.completeSignIn(callback: URL(string: "yorin://auth-callback?code=abc")!, pkce: pkce)
        #expect(session.userID == "user-1")
        #expect(session.providerName == "Reader")
        #expect(store.load() == session)
        let request = try #require(server.requests.first)
        #expect(request.url?.path == "/auth/v1/token")
        #expect(query(request, "grant_type") == "pkce")
        #expect(request.value(forHTTPHeaderField: "apikey") == "sb_publishable_test")
        #expect(body(request)?["auth_code"] == .string("abc"))
        #expect(body(request)?["code_verifier"] == .string(pkce.verifier))
    }

    @Test func callbackErrorIsReported() async {
        let server = StubServer()
        await #expect(throws: AccountError.self) {
            try await server.api().completeSignIn(
                callback: URL(string: "yorin://auth-callback?error=access_denied&error_description=Denied+by+user")!,
                pkce: .random()
            )
        }
        #expect(server.requests.isEmpty)
    }

    @Test func refreshesAMinuteBeforeExpiry() async throws {
        let server = StubServer()
        let now = TestNow(Date(timeIntervalSince1970: 1_800_000_000))
        server.handle { request in
            if request.url?.path == "/auth/v1/token" {
                return StubServer.json(tokenReply.replacingOccurrences(of: "access-1", with: "access-2"))
            }
            return StubServer.json("[{\"display_name\":\"Me\",\"friend_code\":\"ABCD2345\",\"share_activity\":true}]")
        }
        let session = AccountSession(
            accessToken: "old",
            refreshToken: "refresh-0",
            expiresAt: now.date.addingTimeInterval(120),
            userID: "user-1"
        )
        let api = server.api(session: session, now: now)
        _ = try await api.profile()
        #expect(server.requests.count == 1)
        #expect(server.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer old")

        now.date = now.date.addingTimeInterval(61)
        let profile = try await api.profile()
        #expect(profile.friendCode == "ABCD2345")
        #expect(profile.shareActivity)
        let refresh = server.requests[1]
        #expect(refresh.url?.path == "/auth/v1/token")
        #expect(query(refresh, "grant_type") == "refresh_token")
        #expect(body(refresh)?["refresh_token"] == .string("refresh-0"))
        #expect(server.requests[2].value(forHTTPHeaderField: "Authorization") == "Bearer access-2")
    }

    @Test func unauthorizedRefreshesOnceAndRetries() async throws {
        let server = StubServer()
        let calls = Counter()
        server.handle { request in
            if request.url?.path == "/auth/v1/token" {
                return StubServer.json(tokenReply)
            }
            return calls.next() == 0 ? StubServer.json("{\"message\":\"JWT expired\"}", status: 401)
                : StubServer.json("[]")
        }
        let api = server.api(session: AccountSession(
            accessToken: "stale",
            refreshToken: "r",
            expiresAt: .distantFuture,
            userID: "user-1"
        ))
        #expect(try await api.devices().isEmpty)
        #expect(server.requests.map { $0.url?.path ?? "" } == ["/rest/v1/devices", "/auth/v1/token", "/rest/v1/devices"])
    }

    @Test func revokedRefreshTokenSignsOut() async throws {
        let server = StubServer()
        server.handle { _ in StubServer.json("{\"error_description\":\"Invalid Refresh Token\"}", status: 400) }
        let store = MemoryTokenStore(AccountSession(
            accessToken: "a",
            refreshToken: "r",
            expiresAt: .distantPast,
            userID: "user-1"
        ))
        let api = AccountAPI(config: server.config, http: StubURLProtocol.session(), store: store)
        await #expect(throws: AccountError.signedOut) { try await api.devices() }
        #expect(store.load() == nil)
        #expect(await api.session == nil)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.withLock {
            defer { value += 1 }
            return value
        }
    }
}

struct DeviceLoginTests {
    @Test func newDeviceStartsAndPollsUntilApproved() async throws {
        let server = StubServer()
        let polls = Counter()
        server.handle { request in
            switch (request.url?.path, body(request)?["action"]?.string) {
            case ("/functions/v1/device-login", "start"):
                return StubServer.json("""
                {"code":"Zm9vYmFyYmF6cXV4LWNvZGUtMTIzNDU2","pair_code":"0427","expires_at":"2027-01-15T08:05:00.000+00:00"}
                """)
            case ("/functions/v1/device-login", "poll"):
                return polls.next() < 2 ? StubServer.json("{\"status\":\"pending\"}")
                    : StubServer.json("{\"status\":\"approved\",\"token_hash\":\"hash-1\",\"email\":\"r@example.com\"}")
            case ("/auth/v1/verify", _):
                return StubServer.json(tokenReply)
            default:
                return StubServer.json("{}", status: 404)
            }
        }
        let api = server.api()
        let start = try await api.startDeviceLogin(deviceName: "iPad", platform: .ios)
        #expect(start.pairCode == "0427")
        #expect(start.link == "yorin://login?code=Zm9vYmFyYmF6cXV4LWNvZGUtMTIzNDU2")
        #expect(DeviceLoginStart.code(from: start.link) == start.code)
        let startRequest = try #require(server.requests.first)
        #expect(startRequest.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(body(startRequest)?["device_name"] == .string("iPad"))
        #expect(body(startRequest)?["platform"] == .string("ios"))

        var result = DeviceLoginPoll.pending
        while result == .pending {
            result = try await api.pollDeviceLogin(code: start.code)
        }
        #expect(result == .approved(tokenHash: "hash-1"))
        let session = try await api.verifyMagicLink(tokenHash: "hash-1")
        #expect(session.accessToken == "access-1")
        let verify = try #require(server.requests.last)
        #expect(body(verify)?["type"] == .string("magiclink"))
        #expect(body(verify)?["token_hash"] == .string("hash-1"))
    }

    @Test func expiredPollStops() async throws {
        let server = StubServer()
        server.handle { _ in StubServer.json("{\"status\":\"expired\"}") }
        #expect(try await server.api().pollDeviceLogin(code: String(repeating: "x", count: 32)) == .expired)
    }

    @Test func phoneApprovesWithItsOwnToken() async throws {
        let server = StubServer()
        server.handle { _ in
            StubServer.json("{\"ok\":true,\"device_name\":\"Living room TV\",\"platform\":\"tv\",\"pair_code\":\"0427\"}")
        }
        let api = server.api(session: AccountSession(
            accessToken: "phone-token",
            refreshToken: "r",
            expiresAt: .distantFuture,
            userID: "user-1"
        ))
        let approval = try await api.approveDeviceLogin(code: "Zm9vYmFyYmF6cXV4LWNvZGUtMTIzNDU2")
        #expect(approval == DeviceLoginApproval(deviceName: "Living room TV", platform: "tv", pairCode: "0427"))
        let request = try #require(server.requests.first)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer phone-token")
        #expect(body(request)?["action"] == .string("approve"))
        // The phone's tokens never travel in the body.
        #expect(body(request)?["refresh_token"] == nil)
    }

    @Test func approvingAnExpiredOrUsedCodeSaysSo() async throws {
        let server = StubServer()
        let calls = Counter()
        server.handle { _ in
            calls.next() == 0 ? StubServer.json("{\"error\":\"expired\"}", status: 410)
                : StubServer.json("{\"error\":\"used\"}", status: 409)
        }
        let api = server.api(session: AccountSession(
            accessToken: "t",
            refreshToken: "r",
            expiresAt: .distantFuture,
            userID: "u"
        ))
        await #expect(throws: AccountError.expired) { try await api.approveDeviceLogin(code: "c") }
        await #expect(throws: AccountError.used) { try await api.approveDeviceLogin(code: "c") }
    }

    @Test func loginLinksAreRecognised() {
        let code = "abcdefghijklmnopqrstuvwxyz012345"
        #expect(DeviceLoginStart.code(from: "yorin://login?code=\(code)") == code)
        #expect(DeviceLoginStart.code(from: " YORIN://login?code=\(code)\n") == code)
        #expect(DeviceLoginStart.code(from: "yorin://auth-callback?code=\(code)") == nil)
        #expect(DeviceLoginStart.code(from: "https://example.com/login?code=\(code)") == nil)
        #expect(DeviceLoginStart.code(from: "yorin://login?code=short") == nil)
    }
}

struct AccountRestTests {
    func signedIn(_ server: StubServer) -> AccountAPI {
        server.api(session: AccountSession(
            accessToken: "t",
            refreshToken: "r",
            expiresAt: .distantFuture,
            userID: "me"
        ))
    }

    @Test func pushSendsEveryTableWithContractFields() async throws {
        let server = StubServer()
        server.handle { _ in StubServer.json("3") }
        let rows = [
            CloudRow(table: .library, itemKey: "manga:7:/m", kind: "manga", data: ["title": .string("M")],
                     updatedAt: 1_764_583_200_123),
            CloudRow(table: .progress, itemKey: "manga:7:/m", unitKey: "ch:/m/1", data: ["read": .bool(true)],
                     updatedAt: 1_764_583_200_000),
            CloudRow(table: .categories, categoryKey: "manga:reading", data: ["name": .string("Reading")],
                     updatedAt: 1_764_583_200_000, deleted: true),
        ]
        #expect(try await signedIn(server).push(rows) == 3)
        let request = try #require(server.requests.first)
        #expect(request.url?.path == "/rest/v1/rpc/sync_push")
        let changes = try #require(body(request)?["p_changes"])
        let library = try #require(changes["library"]?.array?.first)
        #expect(library["item_key"] == .string("manga:7:/m"))
        #expect(library["kind"] == .string("manga"))
        #expect(library["updated_at"] == .string("2025-12-01T10:00:00.123Z"))
        #expect(library["deleted"] == .bool(false))
        #expect(changes["progress"]?.array?.first?["unit_key"] == .string("ch:/m/1"))
        #expect(changes["categories"]?.array?.first?["deleted"] == .bool(true))
        #expect(changes["categories"]?.array?.first?["category_key"] == .string("manga:reading"))
    }

    @Test func pullParsesPostgresTimes() async throws {
        let server = StubServer()
        server.handle { _ in
            StubServer.json("""
            {"library":[{"item_key":"media:1:/a","kind":"anime","data":{"title":"A"},
              "updated_at":"2026-12-01T10:00:00.12+00:00","deleted":false,"rev":5}],
             "progress":[],"categories":[],"cursor":5,"more":false,"server_time":"2026-12-02T08:00:00.123456+00:00"}
            """)
        }
        let page = try await signedIn(server).pull(cursor: 0, limit: 1000)
        #expect(page.cursor == 5)
        #expect(!page.more)
        #expect(page.rows.first?.updatedAt == CloudTime.parse("2026-12-01T10:00:00.120Z"))
        #expect(page.serverTime == CloudTime.parse("2026-12-02T08:00:00.123Z"))
        let request = try #require(server.requests.first)
        #expect(body(request)?["p_cursor"] == .number(0))
        #expect(body(request)?["p_limit"] == .number(1000))
    }

    @Test func betaRefusalsStatusAndInvites() async throws {
        let server = StubServer()
        server.handle { request in
            switch request.url?.path {
            case "/rest/v1/rpc/sync_pull": StubServer.json("""
                {"code":"PT403","message":"beta_waitlist: this account is on the Yorin beta waitlist",
                 "details":"beta_waitlist","hint":"redeem_invite"}
                """, status: 403)
            case "/rest/v1/rpc/friend_list": StubServer.json("""
                {"code":"PT403","message":"beta_blocked: this account can't use Yorin sync","details":"beta_blocked"}
                """, status: 403)
            case "/rest/v1/rpc/sync_push": StubServer.json("""
                {"code":"PT413","message":"quota_exceeded: this account has reached the sync limit of 100000 chapters \
                and episodes","details":"quota_exceeded"}
                """, status: 413)
            case "/rest/v1/rpc/beta_status": StubServer.json("\"waitlist\"")
            case "/rest/v1/rpc/redeem_invite":
                body(request)?["p_code"] == .string("ABCD2345")
                    ? StubServer.json("\"approved\"") : StubServer.json("\"used_up\"")
            default: StubServer.json("{\"message\":\"permission denied\"}", status: 403)
            }
        }
        let api = signedIn(server)
        await #expect(throws: AccountError.waitlist) { _ = try await api.pull(cursor: 0, limit: 1000) }
        await #expect(throws: AccountError.betaBlocked) { _ = try await api.friendList() }
        await #expect(throws: AccountError.http(status: 403, message: "permission denied")) {
            try await api.acceptFriend("u2")
        }
        await #expect(throws: AccountError.http(
            status: 413,
            message: "This account has reached the sync limit of 100000 chapters and episodes"
        )) { _ = try await api.push([]) }
        #expect(try await api.betaStatus() == .waitlist)
        #expect(try await api.redeemInvite(code: " abcd-2345 ") == .approved)
        #expect(try await api.redeemInvite(code: "ZZZZ2222") == .usedUp)
        #expect(try await api.redeemInvite(code: "ab") == .invalid)
        #expect(AccountError.waitlist.betaStatus == .waitlist)
    }

    @Test func friendsAndRecommendations() async throws {
        let server = StubServer()
        server.handle { request in
            switch request.url?.path {
            case "/rest/v1/rpc/request_friend": StubServer.json("\"accepted\"")
            case "/rest/v1/rpc/friend_list": StubServer.json("""
                [{"user_id":"u2","display_name":"Ana","avatar_url":null,"status":"pending","incoming":true,
                  "created_at":"2026-12-01T10:00:00+00:00"}]
                """)
            case "/rest/v1/recommendations" where request.httpMethod == "GET": StubServer.json("""
                [{"id":"r1","sender":"u2","recipient":"me","kind":"anime","note":"watch it","seen":false,
                  "item":{"title":"Frieren","item_key":"media:5:/frieren","source_id":"5","url":"/frieren",
                          "external_ids":{"anilist":"154587"}},"created_at":"2026-12-01T10:00:00+00:00"}]
                """)
            default: StubServer.json("", status: 204)
            }
        }
        let api = signedIn(server)
        #expect(try await api.requestFriend(code: "abcd-2345") == .accepted)
        #expect(body(server.requests[0])?["p_code"] == .string("ABCD2345"))
        let friends = try await api.friendList()
        #expect(friends.first?.incoming == true)
        #expect(friends.first?.isFriend == false)
        try await api.removeFriend("u2")
        #expect(query(server.requests[2], "or")
            == "(and(requester.eq.me,addressee.eq.u2),and(requester.eq.u2,addressee.eq.me))")
        let inbox = try await api.inbox()
        #expect(query(server.requests[3], "recipient") == "eq.me")
        #expect(inbox.first?.item.externalIDs["anilist"] == "154587")
        #expect(inbox.first?.item.sourceID == 5)
        try await api.markSeen("r1")
        #expect(server.requests[4].httpMethod == "PATCH")
        #expect(body(server.requests[4])?["seen"] == .bool(true))
        try await api.recommend(
            to: "u2",
            kind: "manga",
            item: SharedTitle(title: "M", itemKey: "manga:7:/m", sourceID: 7, url: "/m"),
            note: "read this"
        )
        let sent = try #require(body(server.requests[5]))
        #expect(sent["recipient"] == .string("u2"))
        #expect(sent["item"]?["source_id"] == .string("7"))
        #expect(sent["item"]?["item_key"] == .string("manga:7:/m"))
    }

    @Test func deleteAccountConfirmsAndForgetsTheSession() async throws {
        let server = StubServer()
        server.handle { _ in StubServer.json("{\"ok\":true}") }
        let api = signedIn(server)
        try await api.deleteAccount()
        #expect(body(server.requests[0])?["confirm"] == .string("DELETE"))
        #expect(server.requests[0].url?.path == "/functions/v1/delete-account")
        #expect(await api.session == nil)
    }

    @Test func touchAndExport() async throws {
        let server = StubServer()
        server.handle { request in
            request.url?.path == "/functions/v1/export-account" ? StubServer.json("{\"profile\":{}}")
                : StubServer.json("", status: 204)
        }
        let api = signedIn(server)
        try await api.touchDevice(id: "dev-1", appVersion: "0.22.5")
        #expect(server.requests[0].url?.path == "/rest/v1/rpc/touch_device")
        #expect(body(server.requests[0])?["p_id"] == .string("dev-1"))
        #expect(body(server.requests[0])?["p_app_version"] == .string("0.22.5"))
        let export = try await api.exportAccount()
        #expect(String(decoding: export, as: UTF8.self) == "{\"profile\":{}}")
        #expect(server.requests[1].httpMethod == "GET")
        #expect(server.requests[1].value(forHTTPHeaderField: "Authorization") == "Bearer t")
    }

    @Test func deviceRegistrationUpserts() async throws {
        let server = StubServer()
        server.handle { _ in StubServer.json("", status: 201) }
        try await signedIn(server).registerDevice(id: "dev-1", name: "iPhone", platform: .ios, appVersion: "0.22.5")
        let request = try #require(server.requests.first)
        #expect(request.value(forHTTPHeaderField: "Prefer")?.contains("resolution=merge-duplicates") == true)
        #expect(body(request)?["platform"] == .string("ios"))
        #expect(body(request)?["last_seen"]?.string != nil)
    }
}
