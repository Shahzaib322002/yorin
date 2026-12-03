import CryptoKit
import Foundation
import MangaData

/// A Trakt login: the access token, its single-use refresh token and when it expires (epoch ms).
struct TraktToken: Codable, Equatable, Sendable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Millis
}

/// `/shows/{id}/progress/watched`: aired and watched episodes as season codes, and the next one to watch.
struct TraktProgress: Equatable, Sendable {
    var aired: [Int]
    var watched: Set<Int>
    var lastWatchedAt: Millis
    var next: Int?
    var nextTitle: String?
    /// When `next` airs (epoch ms), 0 when unknown.
    var nextAiredAt: Millis = 0
}

/// A movie or show in a Trakt list: the watchlist, recommendations, related titles, a search or id lookup.
struct TraktItem: Equatable, Sendable {
    var kind: MediaKind
    var traktID: Int64
    var slug: String?
    var title: String
    var year: Int?
    /// `imdb`, `tmdb`, `tvdb`, `trakt`.
    var ids: [String: String]
    var listedAt: Millis = 0

    var url: String {
        TraktRequests.webURL(kind: kind, slug: slug ?? String(traktID))
    }

    var searchResult: TrackerMedia {
        TrackerMedia(
            tracker: .trakt, id: traktID, title: title, cover: ids["imdb"].map { TVRecommendation.poster(forIMDb: $0) },
            format: kind == .movie ? "Movie" : "TV", status: nil, chapters: nil, summary: nil, url: url, year: year
        )
    }
}

/// Trakt's requests and parsers, pure for tests. OAuth runs on `auth.trakt.tv` with PKCE S256 (no client secret); the
/// API on `api.trakt.tv` with `trakt-api-version: 2` and `trakt-api-key`. Shows carry progress as season codes.
enum TraktRequests {
    static let clientID = "nPyMAMtI9Gyh_0R0r2IGiR-7pDtmsfOUfCTg07-Ftb0"
    static let api = "https://api.trakt.tv"
    static let auth = "https://auth.trakt.tv"
    static let redirectScheme = "tachiyomi"
    static let redirect = "tachiyomi://trakt-auth"
    static let redirectOOB = "urn:ietf:wg:oauth:2.0:oob"
    /// Trakt marks an episode or movie watched when a scrobble stops at 80% or more.
    static let watchedProgress = 80.0

    // MARK: PKCE

