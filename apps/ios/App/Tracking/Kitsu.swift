import Foundation
import MangaData

/// J2K's Kitsu statuses (`Kitsu.READING` …) and their API names.
enum KitsuStatus: Int, CaseIterable {
    case reading = 1
    case completed = 2
    case onHold = 3
    case dropped = 4
    case planToRead = 5

    /// J2K's display order (`getStatusList`).
    static let ordered: [KitsuStatus] = [.reading, .planToRead, .completed, .onHold, .dropped]

    var title: String {
        switch self {
        case .reading: "Currently reading"
        case .completed: "Completed"
        case .onHold: "On hold"
        case .dropped: "Dropped"
        case .planToRead: "Want to read"
        }
    }

    /// J2K's `toKitsuStatus`.
    var apiName: String {
        switch self {
        case .reading: "current"
        case .completed: "completed"
        case .onHold: "on_hold"
        case .dropped: "dropped"
        case .planToRead: "planned"
        }
    }

    init?(apiName: String) {
        guard let status = KitsuStatus.allCases.first(where: { $0.apiName == apiName }) else { return nil }
        self = status
    }

    /// J2K's `getScoreList`: 0, then 1 to 10 in halves (Kitsu's `ratingTwenty` / 2).
    static let scoreChoices: [String] = ["0"] + (2 ... 20).map { formatScore(Double($0) / 2) }

    /// J2K's `indexToScore`.
    static func score(forIndex index: Int) -> Double {
        index > 0 ? Double(index + 1) / 2 : 0
    }

    static func index(forScore score: Double) -> Int {
        guard score > 0 else { return 0 }
        return min(max(Int((score * 2).rounded()) - 1, 1), scoreChoices.count - 1)
    }

    static func formatScore(_ score: Double) -> String {
        score.rounded() == score ? String(Int(score)) : String(score)
    }
}

/// Kitsu's OAuth tokens, as J2K's `kitsu.OAuth` (stored as JSON in the Keychain).
struct KitsuOAuth: Codable, Equatable {
    var accessToken: String
    var tokenType: String
    /// Seconds since 1970, as Kitsu sends it.
    var createdAt: Int64
    var expiresIn: Int64
    var refreshToken: String?

    private enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case tokenType = "token_type"
        case createdAt = "created_at"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
    }

    init(accessToken: String, tokenType: String, createdAt: Int64, expiresIn: Int64, refreshToken: String?) {
        self.accessToken = accessToken
        self.tokenType = tokenType
        self.createdAt = createdAt
        self.expiresIn = expiresIn
        self.refreshToken = refreshToken
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decode(String.self, forKey: .accessToken)
        tokenType = try container.decodeIfPresent(String.self, forKey: .tokenType) ?? "Bearer"
        createdAt = try container.decodeIfPresent(Int64.self, forKey: .createdAt) ?? Int64(Date().timeIntervalSince1970)
        expiresIn = try container.decodeIfPresent(Int64.self, forKey: .expiresIn) ?? 0
        refreshToken = try container.decodeIfPresent(String.self, forKey: .refreshToken)
    }

    /// J2K's `isExpired`: an hour early, so a request doesn't race the expiry.
    func isExpired(now: Date = Date()) -> Bool {
        Int64(now.timeIntervalSince1970) > createdAt + expiresIn - 3600
    }
}

/// Kitsu's JSON:API, with J2K's requests (`KitsuApi.kt`). As in J2K, a Kitsu track's `mediaID`
/// is the *library entry* ID (so Android backups restore), and searches go through Algolia.
/// Uses kitsu.io, as J2K: kitsu.app puts a Cloudflare check in front of the token endpoint.
struct KitsuAPI {
    static let clientID = "dd031b32d2f56c990b1425efe6c42ad847e7fe3ab46bf1299f05ecd856bdb7dd"
    static let clientSecret = "54d7307928f63414defd96399fc31ba847961ceaecef3a5fd93144e960c0e151"
    static let baseURL = "https://kitsu.io/api/edge/"
    static let loginURL = URL(string: "https://kitsu.io/api/oauth/token")!
    static let algoliaKeyURL = URL(string: "https://kitsu.io/api/edge/algolia-keys/media/")!
    static let algoliaURL = URL(string: "https://AWQO5J657S-dsn.algolia.net/1/indexes/production_media/query/")!
    static let algoliaAppID = "AWQO5J657S"
    static let algoliaFilter = "&facetFilters=%5B%22kind%3Amanga%22%5D&attributesToRetrieve=%5B%22synopsis%22%2C"
        + "%22canonicalTitle%22%2C%22chapterCount%22%2C%22posterImage%22%2C%22startDate%22%2C%22subtype%22%2C"
        + "%22endDate%22%2C%20%22id%22%5D"
    static let jsonAPI = "application/vnd.api+json"

