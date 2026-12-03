import Foundation
import MangaData

/// `POST /oauth2/device`: the code to show, the page that takes it (with the code prefilled when Simkl sends
/// `verification_uri_complete`), the device code to poll with, and how long and how often.
struct SimklDeviceCode: Equatable, Sendable {
    var deviceCode: String
    var userCode: String
    var verificationURL: String
    var expiresIn: Int
    var interval: Int
}

/// `/sync/watched` for one item: its Simkl id, list, and aired / watched episodes (season codes for TV).
struct SimklWatched: Equatable, Sendable {
    var simklID: Int64
    var list: String?
    var aired: [Int]
    var watched: Set<Int>
    var toBeAired: Int
    var total: Int
    var lastWatchedAt: Millis
}

/// Simkl's requests and parsers, pure for tests. Every call carries `client_id`, `app-name` and `app-version`.
enum SimklRequests {
    static let clientID = "bea5702c4608d728052096ea3e16018078ca0af4ac9845a1098596bda9bca096"
    static let api = "https://api.simkl.com"
    static let appName = "yorin"

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    /// Adds `client_id`, `app-name`, `app-version`, the API key header and (except for the login and search calls)
    /// the bearer token.
    static func authorized(_ request: URLRequest, token: String?, version: String = appVersion) -> URLRequest {
        var request = request
        if let url = request.url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            var items = (components.queryItems ?? [])
                .filter { !["client_id", "app-name", "app-version"].contains($0.name) }
            items += [
                URLQueryItem(name: "client_id", value: clientID),
                URLQueryItem(name: "app-name", value: appName),
                URLQueryItem(name: "app-version", value: version),
            ]
            components.queryItems = items
            request.url = components.url
        }
        request.setValue(clientID, forHTTPHeaderField: "simkl-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let path = request.url?.path() ?? ""
        let isPublic = path.hasPrefix("/oauth") || path.hasPrefix("/search/")
        if let token, !isPublic {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    // MARK: Device login (OAuth 2.0, RFC 8628)

    static func deviceCode() -> URLRequest {
        post("\(api)/oauth2/device", body: ["client_id": clientID])
    }

    static func parseDeviceCode(_ data: Data) throws -> SimklDeviceCode {
        let root = TraktRequests.object(data)
        guard let device = root["device_code"] as? String, let code = root["user_code"] as? String else {
            throw TrackerError.api(root["message"] as? String ?? root["error_description"] as? String
                ?? "Simkl didn't return a code.")
        }
        let url = ["verification_uri_complete", "verification_uri", "verification_url"]
            .lazy.compactMap { root[$0] as? String }.first { !$0.isEmpty }
        return SimklDeviceCode(
            deviceCode: device,
            userCode: code,
            verificationURL: url ?? "https://simkl.com/pin",
            expiresIn: TraktRequests.int(root["expires_in"]) ?? 900,
            interval: TraktRequests.int(root["interval"]) ?? 5
        )
    }

    static func pollToken(_ deviceCode: String) -> URLRequest {
        post("\(api)/oauth2/token", body: [
            "client_id": clientID,
            "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
            "device_code": deviceCode,
        ])
    }

    enum PollResult: Equatable, Sendable {
        case token(String)
        case pending
        /// Polling too fast: wait 5 seconds longer from now on.
        case slowDown
        /// The code expired: start again with a fresh one.
        case expired
        /// The user declined.
        case denied
    }

    /// The waiting states come back as HTTP 400 with an `error` code; a token as 200.
    static func parsePoll(_ data: Data, status: Int = 200) throws -> PollResult {
        let root = TraktRequests.object(data)
        switch root["error"] as? String {
        case "authorization_pending": return .pending
        case "slow_down": return .slowDown
        case "expired_token": return .expired
        case "access_denied": return .denied
        default: break
        }
        if (200 ..< 300).contains(status), let token = root["access_token"] as? String, !token.isEmpty {
            return .token(token)
        }
        throw TrackerError.api(root["error_description"] as? String ?? root["message"] as? String
            ?? "Simkl returned HTTP \(status).")
    }

    static func settings() -> URLRequest {
        get("\(api)/users/settings")
    }

    static func parseUsername(_ data: Data) -> String? {
        (TraktRequests.object(data)["user"] as? [String: Any])?["name"] as? String
    }

    static func activities() -> URLRequest {
        get("\(api)/sync/activities")
    }

    static func parseActivity(_ data: Data) -> String? {
        TraktRequests.object(data)["all"] as? String
    }

    // MARK: Reading

    /// Looks one item up by any ids (Simkl resolves imdb / tmdb / tvdb itself).
    static func watched(ids: [String: String], episodes: Bool) -> URLRequest {
        var idObject: [String: Any] = [:]
        for (key, value) in ids {
            if key != "imdb", let number = Int64(value) {
                idObject[key] = number
            } else {
                idObject[key] = value
            }
        }
        let url = "\(api)/sync/watched" + (episodes ? "?extended=episodes" : "")
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [["ids": idObject]], options: [.sortedKeys])
        return request
    }

    static func parseWatched(_ data: Data, kind: MediaKind) -> SimklWatched? {
        guard let row = TraktRequests.array(data).first, row["result"] as? String != "not_found",
              let simkl = TraktRequests.int64(row["simkl"])
              ?? TraktRequests.int64((row["ids"] as? [String: Any])?["simkl"]) else { return nil }
        var aired: [Int] = []
        var watched: Set<Int> = []
        for season in row["seasons"] as? [[String: Any]] ?? [] {
            let number = TraktRequests.int(season["number"]) ?? 1
            if number < 1, kind != .anime {
                continue
            }
            for episode in season["episodes"] as? [[String: Any]] ?? [] {
                guard let episodeNumber = TraktRequests.int(episode["number"]) else { continue }
                let code = kind == .anime ? episodeNumber : TVEpisodeCode.encode(season: number, episode: episodeNumber)
                if bool(episode["aired"]) != false {
                    aired.append(code)
                }
                if bool(episode["watched"]) == true {
                    watched.insert(code)
                }
            }
        }
        return SimklWatched(
            simklID: simkl,
            list: row["list"] as? String,
            aired: Array(Set(aired)).sorted(),
            watched: watched,
            toBeAired: TraktRequests.int(row["episodes_to_be_aired"]) ?? 0,
            total: TraktRequests.int(row["episodes_total"]) ?? 0,
            lastWatchedAt: TraktRequests.time(row["last_watched_at"] as? String)
        )
    }

    /// The list entry for a `/sync/watched` answer; nil when the item isn't in the user's library.
    static func entry(_ watched: SimklWatched, kind: MediaKind, title: String) -> RemoteAnimeEntry? {
        guard let status = status(watched.list) ?? (watched.watched.isEmpty ? nil : .watching) else { return nil }
        let progress = switch kind {
        case .movie: status == .completed || watched.lastWatchedAt > 0 ? 1 : 0
        default: watched.watched.max() ?? 0
        }
        let total = switch kind {
        case .movie: 1
        case .anime: watched.total
        default: watched.toBeAired == 0 ? watched.aired.max() ?? 0 : 0
        }
        return RemoteAnimeEntry(
            tracker: .simkl, remoteID: watched.simklID, animeID: watched.simklID, libraryID: nil, title: title,
            progress: progress, totalEpisodes: total, status: status, score: -1, startDate: -1, finishDate: -1,
            updatedAt: watched.lastWatchedAt, url: webURL(kind: kind, simklID: watched.simklID),
            airing: kind == .tv ? watched.toBeAired > 0 : nil
        )
    }

    static func search(_ kind: MediaKind, query: String) -> URLRequest {
        var components = URLComponents(string: "\(api)/search/\(searchType(kind))")!
        components.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "extended", value: "full")]
        return URLRequest(url: components.url!)
    }

    static func parseSearch(_ data: Data, kind: MediaKind) -> [TrackerMedia] {
        TraktRequests.array(data).compactMap { row in
            let ids = row["ids"] as? [String: Any]
            guard let id = TraktRequests.int64(ids?["simkl_id"]) ?? TraktRequests.int64(ids?["simkl"]) else {
                return nil
            }
            return TrackerMedia(
                tracker: .simkl, id: id, title: row["title"] as? String ?? "",
                cover: (row["poster"] as? String).map { "https://simkl.in/posters/\($0)_m.jpg" },
                format: kind == .movie ? "Movie" : "TV", status: nil, chapters: nil, summary: nil,
                url: webURL(kind: kind, simklID: id), year: TraktRequests.int(row["year"]),
                altTitles: [row["title_en"] as? String, row["title_romaji"] as? String].compactMap(\.self)
            )
        }
    }

    /// `/sync/all-items/{shows|movies}/{status}`, for the one-off import.
    static func allItems(_ kind: MediaKind, status: String) -> URLRequest {
        get("\(api)/sync/all-items/\(plural(kind))/\(status)")
    }

    /// The import's rows: (Simkl id, title, year, external ids, status).
    struct ListItem: Equatable, Sendable {
        var simklID: Int64
        var kind: MediaKind
        var title: String
        var year: Int?
        var ids: [String: String]
        var status: AnimeStatus
    }

    static func parseAllItems(_ data: Data, kind: MediaKind) -> [ListItem] {
        let rows = TraktRequests.object(data)[plural(kind)] as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let item = (row["show"] ?? row["movie"] ?? row["anime"]) as? [String: Any],
                  let ids = item["ids"] as? [String: Any], let simkl = TraktRequests.int64(ids["simkl"])
            else { return nil }
            var external = ["simkl": String(simkl)]
            for key in ["imdb", "tmdb", "tvdb"] {
                if let value = ids[key].map({ "\($0)" }), !value.isEmpty {
                    external[key] = value
                }
            }
            return ListItem(
                simklID: simkl, kind: kind, title: item["title"] as? String ?? "",
                year: TraktRequests.int(item["year"]),
                ids: external, status: status(row["status"] as? String) ?? .watching
            )
        }
    }

    // MARK: Writing

    /// History add: episodes (season codes) or the movie, with an optional list status.
    static func addHistory(
        _ kind: MediaKind,
        simklID: Int64,
        codes: [Int],
        status: String?,
        watchedAt: Millis?
    ) -> URLRequest {
        TraktRequests.post(
            "\(api)/sync/history",
            historyBody(kind, simklID: simklID, codes: codes, status: status, watchedAt: watchedAt)
        )
    }

    static func removeHistory(_ kind: MediaKind, simklID: Int64, codes: [Int]) -> URLRequest {
        TraktRequests.post(
            "\(api)/sync/history/remove",
            historyBody(kind, simklID: simklID, codes: codes, status: nil, watchedAt: nil)
        )
    }

    static func historyBody(
        _ kind: MediaKind,
        simklID: Int64,
        codes: [Int],
        status: String?,
        watchedAt: Millis?
    ) -> [String: Any] {
        var entry: [String: Any] = ["ids": ["simkl": simklID]]
        if let status {
            entry["status"] = status
        }
        if let watchedAt {
            entry["watched_at"] = TraktRequests.iso(watchedAt)
        }
        if kind == .anime, !codes.isEmpty {
            entry["episodes"] = codes.sorted().map { ["number": $0] }
        } else if kind != .movie, !codes.isEmpty {
            entry["seasons"] = TVTrackRules.bySeason(codes).map { season, episodes -> [String: Any] in
                ["number": season, "episodes": episodes.map { ["number": $0] }]
            }
        }
        return [kind == .movie ? "movies" : "shows": [entry]]
    }

    static func addToList(_ kind: MediaKind, simklID: Int64, to list: String) -> URLRequest {
        TraktRequests.post("\(api)/sync/add-to-list", [
            kind == .movie ? "movies" : "shows": [["to": list, "ids": ["simkl": simklID]]],
        ])
    }

    static func rate(_ kind: MediaKind, simklID: Int64, rating: Int) -> URLRequest {
        TraktRequests.post("\(api)/sync/ratings", [
            plural(kind): [["rating": min(max(rating, 1), 10), "ids": ["simkl": simklID]]],
        ])
    }

    static func removeRating(_ kind: MediaKind, simklID: Int64) -> URLRequest {
        TraktRequests.post("\(api)/sync/ratings/remove", [plural(kind): [["ids": ["simkl": simklID]]]])
    }

    static func removeAll(_ kind: MediaKind, simklID: Int64) -> URLRequest {
        removeHistory(kind, simklID: simklID, codes: [])
    }

    static func scrobble(
        _ action: ScrobbleAction,
        kind: MediaKind,
        simklID: Int64,
        code: Int,
        progress: Double
    ) -> URLRequest {
        var body: [String: Any] = ["progress": (min(max(progress, 0), 100) * 100).rounded() / 100]
        switch kind {
        case .movie:
            body["movie"] = ["ids": ["simkl": simklID]]
        case .anime:
            body["anime"] = ["ids": ["simkl": simklID]]
            body["episode"] = ["number": code]
        default:
            body["show"] = ["ids": ["simkl": simklID]]
            body["episode"] = ["season": max(TVEpisodeCode.season(code), 1), "number": TVEpisodeCode.episode(code)]
        }
        return TraktRequests.post("\(api)/scrobble/\(action.rawValue)", body)
    }

    /// Simkl's list names; movies have no Watching / On hold.
    static func listName(_ status: AnimeStatus, kind: MediaKind) -> String {
        switch status {
        case .watching, .rewatching: kind == .movie ? "plantowatch" : "watching"
        case .completed: "completed"
        case .onHold: kind == .movie ? "plantowatch" : "hold"
        case .dropped: "dropped"
        case .planToWatch: "plantowatch"
        }
    }

    static func status(_ list: String?) -> AnimeStatus? {
        switch list {
        case "watching": .watching
        case "completed": .completed
        case "hold": .onHold
        case "dropped": .dropped
        case "plantowatch": .planToWatch
        default: nil
        }
    }

    static func webURL(kind: MediaKind, simklID: Int64) -> String {
        let path = switch kind {
        case .movie: "movies"
        case .anime: "anime"
        default: "tv"
        }
        return "https://simkl.com/\(path)/\(simklID)"
    }

    /// The kind of a stored link from its Simkl URL.
    static func kind(ofURL url: String) -> MediaKind {
        if url.contains("/movies/") {
            return .movie
        }
        return url.contains("/anime/") ? .anime : .tv
    }

    private static func plural(_ kind: MediaKind) -> String {
        switch kind {
        case .movie: "movies"
        case .anime: "anime"
        default: "shows"
        }
    }

    private static func searchType(_ kind: MediaKind) -> String {
        switch kind {
        case .movie: "movie"
        case .anime: "anime"
        default: "tv"
        }
    }

    private static func get(_ url: String) -> URLRequest {
        URLRequest(url: URL(string: url)!)
    }

    private static func post(_ url: String, body: [String: Any]) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    private static func bool(_ value: Any?) -> Bool? {
        switch value {
        case let flag as Bool: flag
        case let text as String: text == "true" ? true : text == "false" ? false : nil
        default: nil
        }
    }
}
