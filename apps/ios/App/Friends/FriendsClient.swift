import Foundation

/// Everything the Arena needs from the backend. `FriendsClient` talks to Supabase;
/// tests and the DEBUG demo use fakes.
protocol FriendsService: Sendable {
    /// The signed-in player's ID, or nil before registering.
    func userID() async -> String?
    /// Anonymous sign-in: creates a new player and stores the session.
    func signUp() async throws -> String
    /// Forgets the session (the server keeps the old player's data).
    func signOut() async
    func profile(id: String) async throws -> FriendsProfile?
    func saveProfile(_ profile: FriendsProfile) async throws -> FriendsProfile
    /// Uploads a JPEG to the avatars bucket and returns its public URL.
    func uploadAvatar(jpeg: Data) async throws -> String
    /// The leagues the player is in: just the Arena since v2.
    func leagues() async throws -> [FriendsLeague]
    /// Everyone in a league and when they joined (their start at 0).
    func members(league: String) async throws -> [MemberRow]
    func challenges() async throws -> [Challenge]
    /// Removes the player's own membership (resetting the player).
    func leave(league: String) async throws
    func challengeBoard(id: Int) async throws -> [ChallengeScore]
    func uploadReads(_ rows: [ReadRow]) async throws
    func board(league: String, from: Date, to: Date) async throws -> [BoardEntry]
    func daily(league: String, from: Date, to: Date) async throws -> [DailyRow]
    func hours(league: String, from: Date, to: Date) async throws -> [HourRow]
    func feed(league: String, limit: Int) async throws -> [FeedRow]
}

