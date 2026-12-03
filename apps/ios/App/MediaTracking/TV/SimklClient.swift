import Foundation
import MangaData
import Observation

/// Simkl for Movies & TV: OAuth 2.0 device login, history, lists, ratings and scrobbles. Items are matched by IMDb /
/// TMDB / TVDB ids, which Simkl resolves itself. The token is in the Keychain; what was last synced per item is in
/// the preferences.
@MainActor
@Observable
final class SimklClient {
    enum Keys {
        static let token = "tracker.simkl.token"
        static let username = "simkl_user_name"
        static let lastActivity = "simkl_last_activity"
        static let synced = "simkl_synced"
    }

    /// What was last sent or pulled for one item, so a change only sends what differs.
    struct Synced: Codable, Equatable {
        var progress: Int
        var list: String?
        var rating: Int?
    }

    private(set) var token: String?
    private(set) var username: String?

    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored var transport: TVTransport
    @ObservationIgnored var now: () -> Millis = { .now }
    @ObservationIgnored var onExpired: @MainActor () -> Void = {}
    @ObservationIgnored var storesTokens = true

    init(defaults: UserDefaults, transport: @escaping TVTransport = TVHTTP.live, loadKeychain: Bool = true) {
        self.defaults = defaults
        self.transport = transport
        storesTokens = loadKeychain
        if loadKeychain {
            token = Keychain.get(Keys.token)
        }
        username = defaults.string(forKey: Keys.username)
    }

    var isLoggedIn: Bool {
        token != nil
    }

    func setToken(_ token: String?) {
        self.token = token
        if storesTokens {
            Keychain.set(token, for: Keys.token)
        }
    }

    // MARK: Login

    func requestDeviceCode() async throws -> SimklDeviceCode {
        let (data, _) = try await rawCall(SimklRequests.deviceCode())
        return try SimklRequests.parseDeviceCode(data)
    }

    /// One poll; a token is stored with the user name. Tokens from the old PIN login stay valid.
    func pollDeviceCode(_ deviceCode: String) async throws -> SimklRequests.PollResult {
        let (data, status) = try await rawCall(SimklRequests.pollToken(deviceCode))
        let result = try SimklRequests.parsePoll(data, status: status)
        if case let .token(token) = result {
            setToken(token)
            if let data = try? await call(SimklRequests.settings()), let name = SimklRequests.parseUsername(data) {
                username = name
                defaults.set(name, forKey: Keys.username)
            }
        }
        return result
    }

    func logOut() {
        setToken(nil)
        username = nil
        for key in [Keys.username, Keys.lastActivity, Keys.synced] {
            defaults.removeObject(forKey: key)
        }
    }

    // MARK: Calls

    func rawCall(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await transport(SimklRequests.authorized(request, token: token))
        if response.statusCode == 401, token != nil, !(request.url?.path().hasPrefix("/oauth") ?? false) {
            setToken(nil)
            onExpired()
            throw TrackerError.loginExpired(.simkl)
        }
        if response.statusCode == 429 {
            throw TrackerError.rateLimited(.simkl, retryAfter: TrackerHTTP.retryAfter(response))
        }
        return (data.isEmpty ? Data("{}".utf8) : data, response.statusCode)
    }

    @discardableResult
    func call(_ request: URLRequest) async throws -> Data {
        let (data, status) = try await rawCall(request)
        if status == 401 {
            throw TrackerError.notLoggedIn
        }
        guard (200 ..< 300).contains(status) else { throw TrackerError.api("Simkl returned HTTP \(status).") }
        return data
    }

    private func requireLogin() throws {
        guard isLoggedIn else { throw TrackerError.notLoggedIn }
    }

    // MARK: Search and lookup

    func search(_ query: String) async throws -> [TrackerMedia] {
        var results: [TrackerMedia] = []
        for kind in [MediaKind.tv, .movie] {
            if let data = try? await call(SimklRequests.search(kind, query: query)) {
                results += SimklRequests.parseSearch(data, kind: kind)
            }
        }
        return results
    }

    /// The Simkl id for ids (`simkl`, else IMDb / TMDB / TVDB).
    func lookup(kind: MediaKind, ids: [String: String]) async throws -> TrackerMedia? {
        try requireLogin()
        if let id = ids["simkl"].flatMap { Int64($0) } {
            return media(id: id, kind: kind, total: kind == .movie ? 1 : 0)
        }
        let usable = ids.filter { ["imdb", "tmdb", "tvdb"].contains($0.key) && !$0.value.isEmpty }
        guard !usable.isEmpty else { return nil }
        let data = try await call(SimklRequests.watched(ids: usable, episodes: false))
        guard let found = SimklRequests.parseWatched(data, kind: kind) else { return nil }
        return media(id: found.simklID, kind: kind, total: kind == .movie ? 1 : 0)
    }

    private func media(id: Int64, kind: MediaKind, total: Int) -> TrackerMedia {
        TrackerMedia(
            tracker: .simkl, id: id, title: "", cover: nil, format: kind == .movie ? "Movie" : "TV", status: nil,
            chapters: total > 0 ? total : nil, summary: nil, url: SimklRequests.webURL(kind: kind, simklID: id)
        )
    }

    // MARK: Entries

    func entry(simklID: Int64, kind: MediaKind) async throws -> RemoteAnimeEntry? {
        try requireLogin()
        guard let watched = try await remote(simklID, kind: kind),
              let entry = SimklRequests.entry(watched, kind: kind, title: "") else { return nil }
        let previous = synced(simklID)
        setSynced(simklID, Synced(progress: entry.progress, list: watched.list, rating: previous?.rating))
        return entry
    }