    /// 64 random URL-safe characters (RFC 7636 allows 43–128).
    static func makeCodeVerifier() -> String {
        let characters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0 ..< 64).map { _ in characters.randomElement() ?? "a" })
    }

    /// `BASE64URL(SHA256(verifier))` without padding.
    static func codeChallenge(_ verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func authorizeURL(challenge: String, state: String, redirect: String = redirect) -> URL {
        var components = URLComponents(string: "\(auth)/oauth/authorize")!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        return components.url!
    }

    /// The code in `tachiyomi://trakt-auth?code=…&state=…`, nil when the state doesn't match.
    static func authCode(fromRedirect url: URL, state: String) -> String? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == state else { return nil }
        return items.first { $0.name == "code" }?.value
    }

    static func exchange(code: String, verifier: String, redirect: String) -> URLRequest {
        post("\(auth)/oauth/token", [
            "code": code,
            "client_id": clientID,
            "redirect_uri": redirect,
            "grant_type": "authorization_code",
            "code_verifier": verifier,
        ])
    }

    static func refresh(refreshToken: String, redirect: String) -> URLRequest {
        post("\(auth)/oauth/token", [
            "refresh_token": refreshToken,
            "client_id": clientID,
            "redirect_uri": redirect,
            "grant_type": "refresh_token",
        ])
    }

    static func revoke(token: String) -> URLRequest {
        post("\(auth)/oauth/revoke", ["token": token, "client_id": clientID])
    }

    static func parseToken(_ data: Data, now: Millis) throws -> TraktToken {
        let root = object(data)
        guard let access = root["access_token"] as? String else {
            throw TrackerError.api("Trakt didn't return a login token.")
        }
        let expiresIn = int64(root["expires_in"]) ?? 86400
        let createdAt = int64(root["created_at"]).map { $0 * 1000 } ?? now
        return TraktToken(
            accessToken: access,
            refreshToken: root["refresh_token"] as? String ?? "",
            expiresAt: createdAt + expiresIn * 1000
        )
    }

    /// Adds the API headers and, for `api.trakt.tv`, the bearer token.
    static func authorized(_ request: URLRequest, accessToken: String?) -> URLRequest {
        var request = request
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2", forHTTPHeaderField: "trakt-api-version")
        request.setValue(clientID, forHTTPHeaderField: "trakt-api-key")
        if let accessToken, request.url?.host() == "api.trakt.tv" {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    static func settings() -> URLRequest {
        get("\(api)/users/settings")
    }

    static func parseUsername(_ data: Data) -> String? {
        let user = object(data)["user"] as? [String: Any]
        return user?["username"] as? String ?? user?["name"] as? String
    }

    static func lastActivities() -> URLRequest {
        get("\(api)/sync/last_activities")
    }

    static func parseLastActivity(_ data: Data) -> String? {
        object(data)["all"] as? String
    }

    // MARK: Lookup and search

    /// `/search/{imdb|tmdb|tvdb}/{id}?type=show|movie`.
    static func lookup(provider: String, id: String, kind: MediaKind) -> URLRequest {
        let id = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return get("\(api)/search/\(provider)/\(id)?type=\(type(kind))&extended=full")
    }

    static func search(_ query: String) -> URLRequest {
        var components = URLComponents(string: "\(api)/search/show,movie")!
        components.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "limit", value: "20"),
            URLQueryItem(name: "extended", value: "full"),
        ]
        return URLRequest(url: components.url!)
    }

    /// `[{type, show|movie: {title, year, ids}}]`.
    static func parseSearch(_ data: Data) -> [TraktItem] {
        array(data).compactMap { row in
            guard let type = row["type"] as? String, let kind = kind(ofType: type),
                  let body = row[type] as? [String: Any] else { return nil }
            return item(kind, body)
        }
    }

    // MARK: Reading the user's state

    static func showProgress(_ traktID: Int64) -> URLRequest {
        get("\(api)/shows/\(traktID)/progress/watched?hidden=false&specials=false&count_specials=false&extended=full")
    }

    static func parseProgress(_ data: Data) -> TraktProgress {
        let root = object(data)
        var aired: [Int] = []
        var watched: Set<Int> = []
        for season in root["seasons"] as? [[String: Any]] ?? [] {
            guard let number = int(season["number"]), number >= 1 else { continue }
            for episode in season["episodes"] as? [[String: Any]] ?? [] {
                guard let episodeNumber = int(episode["number"]) else { continue }
                let code = TVEpisodeCode.encode(season: number, episode: episodeNumber)
                aired.append(code)
                if episode["completed"] as? Bool == true {
                    watched.insert(code)
                }
            }
        }
        let next = root["next_episode"] as? [String: Any]
        var nextCode: Int?
        if let next, let season = int(next["season"]), let number = int(next["number"]) {
            nextCode = TVEpisodeCode.encode(season: season, episode: number)
        }
        return TraktProgress(
            aired: aired.sorted(),
            watched: watched,
            lastWatchedAt: time(root["last_watched_at"] as? String),
            next: nextCode,
            nextTitle: next?["title"] as? String,
            nextAiredAt: time(next?["first_aired"] as? String)
        )
    }

    static func show(_ traktID: Int64) -> URLRequest {
        get("\(api)/shows/\(traktID)?extended=full")
    }

    /// Whether the show finished airing ("ended" or "canceled").
    static func parseEnded(_ data: Data) -> Bool {
        ["ended", "canceled"].contains((object(data)["status"] as? String)?.lowercased() ?? "")
    }

    static func watchlist(_ kind: MediaKind) -> URLRequest {
        get("\(api)/sync/watchlist/\(plural(kind))")
    }

    /// `[{listed_at, type, show|movie}]`.
    static func parseList(_ data: Data, kind: MediaKind) -> [TraktItem] {
        array(data).compactMap { row in
            guard let body = row[type(kind)] as? [String: Any], var item = item(kind, body) else { return nil }
            item.listedAt = time(row["listed_at"] as? String)
            return item
        }
    }

    static func ratings(_ kind: MediaKind) -> URLRequest {
        get("\(api)/sync/ratings/\(plural(kind))")
    }

    /// Trakt id → rating 1–10.
    static func parseRatings(_ data: Data, kind: MediaKind) -> [Int64: Int] {
        var ratings: [Int64: Int] = [:]
        for row in array(data) {
            let ids = (row[type(kind)] as? [String: Any])?["ids"] as? [String: Any]
            if let id = int64(ids?["trakt"]), let rating = int(row["rating"]) {
                ratings[id] = rating
            }
        }
        return ratings
    }

    /// The movie's plays, newest first.
    static func movieHistory(_ traktID: Int64) -> URLRequest {
        get("\(api)/sync/history/movies/\(traktID)?limit=10")
    }

    struct Play: Equatable, Sendable {
        let historyID: Int64
        let watchedAt: Millis
    }

    static func parsePlays(_ data: Data) -> [Play] {
        array(data).compactMap { row in
            int64(row["id"]).map { Play(historyID: $0, watchedAt: time(row["watched_at"] as? String)) }
        }
        .sorted { $0.watchedAt > $1.watchedAt }
    }

    /// Shows with any watched episode, for the import.
    static func watchedShows() -> URLRequest {
        get("\(api)/sync/watched/shows?extended=noseasons")
    }

    static func parseWatchedShows(_ data: Data) -> [TraktItem] {
        array(data).compactMap { row in
            guard let body = row["show"] as? [String: Any], var item = item(.tv, body) else { return nil }
            item.listedAt = time(row["last_watched_at"] as? String)
            return item
        }
    }

    static func related(_ kind: MediaKind, traktID: Int64) -> URLRequest {
        get("\(api)/\(plural(kind))/\(traktID)/related?limit=20")
    }

    static func recommendations(_ kind: MediaKind) -> URLRequest {
        get("\(api)/recommendations/\(plural(kind))?limit=20&ignore_collected=true&ignore_watchlisted=true")
    }

    /// Related and recommendations: a bare array of shows or movies.
    static func parseItems(_ data: Data, kind: MediaKind) -> [TraktItem] {
        array(data).compactMap { item(kind, $0) }
    }

    // MARK: Writing

    static func addHistory(_ kind: MediaKind, traktID: Int64, codes: [Int], watchedAt: Millis?) -> URLRequest {
        post("\(api)/sync/history", itemsBody(kind, traktID: traktID, codes: codes, watchedAt: watchedAt))
    }

    static func removeHistory(_ kind: MediaKind, traktID: Int64, codes: [Int]) -> URLRequest {
        post("\(api)/sync/history/remove", itemsBody(kind, traktID: traktID, codes: codes, watchedAt: nil))
    }

    /// Removes single plays by their history ids.
    static func removePlays(_ historyIDs: [Int64]) -> URLRequest {
        post("\(api)/sync/history/remove", ["ids": historyIDs])
    }

    /// The whole show or movie: every play.
    static func removeAll(_ kind: MediaKind, traktID: Int64) -> URLRequest {
        removeHistory(kind, traktID: traktID, codes: [])
    }

    static func addWatchlist(_ kind: MediaKind, traktID: Int64) -> URLRequest {
        post("\(api)/sync/watchlist", itemsBody(kind, traktID: traktID, codes: [], watchedAt: nil))
    }

    static func removeWatchlist(_ kind: MediaKind, traktID: Int64) -> URLRequest {
        post("\(api)/sync/watchlist/remove", itemsBody(kind, traktID: traktID, codes: [], watchedAt: nil))
    }

    static func rate(_ kind: MediaKind, traktID: Int64, rating: Int) -> URLRequest {
        post("\(api)/sync/ratings", [
            plural(kind): [["rating": min(max(rating, 1), 10), "ids": ["trakt": traktID]]],
        ])
    }

    static func removeRating(_ kind: MediaKind, traktID: Int64) -> URLRequest {
        post("\(api)/sync/ratings/remove", itemsBody(kind, traktID: traktID, codes: [], watchedAt: nil))
    }

    /// `/scrobble/{start|pause|stop}` with the show and its episode (or the movie) and the progress.
    static func scrobble(
        _ action: ScrobbleAction,
        kind: MediaKind,
        traktID: Int64,
        code: Int,
        progress: Double
    ) -> URLRequest {
        var body: [String: Any] = ["progress": (min(max(progress, 0), 100) * 100).rounded() / 100]
        if kind == .movie {
            body["movie"] = ["ids": ["trakt": traktID]]
        } else {
            body["show"] = ["ids": ["trakt": traktID]]
            body["episode"] = ["season": max(TVEpisodeCode.season(code), 1), "number": TVEpisodeCode.episode(code)]
        }
        return post("\(api)/scrobble/\(action.rawValue)", body)
    }

    /// `{shows: [{ids, seasons: [{number, episodes: [{number}]}]}]}` or `{movies: [{ids}]}`.
    static func itemsBody(_ kind: MediaKind, traktID: Int64, codes: [Int], watchedAt: Millis?) -> [String: Any] {
        var entry: [String: Any] = ["ids": ["trakt": traktID]]
        if kind == .movie, let watchedAt {
            entry["watched_at"] = iso(watchedAt)
        }
        if kind != .movie, !codes.isEmpty {
            entry["seasons"] = TVTrackRules.bySeason(codes).map { season, episodes -> [String: Any] in
                [
                    "number": season,
                    "episodes": episodes.map { number -> [String: Any] in
                        var episode: [String: Any] = ["number": number]
                        if let watchedAt {
                            episode["watched_at"] = iso(watchedAt)
                        }
                        return episode
                    },
                ]
            }
        }
        return [plural(kind): [entry]]
    }

    // MARK: Entries

    // The list entry for a Trakt item: derived status, scores and dates unknown (-1) unless rated.
    // swiftlint:disable:next function_parameter_count
    static func entry(
        traktID: Int64,
        kind: MediaKind,
        title: String,
        url: String?,
        status: AnimeStatus,
        progress: Int,
        total: Int,
        rating: Int?,
        updatedAt: Millis
    ) -> RemoteAnimeEntry {
        var entry = RemoteAnimeEntry(
            tracker: .trakt, remoteID: traktID, animeID: traktID, libraryID: nil, title: title, progress: progress,
            totalEpisodes: total, status: status, score: rating.map(Double.init) ?? -1, startDate: -1, finishDate: -1,
            updatedAt: updatedAt, url: url ?? webURL(kind: kind, slug: String(traktID))
        )
        entry.statusDerived = true
        return entry
    }

    static func webURL(kind: MediaKind, slug: String) -> String {
        "https://trakt.tv/\(plural(kind))/\(slug)"
    }

    /// The kind of a stored link from its Trakt URL.
    static func kind(ofURL url: String) -> MediaKind {
        url.contains("/movies/") ? .movie : .tv
    }

    static func type(_ kind: MediaKind) -> String {
        kind == .movie ? "movie" : "show"
    }

    static func plural(_ kind: MediaKind) -> String {
        kind == .movie ? "movies" : "shows"
    }

    private static func kind(ofType type: String) -> MediaKind? {
        switch type {
        case "show": .tv
        case "movie": .movie
        default: nil
        }
    }

    private static func item(_ kind: MediaKind, _ body: [String: Any]) -> TraktItem? {
        guard let ids = body["ids"] as? [String: Any], let trakt = int64(ids["trakt"]) else { return nil }
        var external = ["trakt": String(trakt)]
        if let imdb = ids["imdb"] as? String, !imdb.isEmpty {
            external["imdb"] = imdb
        }
        if let tmdb = int64(ids["tmdb"]) {
            external["tmdb"] = String(tmdb)
        }
        if let tvdb = int64(ids["tvdb"]) {
            external["tvdb"] = String(tvdb)
        }
        return TraktItem(
            kind: kind, traktID: trakt, slug: ids["slug"] as? String, title: body["title"] as? String ?? "",
            year: int(body["year"]), ids: external
        )
    }

    // MARK: JSON

    static func get(_ url: String) -> URLRequest {
        URLRequest(url: URL(string: url)!)
    }

    static func post(_ url: String, _ body: [String: Any]) -> URLRequest {
        TrackerHTTP.jsonRequest(URL(string: url)!, body: body)
    }

    static func iso(_ millis: Millis) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date(timeIntervalSince1970: Double(millis) / 1000))
    }

    static func time(_ value: String?) -> Millis {
        guard let value else { return 0 }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) {
            return Millis(date.timeIntervalSince1970 * 1000)
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value).map { Millis($0.timeIntervalSince1970 * 1000) } ?? 0
    }

    static func object(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    static func array(_ data: Data) -> [[String: Any]] {
        (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
    }

    static func int(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber: number.intValue
        case let text as String: Int(text)
        default: nil
        }
    }

    static func int64(_ value: Any?) -> Int64? {
        switch value {
        case let number as NSNumber: number.int64Value
        case let text as String: Int64(text)
        default: nil
        }
    }
}