/// Supabase over plain HTTPS, as `backend/README.md` describes. Requests carry the
/// publishable key; signed-in ones also the access token, which is refreshed shortly before it
/// expires and again whenever the server answers 401.
actor FriendsClient: FriendsService {
    private let config: FriendsConfig
    private let transport: any FriendsTransport
    private let storage: any FriendsSessionStorage
    private let now: @Sendable () -> Date
    private var session: FriendsSession?
    private var refreshing: Task<FriendsSession, any Error>?

    /// The project URL, for public storage URLs.
    nonisolated var baseURL: URL {
        config.baseURL
    }

    /// Refresh this long before the access token runs out.
    static let refreshMargin: TimeInterval = 60

    init(
        config: FriendsConfig,
        transport: any FriendsTransport = URLSessionFriendsTransport(),
        storage: any FriendsSessionStorage = KeychainSessionStorage(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.config = config
        self.transport = transport
        self.storage = storage
        self.now = now
        session = storage.load()
    }

    // MARK: Session

    func userID() -> String? {
        session?.userID
    }

    func signUp() async throws -> String {
        let request = makeRequest("/auth/v1/signup", method: "POST", body: Data("{}".utf8))
        let data = try await check(transport.send(request))
        let created = try parseSession(data)
        session = created
        storage.save(created)
        return created.userID
    }

    func signOut() {
        session = nil
        storage.clear()
    }

    /// The session, refreshed first if it is about to expire.
    func validSession() async throws -> FriendsSession {
        guard let session else { throw FriendsError.notRegistered }
        if session.expiresAt.timeIntervalSince(now()) > Self.refreshMargin {
            return session
        }
        return try await refresh()
    }

    /// Exchanges the refresh token for a new session. Concurrent callers share one request.
    func refresh() async throws -> FriendsSession {
        if let refreshing {
            return try await refreshing.value
        }
        guard let token = session?.refreshToken else { throw FriendsError.notRegistered }
        let task = Task { try await self.performRefresh(token) }
        refreshing = task
        defer { refreshing = nil }
        let renewed = try await task.value
        session = renewed
        storage.save(renewed)
        return renewed
    }

    private func performRefresh(_ token: String) async throws -> FriendsSession {
        let body = try JSONSerialization.data(withJSONObject: ["refresh_token": token])
        let request = makeRequest(
            "/auth/v1/token",
            query: [URLQueryItem(name: "grant_type", value: "refresh_token")],
            method: "POST",
            body: body
        )
        let (data, response) = try await transport.send(request)
        if response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403 {
            throw FriendsError.sessionExpired
        }
        return try parseSession(check((data, response)))
    }

    private func parseSession(_ data: Data) throws -> FriendsSession {
        guard let response = try? JSONDecoder().decode(AuthResponse.self, from: data) else {
            throw FriendsError.invalidResponse
        }
        return FriendsSession(
            accessToken: response.accessToken,
            refreshToken: response.refreshToken,
            expiresAt: now().addingTimeInterval(response.expiresIn ?? 3600),
            userID: response.user.id
        )
    }

    // MARK: Profile

    func profile(id: String) async throws -> FriendsProfile? {
        let data = try await authorized("/rest/v1/profiles", query: [
            URLQueryItem(name: "id", value: "eq.\(id)"),
            URLQueryItem(name: "select", value: "*"),
        ])
        return try decode([FriendsProfile].self, data).first
    }

    func saveProfile(_ profile: FriendsProfile) async throws -> FriendsProfile {
        let body: [String: Any] = [
            "id": profile.id,
            "display_name": profile.displayName,
            "avatar_url": profile.avatarURL ?? NSNull(),
            "app": profile.app,
            "title": profile.title ?? NSNull(),
            "updated_at": FriendsJSON.formatDate(now()),
        ]
        let data = try await authorized(
            "/rest/v1/profiles",
            method: "POST",
            body: JSONSerialization.data(withJSONObject: body),
            headers: ["Prefer": "resolution=merge-duplicates,return=representation"]
        )
        return try decode([FriendsProfile].self, data).first ?? profile
    }

    func uploadAvatar(jpeg: Data) async throws -> String {
        let id = try await validSession().userID
        let path = "avatars/\(id)/avatar-\(Int(now().timeIntervalSince1970)).jpg"
        _ = try await authorized(
            "/storage/v1/object/\(path)",
            method: "POST",
            body: jpeg,
            headers: ["Content-Type": "image/jpeg", "x-upsert": "true"]
        )
        return config.baseURL.absoluteString + "/storage/v1/object/public/\(path)"
    }

    // MARK: Leagues

    func leagues() async throws -> [FriendsLeague] {
        let data = try await authorized("/rest/v1/leagues", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "created_at.asc"),
        ])
        return try decode([FriendsLeague].self, data)
    }

    func members(league: String) async throws -> [MemberRow] {
        let data = try await authorized("/rest/v1/league_members", query: [
            URLQueryItem(name: "league_id", value: "eq.\(league)"),
            URLQueryItem(name: "select", value: "user_id,joined_at"),
        ])
        return try decode([MemberRow].self, data)
    }

    func leave(league: String) async throws {
        let user = try await validSession().userID
        _ = try await authorized("/rest/v1/league_members", query: [
            URLQueryItem(name: "league_id", value: "eq.\(league)"),
            URLQueryItem(name: "user_id", value: "eq.\(user)"),
        ], method: "DELETE")
    }

    func challenges() async throws -> [Challenge] {
        let data = try await authorized("/rest/v1/challenges", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "starts_at"),
        ])
        return try decode([Challenge].self, data)
    }

    func challengeBoard(id: Int) async throws -> [ChallengeScore] {
        try await decode([ChallengeScore].self, rpc("challenge_board", ["p_challenge": id]))
    }

    // MARK: Reads and boards

    func uploadReads(_ rows: [ReadRow]) async throws {
        guard !rows.isEmpty else { return }
        let user = try await validSession().userID
        let encoded = try FriendsJSON.encoder().encode(rows)
        // The rows plus the owner, so the upsert's conflict target is complete.
        guard var objects = try JSONSerialization.jsonObject(with: encoded) as? [[String: Any]] else {
            throw FriendsError.invalidResponse
        }
        for index in objects.indices {
            objects[index]["user_id"] = user
        }
        _ = try await authorized(
            "/rest/v1/reads",
            method: "POST",
            body: JSONSerialization.data(withJSONObject: objects),
            headers: ["Prefer": "resolution=merge-duplicates,return=minimal"]
        )
    }

    func board(league: String, from: Date, to: Date) async throws -> [BoardEntry] {
        try await decode([BoardEntry].self, rpc("league_board", rangeArguments(league, from, to)))
    }

    func daily(league: String, from: Date, to: Date) async throws -> [DailyRow] {
        try await decode([DailyRow].self, rpc("league_daily", rangeArguments(league, from, to)))
    }

    func hours(league: String, from: Date, to: Date) async throws -> [HourRow] {
        try await decode([HourRow].self, rpc("league_hours", rangeArguments(league, from, to)))
    }

    func feed(league: String, limit: Int) async throws -> [FeedRow] {
        try await decode([FeedRow].self, rpc("league_feed", ["p_league": league, "p_limit": limit]))
    }

    private func rangeArguments(_ league: String, _ from: Date, _ to: Date) -> [String: Any] {
        ["p_league": league, "p_from": FriendsJSON.formatDate(from), "p_to": FriendsJSON.formatDate(to)]
    }

    private func rpc(_ name: String, _ arguments: [String: Any]) async throws -> Data {
        try await authorized(
            "/rest/v1/rpc/\(name)",
            method: "POST",
            body: JSONSerialization.data(withJSONObject: arguments)
        )
    }

    // MARK: Requests

    /// Sends a signed-in request, refreshing the session and retrying once on 401.
    func authorized(
        _ path: String,
        query: [URLQueryItem] = [],
        method: String = "GET",
        body: Data? = nil,
        headers: [String: String] = [:],
        timeout: TimeInterval = 30
    ) async throws -> Data {
        var current = try await validSession()
        var request = makeRequest(path, query: query, method: method, body: body, headers: headers)
        request.timeoutInterval = timeout
        request.setValue("Bearer \(current.accessToken)", forHTTPHeaderField: "Authorization")
        var result = try await transport.send(request)
        if result.1.statusCode == 401 {
            current = try await refresh()
            request.setValue("Bearer \(current.accessToken)", forHTTPHeaderField: "Authorization")
            result = try await transport.send(request)
        }
        return try check(result)
    }

    private func makeRequest(
        _ path: String,
        query: [URLQueryItem] = [],
        method: String,
        body: Data? = nil,
        headers: [String: String] = [:]
    ) -> URLRequest {
        var components = URLComponents(url: config.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty {
            components?.queryItems = query
            // A literal "+" reads as a space in a query string (e.g. a "+00:00" offset).
            let encoded = Self.encodePlus(components?.percentEncodedQuery)
            components?.percentEncodedQuery = encoded
        }
        var request = URLRequest(url: components?.url ?? config.baseURL)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = 30
        request.setValue(config.key, forHTTPHeaderField: "apikey")
        if body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    /// `+` as `%2B`, so the server reads a plus and not a space.
    static func encodePlus(_ query: String?) -> String? {
        query?.replacingOccurrences(of: "+", with: "%2B")
    }

    private func check(_ result: (Data, HTTPURLResponse)) throws -> Data {
        let (data, response) = result
        guard (200 ..< 300).contains(response.statusCode) else {
            let status = response.statusCode
            let message = Self.message(in: data)
            let code = Self.errorCode(in: data)
            throw FriendsError.http(
                status: status,
                message: FriendsError.isLeaguePrivate(status: status, message: message, code: code)
                    ? FriendsError.leaguePrivate : message,
                code: code
            )
        }
        return data
    }

    /// The machine code of an error body: `error` (Edge Functions) or `details` (PostgREST hooks).
    static func errorCode(in data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let error = object["error"] as? String { return error }
        return (object["details"] as? String).flatMap { $0 == "league_private" ? $0 : nil }
    }

    /// The `message` (PostgREST) or `msg`/`error_description` (auth) of an error body.
    static func message(in data: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(String(data: data, encoding: .utf8)?.prefix(200) ?? "")
        }
        for key in ["message", "msg", "error_description", "error"] {
            if let text = object[key] as? String {
                return text
            }
        }
        return ""
    }

    func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do {
            return try FriendsJSON.decoder().decode(type, from: data)
        } catch {
            throw FriendsError.invalidResponse
        }
    }
}

/// What `/auth/v1/signup` and `/auth/v1/token` return.
private struct AuthResponse: Decodable {
    struct User: Decodable {
        let id: String
    }

    let accessToken: String
    let refreshToken: String
    let expiresIn: Double?
    let user: User

    enum CodingKeys: String, CodingKey {
        case user
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
    }
}