    static func mangaURL(_ id: Int64) -> String {
        "https://kitsu.io/manga/\(id)"
    }

    /// Thrown on HTTP 401 so the caller can refresh the token and retry.
    struct Unauthorized: Error {}

    // MARK: OAuth

    /// J2K's `login`: the password grant with Kitsu's public client.
    static func loginRequest(username: String, password: String) -> URLRequest {
        TrackerHTTP.formRequest(loginURL, fields: [
            ("username", username),
            ("password", password),
            ("grant_type", "password"),
            ("client_id", clientID),
            ("client_secret", clientSecret),
        ])
    }

    /// J2K's `refreshTokenRequest`.
    static func refreshRequest(refreshToken: String) -> URLRequest {
        TrackerHTTP.formRequest(loginURL, fields: [
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", clientID),
            ("client_secret", clientSecret),
        ])
    }

    static func fetchToken(_ request: URLRequest, step: String) async throws -> KitsuOAuth {
        let (data, response) = try await TrackerHTTP.data(for: request, step: step)
        guard (200 ..< 300).contains(response.statusCode) else {
            throw TrackerError.api("\(step) failed. " + failureMessage(response.statusCode, data))
        }
        return try JSONDecoder().decode(KitsuOAuth.self, from: data)
    }

    // MARK: Requests

    let token: String
    var session: URLSession = TrackerHTTP.session

    /// J2K's `getCurrentUser`.
    func currentUserRequest() -> URLRequest {
        authorized(URL(string: "\(Self.baseURL)users?filter%5Bself%5D=true")!)
    }

    /// J2K's `findLibManga`: the user's entry for a manga, with the manga included.
    func findEntryRequest(mangaID: Int64, userID: String) -> URLRequest {
        authorized(URL(string: "\(Self.baseURL)library-entries?filter%5Bmanga_id%5D=\(mangaID)"
                + "&filter%5Buser_id%5D=\(userID)&include=manga")!)
    }

    /// J2K's `getLibManga`: an entry by its library entry ID.
    func entryRequest(libraryID: Int64) -> URLRequest {
        authorized(URL(string: "\(Self.baseURL)library-entries?filter%5Bid%5D=\(libraryID)&include=manga")!)
    }

    /// J2K's `addLibManga`.
    func addRequest(_ track: TrackRecord, mangaID: Int64, userID: String) -> URLRequest {
        let data: [String: Any] = [
            "type": "libraryEntries",
            "attributes": [
                "status": (KitsuStatus(rawValue: track.status) ?? .reading).apiName,
                "progress": Int(track.lastChapterRead),
                "private": track.isPrivate,
            ],
            "relationships": [
                "user": ["data": ["id": userID, "type": "users"]],
                "media": ["data": ["id": mangaID, "type": "manga"]],
            ],
        ]
        return authorized(TrackerHTTP.jsonRequest(
            URL(string: "\(Self.baseURL)library-entries")!, body: ["data": data], contentType: Self.jsonAPI
        ))
    }

    /// J2K's `updateLibManga`: progress capped at the total, score in twentieths, `null`
    /// clearing an unset score or date.
    func updateRequest(_ track: TrackRecord) -> URLRequest {
        let progress = [track.totalChapters > 0 ? track.totalChapters : nil, Int(track.lastChapterRead)]
            .compactMap(\.self).min() ?? 0
        let attributes: [String: Any] = [
            "status": (KitsuStatus(rawValue: track.status) ?? .reading).apiName,
            "progress": progress,
            "ratingTwenty": track.score > 0 ? String(Int(track.score * 2)) as Any : NSNull(),
            "startedAt": Self.isoDate(fromMillis: track.startDate) ?? NSNull(),
            "finishedAt": Self.isoDate(fromMillis: track.finishDate) ?? NSNull(),
            "private": track.isPrivate,
        ]
        let body: [String: Any] = ["data": ["type": "libraryEntries", "id": track.mediaID, "attributes": attributes]]
        return authorized(TrackerHTTP.jsonRequest(
            URL(string: "\(Self.baseURL)library-entries/\(track.mediaID)")!,
            method: "PATCH", body: body, contentType: Self.jsonAPI
        ))
    }

    func removeRequest(libraryID: Int64) -> URLRequest {
        let body: [String: Any] = ["data": ["type": "libraryEntries", "id": libraryID]]
        return authorized(TrackerHTTP.jsonRequest(
            URL(string: "\(Self.baseURL)library-entries/\(libraryID)")!,
            method: "DELETE", body: body, contentType: Self.jsonAPI
        ))
    }

