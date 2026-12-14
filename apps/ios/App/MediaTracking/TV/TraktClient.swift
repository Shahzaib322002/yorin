import AuthenticationServices
import Foundation
import MangaData
import Observation
import SwiftUI

/// Sends a request and hands back the body and status, without judging the status. The live one is
/// `TrackerHTTP`; tests record requests and answer them.
typealias TVTransport = @MainActor (URLRequest) async throws -> (Data, HTTPURLResponse)

/// Trakt for Movies & TV: PKCE login, history sync, watchlist ↔ Plan to watch, ratings ↔ score, progress, scrobbles,
/// recommendations. Trakt has no list status, so it is derived from history (`TVTrackRules.traktStatus`). Tokens
/// are in the Keychain (never in backups); the sync bookkeeping is in the preferences.
@MainActor
@Observable
final class TraktClient {
    enum Keys {
        static let token = "tracker.trakt.oauth"
        static let username = "trakt_user_name"
        static let loginRedirect = "trakt_login_redirect"
        static let pending = "trakt_pkce_pending"
        static let lastActivity = "trakt_last_activity"
        static let synced = "trakt_synced_progress"
    }

    /// A login waiting for its code: the verifier, the state and the redirect it used.
    struct PendingLogin: Codable, Equatable {
        var verifier: String
        var state: String
        var redirect: String
    }

    static let refreshAhead: Millis = 24 * 3_600_000
    static let cacheTime: Millis = 2 * 60000
    static let endedCacheTime: Millis = 24 * 3_600_000
    static let scrobbleMemory: Millis = 30 * 60000
    static let writeSpacing: Millis = 1000

    private(set) var token: TraktToken?
    var username: String?

    @ObservationIgnored let defaults: UserDefaults

    /// The redirect the login used; Trakt wants the same one on refresh.
    var loginRedirect: String {
        defaults.string(forKey: Keys.loginRedirect) ?? TraktRequests.redirect
    }

    @ObservationIgnored var transport: TVTransport
    @ObservationIgnored var now: () -> Millis = { .now }
    /// The saved login was rejected: the owner logs out and asks to log in again.
    @ObservationIgnored var onExpired: @MainActor () -> Void = {}
    @ObservationIgnored var storesTokens = true
    @ObservationIgnored private var refreshTask: Task<TraktToken?, Never>?
    @ObservationIgnored private var lastWrite: Millis = 0
    @ObservationIgnored private var watchlists: [MediaKind: (ids: Set<Int64>, at: Millis)] = [:]
    @ObservationIgnored private var ratings: [MediaKind: (values: [Int64: Int], at: Millis)] = [:]
    @ObservationIgnored private var endedShows: [Int64: (ended: Bool, at: Millis)] = [:]
    /// `kind:id:code` → when a scrobble stop ≥ 80% added that play on Trakt's side.
    @ObservationIgnored private var scrobbled: [String: Millis] = [:]

    init(defaults: UserDefaults, transport: @escaping TVTransport = TVHTTP.live, loadKeychain: Bool = true) {
        self.defaults = defaults
        self.transport = transport
        storesTokens = loadKeychain
        if loadKeychain {
            token = Keychain.get(Keys.token).flatMap { try? JSONDecoder().decode(TraktToken.self, from: Data($0.utf8)) }
        }
        username = defaults.string(forKey: Keys.username)
    }

    var isLoggedIn: Bool {
        token != nil
    }

    func setToken(_ token: TraktToken?) {
        self.token = token
        guard storesTokens else { return }
        let json = token.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
        Keychain.set(json, for: Keys.token)
    }

    // MARK: Login

    /// Starts a PKCE login; the browser comes back to `tachiyomi://trakt-auth`, or shows a code to paste (`oob`).
    func startLogin(oob: Bool) -> URL {
        let verifier = TraktRequests.makeCodeVerifier()
        let state = UUID().uuidString
        let redirect = oob ? TraktRequests.redirectOOB : TraktRequests.redirect
        let pending = PendingLogin(verifier: verifier, state: state, redirect: redirect)
        defaults.set(try? JSONEncoder().encode(pending), forKey: Keys.pending)
        return TraktRequests.authorizeURL(
            challenge: TraktRequests.codeChallenge(verifier), state: state, redirect: redirect
        )
    }

    #if !os(tvOS)
        /// The browser-sheet login.
        func logIn(with session: WebAuthenticationSession) async throws {
            let url = startLogin(oob: false)
            let callback = try await session.authenticate(
                using: url,
                callbackURLScheme: TraktRequests.redirectScheme,
                preferredBrowserSession: .shared
            )
            guard let pending = pendingLogin, let code = TraktRequests.authCode(
                fromRedirect: callback,
                state: pending.state
            )
            else { throw TrackerError.api("Trakt didn't return a login code.") }
            try await finishLogin(code: code)
        }

