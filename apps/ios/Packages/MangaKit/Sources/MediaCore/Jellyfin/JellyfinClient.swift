import Foundation

public enum JellyfinError: Error, Sendable, Hashable, CustomStringConvertible {
    /// 401/403: wrong username or password, or the token was revoked.
    case unauthorized
    case http(status: Int)
    /// The address answered, but not as a Jellyfin or Emby server.
    case notAServer
    case invalidAddress

    public var description: String {
        switch self {
        case .unauthorized: "Wrong username or password, or you were signed out on the server"
        case .http(404): "The server doesn't have this"
        case let .http(status): "The server answered HTTP \(status)"
        case .notAServer: "No Jellyfin or Emby server at this address"
        case .invalidAddress: "That doesn't look like a server address"
        }
    }
}

extension JellyfinError: LocalizedError {
    public var errorDescription: String? {
        description
    }
}

/// A client for one server account over `MediaHTTP`. `token` and `userID` are empty before sign-in. The token only
/// travels in a request header, and the description never prints it.
public struct JellyfinClient: Sendable, CustomStringConvertible {
    private let http: any MediaHTTP
    public let base: String
    public let kind: JellyfinServerKind
    public let info: JellyfinClientInfo
    private let token: String?
    public let userID: String

    public init(
        http: any MediaHTTP,
        base: String,
        kind: JellyfinServerKind,
        info: JellyfinClientInfo,
        token: String? = nil,
        userID: String = ""
    ) {
        self.http = http
        self.base = base
        self.kind = kind
        self.info = info
        self.token = token
        self.userID = userID
    }

    public var description: String {
        "JellyfinClient(\(base), \(kind.rawValue), user \(userID))"
    }

    /// The client for a signed-in account.
    public func signedIn(token: String, userID: String) -> JellyfinClient {
        JellyfinClient(http: http, base: base, kind: kind, info: info, token: token, userID: userID)
    }

    /// The auth headers, for requests and for the player.
    public var headers: [String: String] {
        info.headers(kind: kind, token: token)
    }

    private func call(_ method: MediaHTTPMethod, _ path: String, body: [String: Any]? = nil) async throws -> Data {
        var headers = headers
        headers["Accept"] = "application/json"
        var data: Data?
        if let body {
            headers["Content-Type"] = "application/json"
            data = try JSONSerialization.data(withJSONObject: body)
        }
        let response = try await http.send(method, base + path, headers: headers, body: data)
        switch response.status {
        case 200 ..< 300: return response.body
        case 401, 403: throw JellyfinError.unauthorized
        default: throw JellyfinError.http(status: response.status)
        }
    }

    private func get(_ path: String) async throws -> Any {
        let data = try await call(.get, path)
        guard let json = JellyfinJSON.parse(data) else { throw JellyfinError.notAServer }
        return json
    }

    /// `GET /System/Info/Public`: is it a server, which kind, its name and id.
    public func systemInfo() async throws -> JellyfinServerInfo {
        let json: Any
        do {
            json = try await get(JellyfinPaths.systemInfo)
        } catch JellyfinError.http(404) {
            throw JellyfinError.notAServer
        }
        guard let object = json as? [String: Any], let info = JellyfinServerInfo(json: object) else {
            throw JellyfinError.notAServer
        }
        return info
    }

    /// Signs in with a username and password (used once, never stored).
    public func authenticate(username: String, password: String) async throws -> JellyfinAuthResult {
        let data = try await call(.post, JellyfinPaths.authenticate, body: ["Username": username, "Pw": password])
        guard let json = JellyfinJSON.parse(data) as? [String: Any],
              let result = JellyfinMapping.authResult(json) else {
            throw JellyfinError.notAServer
        }
        return result
    }

    /// Ends this device's session on the server (best effort).
    public func logout() async {
        _ = try? await call(.post, JellyfinPaths.logout)
    }

    public func libraries() async throws -> [JellyfinLibrary] {
        try await JellyfinMapping.libraries(get(JellyfinPaths.views(user: userID)))
    }

    /// A page of a library (`start` = how many were loaded) and the library's total count.
    public func library(_ parent: String, start: Int) async throws -> (cards: [JellyfinCard], total: Int) {
        let json = try await get(JellyfinPaths.library(user: userID, parent: parent, start: start))
        let total = JellyfinJSON.int(json as? [String: Any], "TotalRecordCount").map(Int.init) ?? 0
        return (JellyfinMapping.cards(base: base, json), total)
    }

    /// A page of a library with only these item types (Library's server chip), and how many it has.
    public func library(_ parent: String, types: [String], start: Int) async throws
        -> (cards: [JellyfinCard], total: Int) {
        let json = try await get(JellyfinPaths.items(user: userID, parent: parent, types: types, start: start))
        let total = JellyfinJSON.int(json as? [String: Any], "TotalRecordCount").map(Int.init) ?? 0
        return (JellyfinMapping.cards(base: base, json), total)
    }

    /// Movie and show counts (`/Items/Counts`, one cheap call), or nil when the answer has neither.
    public func counts() async throws -> JellyfinCounts? {
        try await JellyfinCounts(json: get(JellyfinPaths.counts(user: userID)))
    }

    public func latest(_ parent: String) async throws -> [JellyfinCard] {
        try await JellyfinMapping.cards(base: base, get(JellyfinPaths.latest(user: userID, parent: parent)))
    }

    public func resume() async throws -> [JellyfinCard] {
        try await JellyfinMapping.cards(base: base, get(JellyfinPaths.resume(user: userID)))
    }

    public func nextUp() async throws -> [JellyfinCard] {
        try await JellyfinMapping.cards(base: base, get(JellyfinPaths.nextUp(user: userID)))
    }

    public func search(_ query: String) async throws -> [JellyfinCard] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return try await JellyfinMapping.cards(base: base, get(JellyfinPaths.search(user: userID, query: query)))
    }

    /// A title as the server describes it (details, movies' media sources and watch state).
    public func item(_ id: String) async throws -> [String: Any] {
        guard let json = try await get(JellyfinPaths.item(user: userID, id: id)) as? [String: Any] else {
            throw JellyfinError.notAServer
        }
        return json
    }

    public func episodes(series: String) async throws -> [JellyfinEpisode] {
        try await JellyfinMapping.episodes(base: base, get(JellyfinPaths.episodes(user: userID, series: series)))
    }

    public func playbackInfo(_ item: String) async throws -> JellyfinPlaybackInfo {
        let json = try await get(JellyfinPaths.playbackInfo(user: userID, id: item)) as? [String: Any] ?? [:]
        return JellyfinMapping.playbackInfo(base: base, itemID: item, json)
    }

    public func reportPlaying(_ report: JellyfinReport) async throws {
        _ = try await call(.post, JellyfinPaths.playing, body: report.playing)
    }

    public func reportProgress(_ report: JellyfinReport, paused: Bool) async throws {
        _ = try await call(.post, JellyfinPaths.progress, body: report.progress(paused: paused))
    }

    public func reportStopped(_ report: JellyfinReport) async throws {
        _ = try await call(.post, JellyfinPaths.stopped, body: report.stopped)
    }

    /// Marks an item watched (or not) on the server.
    public func setPlayed(_ item: String, played: Bool) async throws {
        _ = try await call(played ? .post : .delete, JellyfinPaths.played(user: userID, id: item))
    }
}