    func save(_ track: MediaTrackRecord) async throws -> Millis {
        try requireLogin()
        let kind = SimklRequests.kind(ofURL: track.remoteURL)
        let id = track.remoteID
        let status = track.animeStatus
        let list = SimklRequests.listName(status, kind: kind)
        let previous = synced(id)
        let target = track.progress
        let serverList: String? = if kind == .movie {
            try await syncMovie(id: id, watched: target >= 1, previous: previous)
        } else {
            try await syncShow(track, kind: kind, previous: status == .rewatching ? nil : previous?.progress)
        }
        if serverList != list {
            try await call(SimklRequests.addToList(kind, simklID: id, to: list))
        }
        let rating = TVTracking.personalScore(track.score)
        if rating != previous?.rating {
            if let rating {
                try await call(SimklRequests.rate(kind, simklID: id, rating: rating))
            } else if previous?.rating != nil {
                try await call(SimklRequests.removeRating(kind, simklID: id))
            }
        }
        setSynced(id, Synced(progress: target, list: list, rating: rating))
        return now()
    }

    /// A movie's watch; returns the list Simkl now has it in.
    private func syncMovie(id: Int64, watched: Bool, previous: Synced?) async throws -> String? {
        if watched, previous?.progress != 1 {
            try await call(SimklRequests.addHistory(.movie, simklID: id, codes: [], status: nil, watchedAt: now()))
            return "completed"
        }
        if !watched, previous?.progress == 1 {
            // A movie's history is the item itself: removing it takes it off the list too.
            try await call(SimklRequests.removeHistory(.movie, simklID: id, codes: []))
            return nil
        }
        return previous?.list
    }

    /// A show's history diff; returns the list Simkl now has it in.
    private func syncShow(_ track: MediaTrackRecord, kind: MediaKind, previous: Int?) async throws -> String? {
        let id = track.remoteID
        let target = track.progress
        guard let remote = try await remote(id, kind: kind) else {
            throw TrackerError.api("Simkl doesn't know this title any more.")
        }
        var serverList = remote.list
        let diff = TVTrackRules.historyDiff(
            aired: remote.aired, watched: remote.watched, previous: previous, target: target
        )
        if !diff.add.isEmpty {
            try await call(SimklRequests.addHistory(kind, simklID: id, codes: diff.add, status: nil, watchedAt: now()))
            let finished = track.totalEpisodes > 0 && target >= track.totalEpisodes
            serverList = finished ? "completed" : "watching"
        }
        if !diff.remove.isEmpty {
            try await call(SimklRequests.removeHistory(kind, simklID: id, codes: diff.remove))
        }
        return serverList
    }

    func remove(_ track: MediaTrackRecord) async throws {
        try await call(SimklRequests.removeAll(SimklRequests.kind(ofURL: track.remoteURL), simklID: track.remoteID))
    }

    /// Best effort: 400 is Simkl's 20-second scrobble lock, 409 a duplicate.
    func scrobble(_ track: MediaTrackRecord, action: ScrobbleAction, code: Int, progress: Double) async throws {
        let kind = SimklRequests.kind(ofURL: track.remoteURL)
        let (_, status) = try await rawCall(SimklRequests.scrobble(
            action, kind: kind, simklID: track.remoteID, code: code, progress: progress
        ))
        guard (200 ..< 300).contains(status) || status == 400 || status == 409 else {
            throw TrackerError.api("Simkl returned HTTP \(status).")
        }
    }

    /// Simkl keeps one watch per movie: a rewatch moves the watch date.
    func addPlay(_ track: MediaTrackRecord) async throws {
        try await call(SimklRequests.addHistory(
            .movie,
            simklID: track.remoteID,
            codes: [],
            status: nil,
            watchedAt: now()
        ))
    }

    /// `/sync/activities`: false when nothing changed since the last pull.
    func hasRemoteChanges() async -> Bool {
        guard let data = try? await call(SimklRequests.activities()),
              let latest = SimklRequests.parseActivity(data) else { return true }
        if latest == defaults.string(forKey: Keys.lastActivity) {
            return false
        }
        defaults.set(latest, forKey: Keys.lastActivity)
        return true
    }

    /// Watching and Plan to watch, for "Track your library".
    func importList() async throws -> [SimklRequests.ListItem] {
        try requireLogin()
        var items: [SimklRequests.ListItem] = []
        for (kind, status) in [(MediaKind.tv, "watching"), (.tv, "plantowatch"), (.movie, "plantowatch")] {
            items += try await SimklRequests.parseAllItems(
                call(SimklRequests.allItems(kind, status: status)),
                kind: kind
            )
        }
        return items
    }

    private func remote(_ id: Int64, kind: MediaKind) async throws -> SimklWatched? {
        let data = try await call(SimklRequests.watched(ids: ["simkl": String(id)], episodes: kind != .movie))
        return SimklRequests.parseWatched(data, kind: kind)
    }

    func synced(_ id: Int64) -> Synced? {
        let all = defaults.data(forKey: Keys.synced)
            .flatMap { try? JSONDecoder().decode([String: Synced].self, from: $0) } ?? [:]
        return all[String(id)]
    }

    private func setSynced(_ id: Int64, _ value: Synced) {
        var all = defaults.data(forKey: Keys.synced)
            .flatMap { try? JSONDecoder().decode([String: Synced].self, from: $0) } ?? [:]
        all[String(id)] = value
        defaults.set(try? JSONEncoder().encode(all), forKey: Keys.synced)
    }
}