    #endif

    var pendingLogin: PendingLogin? {
        defaults.data(forKey: Keys.pending).flatMap { try? JSONDecoder().decode(PendingLogin.self, from: $0) }
    }

    /// Exchanges the code (from the redirect, or pasted) for tokens.
    func finishLogin(code: String) async throws {
        guard let pending = pendingLogin else {
            throw TrackerError.api("Start the Trakt login again: no login is waiting for a code.")
        }
        let request = TraktRequests.authorized(
            TraktRequests.exchange(
                code: code.trimmingCharacters(in: .whitespacesAndNewlines),
                verifier: pending.verifier,
                redirect: pending.redirect
            ),
            accessToken: nil
        )
        let (data, response) = try await transport(request)
        guard (200 ..< 300).contains(response.statusCode) else {
            throw TrackerError.api("Trakt refused the login code (HTTP \(response.statusCode)). Try again.")
        }
        defaults.removeObject(forKey: Keys.pending)
        try setToken(TraktRequests.parseToken(data, now: now()))
        defaults.set(pending.redirect, forKey: Keys.loginRedirect)
        if let data = try? await call(TraktRequests.settings()), let name = TraktRequests.parseUsername(data) {
            username = name
            defaults.set(name, forKey: Keys.username)
        }
    }

    func logOut() {
        if let token {
            let request = TraktRequests.authorized(TraktRequests.revoke(token: token.accessToken), accessToken: nil)
            let transport = transport
            Task { _ = try? await transport(request) }
        }
        setToken(nil)
        username = nil
        for key in [Keys.username, Keys.loginRedirect, Keys.lastActivity, Keys.synced] {
            defaults.removeObject(forKey: key)
        }
        watchlists = [:]
        ratings = [:]
    }

    // MARK: Calls

    /// A call with a fresh token: refreshed a day before expiry and once after a 401. A refused refresh logs out.
    /// Returns the body and status; only a lost login throws for the status.
    func rawCall(_ request: URLRequest) async throws -> (Data, Int) {
        let isAPI = request.url?.host() == "api.trakt.tv"
        var used = token
        if isAPI, let current = used, current.expiresAt - now() < Self.refreshAhead {
            used = await refresh(current) ?? current
        }
        var (data, response) = try await transport(TraktRequests.authorized(request, accessToken: used?.accessToken))
        if isAPI, response.statusCode == 401, let current = used {
            if let refreshed = await refresh(current) {
                (data, response) = try await transport(TraktRequests.authorized(
                    request,
                    accessToken: refreshed.accessToken
                ))
            }
            if response.statusCode == 401 {
                setToken(nil)
                onExpired()
                throw TrackerError.loginExpired(.trakt)
            }
        }
        if response.statusCode == 429 {
            throw TrackerError.rateLimited(.trakt, retryAfter: TrackerHTTP.retryAfter(response))
        }
        return (data, response.statusCode)
    }

    /// `rawCall` that throws for any status but 2xx.
    @discardableResult
    func call(_ request: URLRequest) async throws -> Data {
        let (data, status) = try await rawCall(request)
        if status == 401 {
            throw TrackerError.notLoggedIn
        }
        guard (200 ..< 300).contains(status) else { throw TrackerError.api("Trakt returned HTTP \(status).") }
        return data
    }

    /// Trakt asks for at most one write a second.
    @discardableResult
    private func write(_ request: URLRequest) async throws -> Data {
        let wait = Self.writeSpacing - (now() - lastWrite)
        if wait > 0 {
            try? await Task.sleep(for: .milliseconds(wait))
        }
        defer { lastWrite = now() }
        return try await call(request)
    }

    /// One refresh at a time: refresh tokens are single use.
    private func refresh(_ used: TraktToken) async -> TraktToken? {
        if let current = token, current.accessToken != used.accessToken {
            return current
        }
        if let refreshTask {
            return await refreshTask.value
        }
        guard !used.refreshToken.isEmpty else { return nil }
        let redirect = loginRedirect
        let request = TraktRequests.authorized(
            TraktRequests.refresh(refreshToken: used.refreshToken, redirect: redirect),
            accessToken: nil
        )
        let transport = transport
        let time = now()
        let task = Task<TraktToken?, Never> {
            guard let (data, response) = try? await transport(request), (200 ..< 300).contains(response.statusCode)
            else { return nil }
            return try? TraktRequests.parseToken(data, now: time)
        }
        refreshTask = task
        let refreshed = await task.value
        refreshTask = nil
        if let refreshed {
            setToken(refreshed)
        }
        return refreshed
    }

