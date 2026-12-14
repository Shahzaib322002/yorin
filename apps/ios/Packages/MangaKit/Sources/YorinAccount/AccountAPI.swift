import Foundation
import MangaData

/// The Yorin account backend over plain HTTP (GoTrue, PostgREST, edge functions), as
/// `contracts/fixtures/sync/README.md` describes it. Holds the session, refreshes it about a minute before it
/// expires (and once on a 401), and keeps it in a `TokenStore`.
public actor AccountAPI {
    public nonisolated let config: AccountConfig
    private let http: URLSession
    private let store: any TokenStore
    private let now: @Sendable () -> Date
    public private(set) var session: AccountSession?
    private var refreshing: Task<AccountSession, any Error>?
    /// Called when the session ends on its own (the refresh token was revoked), so the app can show it.
    private var onSignedOut: (@Sendable () -> Void)?

    public init(
        config: AccountConfig,
        http: URLSession = .shared,
        store: any TokenStore,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.config = config
        self.http = http
        self.store = store
        self.now = now
        session = store.load()
    }

    public func setSignedOutHandler(_ handler: (@Sendable () -> Void)?) {
        onSignedOut = handler
    }

    // MARK: Sign in

    /// The page to open in `ASWebAuthenticationSession`.
    public nonisolated func authorizeURL(provider: AccountProvider, pkce: PKCE) -> URL {
        var components = URLComponents(
            url: config.baseURL.appendingPathComponent("auth/v1/authorize"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "provider", value: provider.rawValue),
            URLQueryItem(name: "redirect_to", value: config.redirect.absoluteString),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "s256"),
        ]
        return components.url!
    }

    /// Finishes an OAuth sign-in from the `yorin://auth-callback?code=…` it returned to.
    @discardableResult
    public func completeSignIn(callback: URL, pkce: PKCE) async throws -> AccountSession {
        let components = URLComponents(url: callback, resolvingAgainstBaseURL: false)
        // GoTrue reports errors in the query, or in the fragment for implicit-style redirects.
        var items = components?.queryItems ?? []
        if let fragment = components?.fragment {
            items += URLComponents(string: "?" + fragment)?.queryItems ?? []
        }
        if let message = items.first(where: { $0.name == "error_description" || $0.name == "error" })?.value {
            throw AccountError.http(status: 400, message: message.replacingOccurrences(of: "+", with: " "))
        }
        guard let code = items.first(where: { $0.name == "code" })?.value else { throw AccountError.invalidResponse }
        let data = try await send(
            "auth/v1/token",
            method: "POST",
            query: [URLQueryItem(name: "grant_type", value: "pkce")],
            body: ["auth_code": .string(code), "code_verifier": .string(pkce.verifier)],
            authorized: false
        )
        return try adopt(data)
    }

    /// Finishes a QR sign-in: the `token_hash` the phone's approval produced becomes this device's own session.
    @discardableResult
    public func verifyMagicLink(tokenHash: String) async throws -> AccountSession {
        let data = try await send(
            "auth/v1/verify",
            method: "POST",
            body: ["type": .string("magiclink"), "token_hash": .string(tokenHash)],
            authorized: false
        )
        return try adopt(data)
    }

    /// Ends the session on the server (best effort) and forgets it here.
    public func signOut() async {
        if session != nil {
            _ = try? await send("auth/v1/logout", method: "POST", body: [:], authorized: true, retry: false)
        }
        clear()
    }

    /// Forgets the session without asking the server (after deleting the account).
    public func clear() {
        session = nil
        refreshing?.cancel()
        refreshing = nil
        store.save(nil)
    }

    private func adopt(_ data: Data) throws -> AccountSession {
        let session = try Self.session(from: data, now: now())
        self.session = session
        store.save(session)
        return session
    }

    static func session(from data: Data, now: Date) throws -> AccountSession {
        guard let json = try JSONDecoder().decode(CloudJSON.self, from: data).object,
              let access = json["access_token"]?.string,
              let refresh = json["refresh_token"]?.string,
              let user = json["user"]?.object,
              let userID = user["id"]?.string
        else { throw AccountError.invalidResponse }
        let expiresAt: Date = if let at = json["expires_at"]?.double {
            Date(timeIntervalSince1970: at)
        } else {
            now.addingTimeInterval(json["expires_in"]?.double ?? 3600)
        }
        let metadata = user["user_metadata"]?.object ?? [:]
        return AccountSession(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: expiresAt,
            userID: userID,
            email: user["email"]?.string,
            providerName: metadata["full_name"]?.string ?? metadata["name"]?.string ?? metadata["user_name"]?.string,
            providerAvatar: metadata["avatar_url"]?.string ?? metadata["picture"]?.string
        )
    }

    // MARK: Tokens

    /// A current access token, refreshed when it expires within a minute.
    public func accessToken() async throws -> String {
        guard let session else { throw AccountError.signedOut }
        if session.expiresAt.timeIntervalSince(now()) > 60 {
            return session.accessToken
        }
        return try await refresh().accessToken
    }

    /// Refreshes the session (one refresh at a time). A refused refresh token signs out.
    @discardableResult
    public func refresh() async throws -> AccountSession {
        if let refreshing {
            return try await refreshing.value
        }
        guard let current = session else { throw AccountError.signedOut }
        let task = Task { () throws -> AccountSession in
            let data = try await send(
                "auth/v1/token",
                method: "POST",
                query: [URLQueryItem(name: "grant_type", value: "refresh_token")],
                body: ["refresh_token": .string(current.refreshToken)],
                authorized: false
            )
            return try Self.session(from: data, now: now())
        }
        refreshing = task
        defer { refreshing = nil }
        do {
            var fresh = try await task.value
            // The refresh response's user may lack the provider's metadata; keep what sign-in saw.
            fresh.providerName = fresh.providerName ?? current.providerName
            fresh.providerAvatar = fresh.providerAvatar ?? current.providerAvatar
            session = fresh
            store.save(fresh)
            return fresh
        } catch let AccountError.http(status, _) where (400 ... 403).contains(status) {
            clear()
            onSignedOut?()
            throw AccountError.signedOut
        }
    }

    // MARK: Requests

    /// Sends a request with the project's key and, when `authorized`, the session's token; a 401 refreshes once and
    /// tries again. Returns the body of a 2xx answer.
    func send(
        _ path: String,
        method: String = "GET",
        query: [URLQueryItem] = [],
        body: [String: CloudJSON]? = nil,
        rawBody: CloudJSON? = nil,
        headers: [String: String] = [:],
        authorized: Bool,
        retry: Bool = true
    ) async throws -> Data {
        var components = URLComponents(
            url: config.baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        )!
        if !query.isEmpty {
            components.queryItems = query
        }
        guard let url = components.url else { throw AccountError.invalidResponse }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue(config.key, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if authorized {
            try await request.setValue("Bearer \(accessToken())", forHTTPHeaderField: "Authorization")
        }
        if let payload = rawBody ?? body.map(CloudJSON.object) {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            request.httpBody = try encoder.encode(payload)
        }
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let (data, response) = try await http.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw AccountError.invalidResponse }
        if status == 401, authorized, retry, session != nil {
            try await refresh()
            return try await send(
                path, method: method, query: query, body: body, rawBody: rawBody, headers: headers,
                authorized: authorized, retry: false
            )
        }
        guard (200 ..< 300).contains(status) else {
            if status == 403, let code = Self.betaCode(data) {
                throw code == "beta_blocked" ? AccountError.betaBlocked : AccountError.waitlist
            }
            throw AccountError.http(status: status, message: Self.message(data))
        }
        return data
    }

    static func message(_ data: Data) -> String {
        guard let json = try? JSONDecoder().decode(CloudJSON.self, from: data) else {
            return String(decoding: data.prefix(200), as: UTF8.self)
        }
        for key in ["msg", "message", "error_description", "error", "hint"] {
            if let text = json[key]?.string, !text.isEmpty {
                return human(text)
            }
        }
        return ""
    }

    /// `quota_exceeded: this account …` → `This account …`.
    static func human(_ text: String) -> String {
        guard let range = text.range(of: ": ") else { return text }
        let code = text[..<range.lowerBound]
        guard !code.isEmpty, code.allSatisfy({ $0 == "_" || ("a" ... "z").contains($0) }) else { return text }
        let rest = text[range.upperBound...]
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }

    /// `beta_waitlist` / `beta_blocked` from a PostgREST error (`details`, or the start of `message`).
    static func betaCode(_ data: Data) -> String? {
        guard let json = try? JSONDecoder().decode(CloudJSON.self, from: data) else { return nil }
        for key in ["details", "message"] {
            guard let text = json[key]?.string else { continue }
            if let code = ["beta_waitlist", "beta_blocked"].first(where: { text.hasPrefix($0) }) {
                return code
            }
        }
        return nil
    }

    func json(_ data: Data) throws -> CloudJSON {
        guard !data.isEmpty else { return .null }
        return try JSONDecoder().decode(CloudJSON.self, from: data)
    }

    func userID() throws -> String {
        guard let session else { throw AccountError.signedOut }
        return session.userID
    }

    // MARK: Profile, devices, account

    public func profile() async throws -> AccountProfile {
        let id = try userID()
        let data = try await send("rest/v1/profiles", query: [
            URLQueryItem(name: "user_id", value: "eq.\(id)"),
            URLQueryItem(name: "select", value: "display_name,avatar_url,friend_code,share_activity"),
        ], authorized: true)
        guard let row = try json(data).array?.first?.object else { throw AccountError.invalidResponse }
        return AccountProfile(json: row)
    }

    /// Changes the display name and/or the feed switch.
    public func updateProfile(displayName: String? = nil, shareActivity: Bool? = nil) async throws {
        let id = try userID()
        var body: [String: CloudJSON] = [:]
        if let displayName {
            body["display_name"] = .string(String(displayName.prefix(40)))
        }
        if let shareActivity {
            body["share_activity"] = .bool(shareActivity)
        }
        guard !body.isEmpty else { return }
        _ = try await send(
            "rest/v1/profiles",
            method: "PATCH",
            query: [URLQueryItem(name: "user_id", value: "eq.\(id)")],
            body: body,
            headers: ["Prefer": "return=minimal"],
            authorized: true
        )
    }

    /// Registers (or refreshes) this install in the device list.
    public func registerDevice(id: String, name: String, platform: AccountPlatform, appVersion: String) async throws {
        _ = try await send(
            "rest/v1/devices",
            method: "POST",
            body: [
                "id": .string(id),
                "name": .string(name),
                "platform": .string(platform.rawValue),
                "app_version": .string(appVersion),
                "last_seen": .string(CloudTime.format(now().millis)),
            ],
            headers: ["Prefer": "resolution=merge-duplicates,return=minimal"],
            authorized: true
        )
    }

    public func devices() async throws -> [AccountDevice] {
        let data = try await send("rest/v1/devices", query: [
            URLQueryItem(name: "select", value: "id,name,platform,app_version,last_seen"),
            URLQueryItem(name: "order", value: "last_seen.desc"),
        ], authorized: true)
        return try (json(data).array ?? []).compactMap { $0.object.flatMap(AccountDevice.init(json:)) }
    }

    public func removeDevice(id: String) async throws {
        _ = try await send(
            "rest/v1/devices",
            method: "DELETE",
            query: [URLQueryItem(name: "id", value: "eq.\(id)")],
            headers: ["Prefer": "return=minimal"],
            authorized: true
        )
    }

    /// Marks this install seen (after each successful sync).
    public func touchDevice(id: String, appVersion: String) async throws {
        _ = try await send(
            "rest/v1/rpc/touch_device",
            method: "POST",
            body: ["p_id": .string(id), "p_app_version": .string(appVersion)],
            authorized: true
        )
    }

    /// Everything the account holds, as the server's JSON export.
    public func exportAccount() async throws -> Data {
        try await send("functions/v1/export-account", authorized: true)
    }

    /// Deletes the account and everything in it on the server, then forgets the session.
    public func deleteAccount() async throws {
        _ = try await send(
            "functions/v1/delete-account",
            method: "POST",
            body: ["confirm": .string("DELETE")],
            authorized: true
        )
        clear()
    }

    // MARK: QR sign-in

    /// New device: asks for a code to show as a QR.
    public func startDeviceLogin(deviceName: String, platform: AccountPlatform) async throws -> DeviceLoginStart {
        let data = try await send(
            "functions/v1/device-login",
            method: "POST",
            body: [
                "action": .string("start"),
                "device_name": .string(deviceName),
                "platform": .string(platform.rawValue),
            ],
            authorized: false
        )
        let answer = try json(data)
        guard let code = answer["code"]?.string, let pair = answer["pair_code"]?.string else {
            throw AccountError.invalidResponse
        }
        let expires = answer["expires_at"]?.string.flatMap(CloudTime.parse).map(Date.init(millis:))
            ?? now().addingTimeInterval(300)
        return DeviceLoginStart(code: code, pairCode: pair, expiresAt: expires)
    }

    /// New device: whether the phone approved yet.
    public func pollDeviceLogin(code: String) async throws -> DeviceLoginPoll {
        let data = try await send(
            "functions/v1/device-login",
            method: "POST",
            body: ["action": .string("poll"), "code": .string(code)],
            authorized: false
        )
        let answer = try json(data)
        switch answer["status"]?.string {
        case "approved":
            guard let hash = answer["token_hash"]?.string else { throw AccountError.invalidResponse }
            return .approved(tokenHash: hash)
        case "expired": return .expired
        default: return .pending
        }
    }

    /// Phone: approves the code it scanned, with its own session (its tokens never leave it).
    public func approveDeviceLogin(code: String) async throws -> DeviceLoginApproval {
        do {
            let data = try await send(
                "functions/v1/device-login",
                method: "POST",
                body: ["action": .string("approve"), "code": .string(code)],
                authorized: true
            )
            let answer = try json(data)
            return DeviceLoginApproval(
                deviceName: answer["device_name"]?.string ?? "",
                platform: answer["platform"]?.string ?? "",
                pairCode: answer["pair_code"]?.string
            )
        } catch AccountError.http(status: 410, _) {
            throw AccountError.expired
        } catch AccountError.http(status: 409, _) {
            throw AccountError.used
        }
    }

    // MARK: Sync

    /// One page of `sync_pull` after `cursor`.
    public func pull(cursor: Int64, limit: Int) async throws -> CloudPullPage {
        let data = try await send(
            "rest/v1/rpc/sync_pull",
            method: "POST",
            body: ["p_cursor": .number(Double(cursor)), "p_limit": .number(Double(limit))],
            authorized: true
        )
        return try CloudPullPage(json: json(data))
    }

    /// `sync_push` of at most 2000 rows; returns how many rows changed on the server.
    @discardableResult
    public func push(_ rows: [CloudRow]) async throws -> Int {
        precondition(rows.count <= CloudSyncEngine.maxPushRows, "sync_push takes at most 2000 rows")
        var changes: [String: CloudJSON] = [:]
        for table in CloudTable.allCases {
            changes[table.rawValue] = .array(rows.filter { $0.table == table }.map { .object($0.json) })
        }
        let data = try await send(
            "rest/v1/rpc/sync_push",
            method: "POST",
            body: ["p_changes": .object(changes)],
            authorized: true
        )
        return try Int(json(data).double ?? 0)
    }

    /// `sync_push` of setup rows only (at most 2000). A server without setup sync ignores them, so the engine pushes
    /// only after a pull that carried `setup`.
    public func pushSetup(_ rows: [SetupRow]) async throws {
        precondition(rows.count <= CloudSyncEngine.maxPushRows, "sync_push takes at most 2000 rows")
        _ = try await send(
            "rest/v1/rpc/sync_push",
            method: "POST",
            body: ["p_changes": .object(["setup": .array(rows.map { .object($0.json) })])],
            authorized: true
        )
    }

    /// One page of `setup_pull` after `cursor`: only `setup` rows, paged like `sync_pull`.
    public func setupPull(cursor: Int64, limit: Int) async throws -> CloudPullPage {
        let data = try await send(
            "rest/v1/rpc/setup_pull",
            method: "POST",
            body: ["p_cursor": .number(Double(cursor)), "p_limit": .number(Double(limit))],
            authorized: true
        )
        return try CloudPullPage(json: json(data))
    }

    // MARK: Continue on

    /// Writes this device's now-playing row (`now_playing_set`); the server stamps `at`.
    public func nowPlayingSet(device: String, record: NowPlayingRecord) async throws {
        _ = try await send(
            "rest/v1/rpc/now_playing_set",
            method: "POST",
            body: ["p_device": .string(device), "p_data": record.dataJSON],
            authorized: true
        )
    }

    /// Deletes this device's now-playing row.
    public func nowPlayingClear(device: String) async throws {
        _ = try await send(
            "rest/v1/rpc/now_playing_clear",
            method: "POST",
            body: ["p_device": .string(device)],
            authorized: true
        )
    }

    /// Every device's row (own-only by RLS).
    public func nowPlaying() async throws -> [NowPlayingRow] {
        let data = try await send("rest/v1/now_playing", query: [
            URLQueryItem(name: "select", value: "device_id,data,at"),
        ], authorized: true)
        return try (json(data).array ?? []).compactMap { $0.object.flatMap(NowPlayingRow.init(rest:)) }
    }

    // MARK: Closed beta

    public func betaStatus() async throws -> BetaStatus {
        let data = try await send("rest/v1/rpc/beta_status", method: "POST", body: [:], authorized: true)
        return try json(data).string.flatMap(BetaStatus.init(rawValue:)) ?? .waitlist
    }

    /// Codes are matched without case, spaces or dashes.
    public func redeemInvite(code: String) async throws -> InviteResult {
        let cleaned = code.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        guard cleaned.count >= 6 else { return .invalid }
        let data = try await send(
            "rest/v1/rpc/redeem_invite",
            method: "POST",
            body: ["p_code": .string(cleaned)],
            authorized: true
        )
        return try json(data).string.flatMap(InviteResult.init(rawValue:)) ?? .invalid
    }

    // MARK: Friends

    public func requestFriend(code: String) async throws -> FriendRequestResult {
        let cleaned = code.uppercased().filter { $0.isLetter || $0.isNumber }
        let data = try await send(
            "rest/v1/rpc/request_friend",
            method: "POST",
            body: ["p_code": .string(cleaned)],
            authorized: true
        )
        guard let result = try json(data).string.flatMap(FriendRequestResult.init(rawValue:)) else {
            throw AccountError.invalidResponse
        }
        return result
    }

    public func friendList() async throws -> [AccountFriend] {
        let data = try await send("rest/v1/rpc/friend_list", method: "POST", body: [:], authorized: true)
        return try (json(data).array ?? []).compactMap { $0.object.flatMap(AccountFriend.init(json:)) }
    }

    public func acceptFriend(_ userID: String) async throws {
        _ = try await send(
            "rest/v1/rpc/accept_friend",
            method: "POST",
            body: ["p_user": .string(userID)],
            authorized: true
        )
    }

    /// Removes a friend, declines their request or withdraws mine.
    public func removeFriend(_ other: String) async throws {
        let me = try userID()
        _ = try await send(
            "rest/v1/friendships",
            method: "DELETE",
            query: [URLQueryItem(
                name: "or",
                value: "(and(requester.eq.\(me),addressee.eq.\(other)),and(requester.eq.\(other),addressee.eq.\(me)))"
            )],
            headers: ["Prefer": "return=minimal"],
            authorized: true
        )
    }

    public func recommend(to recipient: String, kind: String, item: SharedTitle, note: String) async throws {
        _ = try await send(
            "rest/v1/recommendations",
            method: "POST",
            body: [
                "recipient": .string(recipient),
                "kind": .string(kind),
                "item": item.json,
                "note": .string(String(note.prefix(280))),
            ],
            headers: ["Prefer": "return=minimal"],
            authorized: true
        )
    }

    /// Recommendations sent to me, newest first.
    public func inbox() async throws -> [AccountRecommendation] {
        let me = try userID()
        let data = try await send("rest/v1/recommendations", query: [
            URLQueryItem(name: "recipient", value: "eq.\(me)"),
            URLQueryItem(name: "order", value: "created_at.desc"),
            URLQueryItem(name: "limit", value: "50"),
        ], authorized: true)
        return try (json(data).array ?? []).compactMap { $0.object.flatMap(AccountRecommendation.init(json:)) }
    }

    public func markSeen(_ id: String) async throws {
        _ = try await send(
            "rest/v1/recommendations",
            method: "PATCH",
            query: [URLQueryItem(name: "id", value: "eq.\(id)")],
            body: ["seen": .bool(true)],
            headers: ["Prefer": "return=minimal"],
            authorized: true
        )
    }

    /// My events and friends' who share, newest first.
    public func feed() async throws -> [AccountActivity] {
        let data = try await send("rest/v1/activity", query: [
            URLQueryItem(name: "order", value: "created_at.desc"),
            URLQueryItem(name: "limit", value: "50"),
        ], authorized: true)
        return try (json(data).array ?? []).compactMap { $0.object.flatMap(AccountActivity.init(json:)) }
    }

    /// Posts to the feed; the server refuses unless `share_activity` is on.
    public func postActivity(kind: String, item: SharedTitle) async throws {
        _ = try await send(
            "rest/v1/activity",
            method: "POST",
            body: ["kind": .string(kind), "item": item.json],
            headers: ["Prefer": "return=minimal"],
            authorized: true
        )
    }
}

extension AccountAPI: CloudSyncRemote {}