    /// J2K's `algoliaSearch`: Kitsu's Algolia index, manga only.
    static func algoliaRequest(query: String, key: String) -> URLRequest {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? query
        var request = TrackerHTTP.jsonRequest(algoliaURL, body: ["params": "query=\(encoded)\(algoliaFilter)"])
        request.setValue(algoliaAppID, forHTTPHeaderField: "X-Algolia-Application-Id")
        request.setValue(key, forHTTPHeaderField: "X-Algolia-API-Key")
        return request
    }

    // MARK: Calls

    /// The logged-in user's ID.
    func currentUser() async throws -> String {
        try await Self.parseUserID(send(currentUserRequest(), step: "Loading your Kitsu profile"))
    }

    func search(_ query: String) async throws -> [TrackerMedia] {
        let key = try await Self.parseAlgoliaKey(send(authorized(Self.algoliaKeyURL), step: "Searching Kitsu"))
        let (data, response) = try await TrackerHTTP.data(
            for: Self.algoliaRequest(query: query, key: key), step: "Searching Kitsu", session: session
        )
        if response.statusCode == 429 {
            throw TrackerError.rateLimited(.kitsu, retryAfter: TrackerHTTP.retryAfter(response))
        }
        guard (200 ..< 300).contains(response.statusCode) else {
            throw TrackerError.api("Kitsu search returned HTTP \(response.statusCode).")
        }
        return try Self.parseSearch(data)
    }

    func findEntry(mangaID: Int64, userID: String) async throws -> TrackRecord? {
        try await Self.parseEntries(send(findEntryRequest(mangaID: mangaID, userID: userID))).first
    }

    func entry(libraryID: Int64) async throws -> TrackRecord? {
        try await Self.parseEntries(send(entryRequest(libraryID: libraryID))).first
    }

    /// Adds the manga to the list; returns the new library entry ID.
    func add(_ track: TrackRecord, mangaID: Int64, userID: String) async throws -> Int64 {
        try await Self.parseCreatedID(send(addRequest(track, mangaID: mangaID, userID: userID)))
    }

    /// Saves the entry; returns the track with the dates Kitsu stored.
    func update(_ track: TrackRecord) async throws -> TrackRecord {
        try await Self.applyUpdateResponse(send(updateRequest(track)), to: track)
    }

    func remove(libraryID: Int64) async throws {
        _ = try await send(removeRequest(libraryID: libraryID))
    }

    // MARK: Parsing

    static func parseUserID(_ data: Data) throws -> String {
        guard let first = try object(data)["data"].flatMap({ $0 as? [[String: Any]] })?.first,
              let id = stringValue(first["id"]) else {
            throw TrackerError.api("Kitsu didn't return your user.")
        }
        return id
    }

    static func parseAlgoliaKey(_ data: Data) throws -> String {
        guard let key = try (object(data)["media"] as? [String: Any])?["key"] as? String else {
            throw TrackerError.api("Kitsu didn't return a search key.")
        }
        return key
    }

    /// J2K's `KitsuSearchManga`, novels left out.
    static func parseSearch(_ data: Data) throws -> [TrackerMedia] {
        let hits = try object(data)["hits"] as? [[String: Any]] ?? []
        return hits.compactMap { hit in
            guard let id = int64Value(hit["id"]), let title = hit["canonicalTitle"] as? String else { return nil }
            let subtype = hit["subtype"] as? String
            guard subtype != "novel" else { return nil }
            let poster = hit["posterImage"] as? [String: Any]
            return TrackerMedia(
                tracker: .kitsu,
                id: id,
                title: title,
                cover: poster?["original"] as? String,
                format: subtype?.capitalized,
                status: hit["endDate"] is String ? "Finished" : "Publishing",
                chapters: (hit["chapterCount"] as? Int).flatMap { $0 > 0 ? $0 : nil },
                summary: hit["synopsis"] as? String,
                url: mangaURL(id),
                year: (hit["startDate"] as? String).flatMap { Int($0.prefix(4)) }
            )
        }
    }

