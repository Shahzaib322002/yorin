import Foundation
import MangaData
import MediaCore
import Observation
import os

/// A server account as stored in `UserDefaults` (no secrets: the token lives in the Keychain).
struct JellyfinServerRecord: Codable, Hashable, Identifiable, Sendable {
    var sourceID: Int64
    var kind: JellyfinServerKind
    var serverID: String
    var name: String
    var url: String
    var userID: String
    var userName: String
    var addedAt: Int64

    var id: Int64 {
        sourceID
    }

    var host: String {
        URL(string: url)?.host ?? url
    }

    /// "Jellyfin · host · user".
    var subtitle: String {
        [kind.name, host, userName].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Personal media servers (`docs/MEDIA_SERVERS.md`): the server list, sign-in and sign-out, and a client per server.
/// Each signed-in account is one synthetic media source (`JellyfinServer.sourceID`); its titles open the normal show
/// page and play in the normal player.
@MainActor
@Observable
final class JellyfinHub {
    private enum Keys {
        static let servers = "media.servers"
        static let deviceID = "media.servers.deviceID"
    }

    private(set) var servers: [JellyfinServerRecord] = []

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let http: any MediaHTTP
    private static let logger = Logger(subsystem: "Tachiyomi", category: "jellyfin")

    /// The app's hub, for the player's progress reports and the show page's watched marks.
    weak static var current: JellyfinHub?

    init(defaults: UserDefaults = .standard, http: (any MediaHTTP)? = nil) {
        self.defaults = defaults
        self.http = http ?? URLSessionMediaHTTP(session: Self.session)
        defer { Self.current = self }
        if let data = defaults.data(forKey: Keys.servers),
           let list = try? JSONDecoder().decode([JellyfinServerRecord].self, from: data) {
            servers = list
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.httpCookieStorage = nil
        return URLSession(configuration: config)
    }()

    private static func tokenKey(_ sourceID: Int64) -> String {
        "jellyfin.token.\(sourceID)"
    }

    /// One random id per install (Jellyfin ties a token to it). Not a secret.
    private var deviceID: String {
        if let id = defaults.string(forKey: Keys.deviceID) {
            return id
        }
        let id = UUID().uuidString.lowercased()
        defaults.set(id, forKey: Keys.deviceID)
        return id
    }

    private var clientInfo: JellyfinClientInfo {
        JellyfinClientInfo(
            deviceID: deviceID,
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        )
    }

    private func save() {
        if let data = try? JSONEncoder().encode(servers) {
            defaults.set(data, forKey: Keys.servers)
        }
    }

    func server(_ sourceID: Int64) -> JellyfinServerRecord? {
        servers.first { $0.sourceID == sourceID }
    }

    func isServer(_ sourceID: Int64) -> Bool {
        server(sourceID) != nil
    }

    func isSignedIn(_ server: JellyfinServerRecord) -> Bool {
        Keychain.get(Self.tokenKey(server.sourceID)) != nil
    }

    /// The signed-in client for a server; throws when the token is gone (sign in again).
    func client(_ sourceID: Int64) throws -> JellyfinClient {
        guard let server = server(sourceID) else { throw JellyfinHubError.removed }
        guard let token = Keychain.get(Self.tokenKey(sourceID)) else { throw JellyfinHubError.signedOut(server.name) }
        return JellyfinClient(http: http, base: server.url, kind: server.kind, info: clientInfo)
            .signedIn(token: token, userID: server.userID)
    }

    /// Signs in (the password is used for this request only) and adds the server, or refreshes its token.
    @discardableResult
    func add(address: String, username: String, password: String) async throws -> JellyfinServerRecord {
        guard let base = JellyfinServer.normalizeURL(address) else { throw JellyfinError.invalidAddress }
        let info = clientInfo
        let server = try await JellyfinClient(http: http, base: base, kind: .jellyfin, info: info).systemInfo()
        let auth = try await JellyfinClient(http: http, base: base, kind: server.kind, info: info)
            .authenticate(username: username.trimmingCharacters(in: .whitespaces), password: password)
        let serverID = auth.serverID ?? server.id
        let sourceID = JellyfinServer.sourceID(serverID: serverID, userID: auth.userID)
        Keychain.set(auth.token, for: Self.tokenKey(sourceID))
        let record = JellyfinServerRecord(
            sourceID: sourceID,
            kind: server.kind,
            serverID: serverID,
            name: server.name,
            url: base,
            userID: auth.userID,
            userName: auth.userName,
            addedAt: Int64(Date().timeIntervalSince1970 * 1000)
        )
        if let index = servers.firstIndex(where: { $0.sourceID == sourceID }) {
            servers[index] = record
        } else {
            servers.append(record)
        }
        save()
        Self.logger.info("Added a \(server.kind.name, privacy: .public) server")
        return record
    }

    #if DEBUG
        /// `-uitest-servers`: a signed-in server as if added (the token is a placeholder the local mock accepts).
        func debugSeed(_ record: JellyfinServerRecord) {
            Keychain.set("debug-token", for: Self.tokenKey(record.sourceID))
            servers = [record]
            save()
        }
    #endif

    /// Signs out (best effort) and forgets the server. Titles in the library stay.
    func remove(_ server: JellyfinServerRecord) async {
        if let client = try? client(server.sourceID) {
            await client.logout()
        }
        Keychain.set(nil, for: Self.tokenKey(server.sourceID))
        servers.removeAll { $0.sourceID == server.sourceID }
        save()
    }

    // MARK: Playback

    /// Streams for one item (an episode or a movie): one per version, with the auth header. Remembers the play
    /// session so the reports can name it.
    nonisolated static func loader(client: JellyfinClient, reporter: JellyfinReporter?) -> MediaPlaybackBuilder
        .StreamLoader {
        { url, _ in
            let info = try await client.playbackInfo(url)
            await reporter?.remember(item: url, info: info)
            return info.streams.map { $0.mediaStream(headers: client.headers) }
        }
    }

    /// Watched marks set by hand go to the server too (best effort).
    func markPlayed(sourceID: Int64, itemIDs: [String], _ played: Bool) {
        guard let client = try? client(sourceID) else { return }
        Task.detached {
            for item in itemIDs {
                try? await client.setPlayed(item, played: played)
            }
        }
    }
}

enum JellyfinHubError: LocalizedError {
    case removed
    case signedOut(String)

    var errorDescription: String? {
        switch self {
        case .removed: "This server was removed. Add it again in Sources › Your servers & folders."
        case let .signedOut(name): "Sign in to \(name) again in Sources › Your servers & folders."
        }
    }
}

/// Reports one player session to the server: Playing on the first progress write, Progress on writes and pause,
/// Stopped when an episode is left or the player closes, PlayedItems when the watched line is crossed. Best effort:
/// failures are dropped. Incognito sessions never get a reporter.
actor JellyfinReporter {
    private let client: JellyfinClient
    /// Episode row id → item id.
    private let items: [Int64: String]
    private var sessions: [String: JellyfinPlaybackInfo] = [:]
    private var started: Set<String> = []
    private var lastPosition: [Int64: Int64] = [:]

    init(client: JellyfinClient, items: [Int64: String]) {
        self.client = client
        self.items = items
    }

    func remember(item: String, info: JellyfinPlaybackInfo) {
        sessions[item] = info
    }

    private func report(_ episodeID: Int64, positionMs: Int64) -> JellyfinReport? {
        guard let item = items[episodeID] else { return nil }
        let info = sessions[item]
        return JellyfinReport(
            itemID: item,
            mediaSourceID: info?.streams.first?.mediaSourceID ?? item,
            playSessionID: info?.playSessionID,
            positionMs: positionMs
        )
    }

    func progress(_ episodeID: Int64, positionMs: Int64, paused: Bool) async {
        guard let report = report(episodeID, positionMs: positionMs) else { return }
        lastPosition[episodeID] = positionMs
        if !started.contains(report.itemID) {
            started.insert(report.itemID)
            try? await client.reportPlaying(report)
        }
        try? await client.reportProgress(report, paused: paused)
    }

    /// `positionMs` nil: the last position reported.
    func stopped(_ episodeID: Int64, positionMs: Int64?) async {
        guard let report = report(episodeID, positionMs: positionMs ?? lastPosition[episodeID] ?? 0),
              started.contains(report.itemID)
        else { return }
        started.remove(report.itemID)
        try? await client.reportStopped(report)
    }

    func played(_ episodeID: Int64) async {
        guard let item = items[episodeID] else { return }
        try? await client.setPlayed(item, played: true)
    }
}