    private func requireLogin() throws {
        guard isLoggedIn else { throw TrackerError.notLoggedIn }
    }

    // MARK: Entries

    /// The user's state for a show or movie, nil when it's not tracked there (no plays, not on the watchlist).
    func entry(traktID: Int64, kind: MediaKind) async throws -> RemoteAnimeEntry? {
        try requireLogin()
        let onWatchlist = try await watchlist(kind).contains(traktID)
        let rating = try await ratingsOf(kind).map { $0[traktID] ?? 0 }
        if kind == .movie {
            let plays = try await TraktRequests.parsePlays(call(TraktRequests.movieHistory(traktID)))
            guard let status = TVTrackRules.traktStatus(
                kind: kind, watchedCount: plays.count, airedCount: 1, ended: true, onWatchlist: onWatchlist
            ) else { return nil }
            let progress = plays.isEmpty ? 0 : 1
            setSyncedProgress(key(kind, traktID), progress)
            return TraktRequests.entry(
                traktID: traktID, kind: kind, title: "", url: nil, status: status, progress: progress, total: 1,
                rating: rating, updatedAt: plays.first?.watchedAt ?? 0
            )
        }
        let progress = try await TraktRequests.parseProgress(call(TraktRequests.showProgress(traktID)))
        let ended = await isEnded(traktID)
        guard let status = TVTrackRules.traktStatus(
            kind: kind, watchedCount: progress.watched.count, airedCount: progress.aired.count, ended: ended,
            onWatchlist: onWatchlist
        ) else { return nil }
        let last = progress.watched.max() ?? 0
        setSyncedProgress(key(kind, traktID), last)
        var entry = TraktRequests.entry(
            traktID: traktID, kind: kind, title: "", url: nil, status: status, progress: last,
            total: ended ? progress.aired.max() ?? 0 : 0, rating: rating, updatedAt: progress.lastWatchedAt
        )
        entry.airing = !ended
        return entry
    }

    /// Sends a row: rating, watchlist, then the history diff.
    func save(_ track: MediaTrackRecord) async throws -> Millis {
        try requireLogin()
        let kind = TraktRequests.kind(ofURL: track.remoteURL)
        let id = track.remoteID
        try await syncRating(kind, id: id, wanted: TVTracking.personalScore(track.score))
        try await syncWatchlist(kind, id: id, wanted: track.animeStatus == .planToWatch && track.lastEpisodeSeen < 1)
        if kind == .movie {
            try await syncMovie(track)
        } else {
            try await syncShow(track)
        }
        return now()
    }

    private func syncShow(_ track: MediaTrackRecord) async throws {
        let id = track.remoteID
        let target = track.progress
        let progress = try await TraktRequests.parseProgress(call(TraktRequests.showProgress(id)))
        let diff = TVTrackRules.historyDiff(
            aired: progress.aired,
            watched: progress.watched.union(recentlyScrobbled(.tv, id: id)),
            // A rewatch starts over here; the plays on Trakt stay.
            previous: track.animeStatus == .rewatching ? nil : syncedProgress(key(.tv, id)),
            target: target
        )
        if !diff.add.isEmpty {
            try await write(TraktRequests.addHistory(.tv, traktID: id, codes: diff.add, watchedAt: now()))
        }
        if !diff.remove.isEmpty {
            try await write(TraktRequests.removeHistory(.tv, traktID: id, codes: diff.remove))
        }
        setSyncedProgress(key(.tv, id), target)
    }

    private func syncMovie(_ track: MediaTrackRecord) async throws {
        let id = track.remoteID
        let watched = track.lastEpisodeSeen >= 1
        let previous = syncedProgress(key(.movie, id))
        if watched, previous != 1, recentlyScrobbled(.movie, id: id).isEmpty {
            let plays = try await TraktRequests.parsePlays(call(TraktRequests.movieHistory(id)))
            if plays.isEmpty {
                try await write(TraktRequests.addHistory(.movie, traktID: id, codes: [], watchedAt: now()))
            }
        } else if !watched, previous == 1 {
            try await removeLastPlay(track)
        }
        setSyncedProgress(key(.movie, id), watched ? 1 : 0)
    }