    /// J2K's `KitsuLibManga.toTrack`: library entries with their included manga.
    static func parseEntries(_ data: Data) throws -> [TrackRecord] {
        let root = try object(data)
        let entries = root["data"] as? [[String: Any]] ?? []
        let included = root["included"] as? [[String: Any]] ?? []
        return entries.compactMap { entry in
            guard let libraryID = int64Value(entry["id"]),
                  let attributes = entry["attributes"] as? [String: Any] else { return nil }
            let mangaRef = ((entry["relationships"] as? [String: Any])?["manga"] as? [String: Any])?["data"]
                as? [String: Any]
            let manga = included.first { stringValue($0["id"]) == stringValue(mangaRef?["id"]) } ?? included.first
            let mangaAttributes = manga?["attributes"] as? [String: Any] ?? [:]
            let mangaID = int64Value(manga?["id"])
            return TrackRecord(
                mangaID: 0,
                syncID: TrackerID.kitsu.rawValue,
                mediaID: libraryID,
                libraryID: libraryID,
                title: mangaAttributes["canonicalTitle"] as? String ?? "",
                lastChapterRead: Double(attributes["progress"] as? Int ?? 0),
                totalChapters: mangaAttributes["chapterCount"] as? Int ?? 0,
                status: (KitsuStatus(apiName: attributes["status"] as? String ?? "") ?? .reading).rawValue,
                score: (stringValue(attributes["ratingTwenty"]).flatMap(Double.init) ?? 0) / 2,
                trackingURL: mangaID.map(mangaURL) ?? "",
                startDate: millis(fromISODate: attributes["startedAt"] as? String),
                finishDate: millis(fromISODate: attributes["finishedAt"] as? String),
                isPrivate: attributes["private"] as? Bool ?? false
            )
        }
    }

    static func parseCreatedID(_ data: Data) throws -> Int64 {
        guard let id = try int64Value((object(data)["data"] as? [String: Any])?["id"]) else {
            throw TrackerError.api("Kitsu didn't return the new list entry.")
        }
        return id
    }

    /// J2K's `updateLibManga` response handling: Kitsu's dates win, a missing one only clears an unset one.
    static func applyUpdateResponse(_ data: Data, to track: TrackRecord) throws -> TrackRecord {
        var track = track
        guard let attributes = try (object(data)["data"] as? [String: Any])?["attributes"] as? [String: Any]
        else { return track }
        let started = millis(fromISODate: attributes["startedAt"] as? String)
        if track.startDate <= 0 || started > 0 {
            track.startDate = started
        }
        let finished = millis(fromISODate: attributes["finishedAt"] as? String)
        if track.finishDate <= 0 || finished > 0 {
            track.finishDate = finished
        }
        return track
    }

    // MARK: Helpers

    /// `KitsuDateHelper`: ISO 8601 with milliseconds, in UTC.
    static func isoDate(fromMillis millis: Millis) -> String? {
        guard millis > 0 else { return nil }
        return isoFormatter.string(from: Date(timeIntervalSince1970: Double(millis) / 1000))
    }

    static func millis(fromISODate string: String?) -> Millis {
        guard let string else { return 0 }
        let date = isoFormatter.date(from: string) ?? ISO8601DateFormatter().date(from: string)
        return date.map { Millis($0.timeIntervalSince1970 * 1000) } ?? 0
    }

    private static var isoFormatter: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }

    static func failureMessage(_ code: Int, _ data: Data) -> String {
        let root = (try? object(data)) ?? [:]
        if let description = root["error_description"] as? String {
            return description
        }
        if let errors = root["errors"] as? [[String: Any]],
           let detail = errors.compactMap({ ($0["detail"] ?? $0["title"]) as? String }).first {
            return "Kitsu returned HTTP \(code): \(detail)"
        }
        if String(data: data.prefix(200), encoding: .utf8)?.contains("Just a moment") == true {
            return "Kitsu returned a Cloudflare check (HTTP \(code)). Try again later."
        }
        return "Kitsu returned HTTP \(code)."
    }

    static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TrackerError.api("Kitsu sent an unexpected response.")
        }
        return object
    }

    static func stringValue(_ value: Any?) -> String? {
        switch value {
        case let string as String: string
        case let number as NSNumber: number.stringValue
        default: nil
        }
    }

    static func int64Value(_ value: Any?) -> Int64? {
        stringValue(value).flatMap { Int64($0) }
    }

    func authorized(_ url: URL) -> URLRequest {
        authorized(URLRequest(url: url))
    }

    func authorized(_ request: URLRequest) -> URLRequest {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.jsonAPI, forHTTPHeaderField: "Accept")
        return request
    }

    func send(_ request: URLRequest, step: String = "Talking to Kitsu") async throws -> Data {
        let (data, response) = try await TrackerHTTP.data(
            for: request, step: step, session: session, retries: request.httpMethod == "GET" ? 1 : 0
        )
        if response.statusCode == 401 {
            throw Unauthorized()
        }
        guard (200 ..< 300).contains(response.statusCode) else {
            throw TrackerError.api(Self.failureMessage(response.statusCode, data))
        }
        return data
    }
}