    func remove(_ track: MediaTrackRecord) async throws {
        let kind = TraktRequests.kind(ofURL: track.remoteURL)
        try await write(TraktRequests.removeAll(kind, traktID: track.remoteID))
        _ = try? await write(TraktRequests.removeWatchlist(kind, traktID: track.remoteID))
        _ = try? await write(TraktRequests.removeRating(kind, traktID: track.remoteID))
        watchlists[kind] = nil
        ratings[kind] = nil
    }

    /// Best effort: a duplicate within the hour (409) is fine.
    func scrobble(_ track: MediaTrackRecord, action: ScrobbleAction, code: Int, progress: Double) async throws {
        let kind = TraktRequests.kind(ofURL: track.remoteURL)
        let (_, status) = try await rawCall(TraktRequests.scrobble(
            action, kind: kind, traktID: track.remoteID, code: code, progress: progress
        ))
        guard (200 ..< 300).contains(status) || status == 409 else {
            throw TrackerError.api("Trakt returned HTTP \(status).")
        }
        if action == .stop, progress >= TraktRequests.watchedProgress {
            scrobbled["\(key(kind, track.remoteID)):\(code)"] = now()
        }
    }

    /// A rewatched movie: one more play, unless a scrobble just added it.
    func addPlay(_ track: MediaTrackRecord) async throws {
        guard recentlyScrobbled(.movie, id: track.remoteID).isEmpty else { return }
        try await write(TraktRequests.addHistory(.movie, traktID: track.remoteID, codes: [], watchedAt: now()))
    }

    /// Undo of a play: removes the newest one.
    func removeLastPlay(_ track: MediaTrackRecord) async throws {
        let plays = try await TraktRequests.parsePlays(call(TraktRequests.movieHistory(track.remoteID)))
        guard let play = plays.first else { return }
        try await write(TraktRequests.removePlays([play.historyID]))
        let prefix = key(.movie, track.remoteID)
        scrobbled = scrobbled.filter { !$0.key.hasPrefix(prefix) }
    }

    /// `/sync/last_activities`: false when nothing changed since the last pull.
    func hasRemoteChanges() async -> Bool {
        guard let data = try? await call(TraktRequests.lastActivities()),
              let latest = TraktRequests.parseLastActivity(data) else { return true }
        if latest == defaults.string(forKey: Keys.lastActivity) {
            return false
        }
        defaults.set(latest, forKey: Keys.lastActivity)
        watchlists = [:]
        ratings = [:]
        return true
    }

    // MARK: Helpers

    private func syncRating(_ kind: MediaKind, id: Int64, wanted: Int?) async throws {
        let current = try await ratingsOf(kind)?[id]
        guard current != wanted else { return }
        if let wanted {
            try await write(TraktRequests.rate(kind, traktID: id, rating: wanted))
        } else if current != nil {
            try await write(TraktRequests.removeRating(kind, traktID: id))
        }
        if var cached = ratings[kind] {
            cached.values[id] = wanted
            ratings[kind] = cached
        }
    }

    /// Free accounts have a watchlist limit (HTTP 420): Plan to watch then stays local, best effort.
    private func syncWatchlist(_ kind: MediaKind, id: Int64, wanted: Bool) async throws {
        let listed = try await watchlist(kind).contains(id)
        guard listed != wanted else { return }
        do {
            let request = wanted ? TraktRequests.addWatchlist(kind, traktID: id)
                : TraktRequests.removeWatchlist(kind, traktID: id)
            let (_, status) = try await rawCall(request)
            lastWrite = now()
            guard (200 ..< 300).contains(status) else { return }
            if var cached = watchlists[kind] {
                if wanted {
                    cached.ids.insert(id)
                } else {
                    cached.ids.remove(id)
                }
                watchlists[kind] = cached
            }
        } catch {
            // Plan to watch stays local; only a lost login matters here.
            if case TrackerError.loginExpired = error {
                throw error
            }
        }
    }

    private func watchlist(_ kind: MediaKind) async throws -> Set<Int64> {
        if let cached = watchlists[kind], now() - cached.at < Self.cacheTime {
            return cached.ids
        }
        var ids: Set<Int64> = []
        do {
            ids = try await Set(TraktRequests.parseList(call(TraktRequests.watchlist(kind)), kind: kind).map(\.traktID))
        } catch let TrackerError.loginExpired(tracker) {
            throw TrackerError.loginExpired(tracker)
        } catch {}
        watchlists[kind] = (ids, now())
        return ids
    }

    /// nil when the ratings couldn't be read, so the local score is kept.
    private func ratingsOf(_ kind: MediaKind) async throws -> [Int64: Int]? {
        if let cached = ratings[kind], now() - cached.at < Self.cacheTime {
            return cached.values
        }
        do {
            let values = try await TraktRequests.parseRatings(call(TraktRequests.ratings(kind)), kind: kind)
            ratings[kind] = (values, now())
            return values
        } catch let TrackerError.loginExpired(tracker) {
            throw TrackerError.loginExpired(tracker)
        } catch {
            return nil
        }
    }

    private func isEnded(_ traktID: Int64) async -> Bool {
        if let cached = endedShows[traktID], now() - cached.at < Self.endedCacheTime {
            return cached.ended
        }
        let ended = await (try? call(TraktRequests.show(traktID))).map(TraktRequests.parseEnded) ?? false
        endedShows[traktID] = (ended, now())
        return ended
    }

    private func recentlyScrobbled(_ kind: MediaKind, id: Int64) -> Set<Int> {
        let time = now()
        scrobbled = scrobbled.filter { time - $0.value <= Self.scrobbleMemory }
        let prefix = "\(key(kind, id)):"
        return Set(scrobbled.keys.filter { $0.hasPrefix(prefix) }.compactMap { Int($0.dropFirst(prefix.count)) })
    }

    private func key(_ kind: MediaKind, _ id: Int64) -> String {
        "\(TraktRequests.type(kind)):\(id)"
    }

    /// The progress code last sent or pulled, so a backward move removes only what it undoes.
    func syncedProgress(_ key: String) -> Int? {
        (defaults.dictionary(forKey: Keys.synced) as? [String: Int])?[key]
    }

    private func setSyncedProgress(_ key: String, _ code: Int) {
        var synced = defaults.dictionary(forKey: Keys.synced) as? [String: Int] ?? [:]
        synced[key] = code
        defaults.set(synced, forKey: Keys.synced)
    }
}

/// The read-only lists: the import, related titles and recommendations.
extension TraktClient {
    // MARK: Search and lookup

    func search(_ query: String) async throws -> [TraktItem] {
        try await TraktRequests.parseSearch(call(TraktRequests.search(query)))
    }

    /// The Trakt item for ids (`trakt`, else IMDb, TMDB, TVDB in that order).
    func lookup(kind: MediaKind, ids: [String: String]) async throws -> TraktItem? {
        if let id = ids["trakt"].flatMap { Int64($0) } {
            return TraktItem(kind: kind, traktID: id, slug: nil, title: "", year: nil, ids: ids)
        }
        for provider in ["imdb", "tmdb", "tvdb"] {
            guard let id = ids[provider], !id.isEmpty else { continue }
            let found = try await TraktRequests.parseSearch(call(TraktRequests.lookup(
                provider: provider,
                id: id,
                kind: kind
            )))
            if let item = found.first(where: { $0.kind == kind }) {
                return item
            }
        }
        return nil
    }

    /// The next episode to watch (code, air time), nil when caught up or unknown.
    func nextEpisode(traktID: Int64) async throws -> (code: Int, airsAt: Millis)? {
        let progress = try await TraktRequests.parseProgress(call(TraktRequests.showProgress(traktID)))
        return progress.next.map { ($0, progress.nextAiredAt) }
    }

    /// Watched shows and the watchlist, for "Track your library".
    func importList() async throws -> [(item: TraktItem, status: AnimeStatus)] {
        try requireLogin()
        let watching = try await TraktRequests.parseWatchedShows(call(TraktRequests.watchedShows()))
        var planned: [TraktItem] = []
        for kind in [MediaKind.tv, .movie] {
            planned += try await TraktRequests.parseList(call(TraktRequests.watchlist(kind)), kind: kind)
        }
        let seen = Set(watching.map(\.traktID))
        let watchingRows = watching.map { (item: $0, status: AnimeStatus.watching) }
        let plannedRows = planned.filter { $0.kind == .movie || !seen.contains($0.traktID) }
            .map { (item: $0, status: AnimeStatus.planToWatch) }
        return watchingRows + plannedRows
    }

    func related(kind: MediaKind, traktID: Int64) async throws -> [TraktItem] {
        try await TraktRequests.parseItems(call(TraktRequests.related(kind, traktID: traktID)), kind: kind)
    }

    func recommendations(kind: MediaKind) async throws -> [TraktItem] {
        try await TraktRequests.parseItems(call(TraktRequests.recommendations(kind)), kind: kind)
    }
}

/// The trackers' shared HTTP session, judged by status by the callers.
enum TVHTTP {
    static let live: TVTransport = { request in
        try await TrackerHTTP.data(for: request, step: "Talking to \(request.url?.host() ?? "the tracker")", retries: 1)
    }
}
