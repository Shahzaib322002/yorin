import Foundation
import MangaData

/// J2K's MangaUpdates lists (`MangaUpdates.READING_LIST` …): the status is the list ID.
enum MangaUpdatesStatus: Int, CaseIterable {
    case reading = 0
    case wishList = 1
    case complete = 2
    case unfinished = 3
    case onHold = 4

    /// J2K's display order (`getStatusList`).
    static let ordered: [MangaUpdatesStatus] = [.reading, .complete, .onHold, .unfinished, .wishList]

    var title: String {
        switch self {
        case .reading: "Reading list"
        case .wishList: "Wish list"
        case .complete: "Complete list"
        case .unfinished: "Unfinished list"
        case .onHold: "On hold list"
        }
    }

    /// J2K's `getScoreList`: "-", then 1.0 to 9.9 in tenths, then 10.0.
    static let scoreChoices: [String] = ["-"] + (1 ... 9).flatMap { whole in
        (0 ... 9).map { "\(whole).\($0)" }
    } + ["10.0"]

    /// J2K's `indexToScore`.
    static func score(forIndex index: Int) -> Double {
        guard index > 0, index < scoreChoices.count else { return 0 }
        return Double(scoreChoices[index]) ?? 0
    }

    static func index(forScore score: Double) -> Int {
        guard score > 0 else { return 0 }
        return min(max(Int(((score - 1) * 10).rounded()) + 1, 1), scoreChoices.count - 1)
    }
}

/// The session token and user ID from a login (J2K's `dto.Context`).
struct MangaUpdatesSession: Decodable, Equatable {
    let sessionToken: String
    let uid: Int64

    private enum CodingKeys: String, CodingKey {
        case sessionToken = "session_token"
        case uid
    }
}

/// MangaUpdates' v1 API, with J2K's requests (`MangaUpdatesApi.kt`). Login is a username and
/// password exchanged for a session token; search needs no login.
struct MangaUpdatesAPI {
    static let baseURL = "https://api.mangaupdates.com/v1"

    /// Thrown on HTTP 401 (an expired session) so the caller can ask for a new login.
    struct Unauthorized: Error {}

    // MARK: Requests

    /// J2K's `authenticate`.
    static func loginRequest(username: String, password: String) -> URLRequest {
        TrackerHTTP.jsonRequest(
            URL(string: "\(baseURL)/account/login")!,
            method: "PUT",
            body: ["username": username, "password": password]
        )
    }

    /// J2K's `search`: drama CDs and novels left out.
    static func searchRequest(_ query: String) -> URLRequest {
        TrackerHTTP.jsonRequest(
            URL(string: "\(baseURL)/series/search")!,
            body: ["search": query, "filter_types": ["drama cd", "novel"]] as [String: Any]
        )
    }

    let token: String
    var session: URLSession = TrackerHTTP.session

    /// J2K's `getSeriesListItem`.
    func listItemRequest(seriesID: Int64) -> URLRequest {
        authorized(URLRequest(url: URL(string: "\(Self.baseURL)/lists/series/\(seriesID)")!))
    }

    func ratingRequest(seriesID: Int64) -> URLRequest {
        authorized(URLRequest(url: URL(string: "\(Self.baseURL)/series/\(seriesID)/rating")!))
    }

    /// J2K's `addSeriesToList` and `updateSeriesListItem` (`createTrackBody`).
    func listRequest(_ track: TrackRecord, adding: Bool) -> URLRequest {
        let item: [String: Any] = [
            "series": ["id": track.mediaID],
            "list_id": track.status,
            "status": ["chapter": Int(track.lastChapterRead)],
        ]
        let path = adding ? "lists/series" : "lists/series/update"
        return authorized(TrackerHTTP.jsonRequest(URL(string: "\(Self.baseURL)/\(path)")!, body: [item]))
    }

    /// J2K's `updateSeriesRating`: a score sets the rating, no score deletes it.
    func ratingUpdateRequest(_ track: TrackRecord) -> URLRequest {
        let url = URL(string: "\(Self.baseURL)/series/\(track.mediaID)/rating")!
        guard track.score > 0 else {
            var request = URLRequest(url: url)
            request.httpMethod = "DELETE"
            return authorized(request)
        }
        return authorized(TrackerHTTP.jsonRequest(url, method: "PUT", body: ["rating": track.score]))
    }

    /// J2K's `removeSeriesFromList`.
    func removeRequest(seriesID: Int64) -> URLRequest {
        authorized(TrackerHTTP.jsonRequest(URL(string: "\(Self.baseURL)/lists/series/delete")!, body: [seriesID]))
    }

    // MARK: Calls

    static func logIn(username: String, password: String) async throws -> MangaUpdatesSession {
        let (data, response) = try await TrackerHTTP.data(
            for: loginRequest(username: username, password: password), step: "Logging in to MangaUpdates"
        )
        guard (200 ..< 300).contains(response.statusCode) else {
            throw TrackerError.api("MangaUpdates login failed. " + failureMessage(response.statusCode, data))
        }
        return try parseSession(data)
    }

    static func search(_ query: String) async throws -> [TrackerMedia] {
        let (data, response) = try await TrackerHTTP.data(
            for: searchRequest(query), step: "Searching MangaUpdates", retries: 1
        )
        if response.statusCode == 429 {
            throw TrackerError.rateLimited(.mangaUpdates, retryAfter: TrackerHTTP.retryAfter(response))
        }
        guard (200 ..< 300).contains(response.statusCode) else {
            throw TrackerError.api(failureMessage(response.statusCode, data))
        }
        return try parseSearch(data)
    }

    /// The user's list entry and rating for a series, or nil when it isn't on a list.
    func entry(for track: TrackRecord) async throws -> TrackRecord? {
        let (data, response) = try await TrackerHTTP.data(
            for: listItemRequest(seriesID: track.mediaID), step: "Loading your MangaUpdates list", session: session,
            retries: 1
        )
        if response.statusCode == 404 {
            return nil
        }
        try Self.check(response, data: data)
        guard var updated = try Self.applyListItem(data, to: track) else { return nil }
        // J2K ignores a failed rating lookup.
        if let rating = try? await TrackerHTTP.data(
            for: ratingRequest(seriesID: track.mediaID), step: "Loading your MangaUpdates rating", session: session
        ), (200 ..< 300).contains(rating.1.statusCode) {
            updated.score = Self.parseRating(rating.0)
        } else {
            updated.score = 0
        }
        return updated
    }

    func add(_ track: TrackRecord) async throws {
        try await send(listRequest(track, adding: true))
    }

    /// Saves the list entry, then the rating.
    func update(_ track: TrackRecord) async throws {
        try await send(listRequest(track, adding: false))
        try await send(ratingUpdateRequest(track), allowing: [404])
    }

    func remove(seriesID: Int64) async throws {
        try await send(removeRequest(seriesID: seriesID))
    }

    // MARK: Parsing

    static func parseSession(_ data: Data) throws -> MangaUpdatesSession {
        struct Envelope: Decodable {
            let context: MangaUpdatesSession?
        }
        guard let session = try JSONDecoder().decode(Envelope.self, from: data).context else {
            throw TrackerError.api("MangaUpdates didn't return a session.")
        }
        return session
    }

    /// J2K's `Record.toTrackSearch`.
    static func parseSearch(_ data: Data) throws -> [TrackerMedia] {
        try JSONDecoder().decode(SearchPage.self, from: data).results.compactMap { result in
            let record = result.record
            guard let id = record.seriesID else { return nil }
            return TrackerMedia(
                tracker: .mangaUpdates,
                id: id,
                title: htmlDecoded(record.title ?? ""),
                cover: record.image?.url?.original,
                format: record.type,
                status: record.year,
                chapters: nil,
                summary: record.description.map(htmlDecoded),
                url: record.url ?? "https://www.mangaupdates.com/series.html?id=\(id)",
                year: record.year.flatMap { Int($0.prefix(4)) }
            )
        }
    }

    /// J2K's `ListItem.copyTo`: the list is the status, the chapter is the progress. Nil when the
    /// response has no list (MangaUpdates answers `{}` for a series that isn't on one).
    static func applyListItem(_ data: Data, to track: TrackRecord) throws -> TrackRecord? {
        let item = try JSONDecoder().decode(ListItem.self, from: data)
        guard let listID = item.listID else { return nil }
        var track = track
        track.status = MangaUpdatesStatus(rawValue: listID)?.rawValue ?? MangaUpdatesStatus.reading.rawValue
        track.lastChapterRead = Double(item.status?.chapter ?? 0)
        if let title = item.series?.title, !title.isEmpty {
            track.title = htmlDecoded(title)
        }
        return track
    }

    static func parseRating(_ data: Data) -> Double {
        struct Rating: Decodable {
            let rating: Double?
        }
        return (try? JSONDecoder().decode(Rating.self, from: data).rating) ?? 0
    }

    /// The few entities MangaUpdates puts in titles and descriptions.
    static func htmlDecoded(_ text: String) -> String {
        var text = text
        for (entity, character) in [
            ("&quot;", "\""), ("&#039;", "'"), ("&#39;", "'"), ("&apos;", "'"),
            ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&"),
        ] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        return text
    }

    static func failureMessage(_ code: Int, _ data: Data) -> String {
        struct Failure: Decodable {
            let reason: String?
        }
        if let reason = try? JSONDecoder().decode(Failure.self, from: data).reason, !reason.isEmpty {
            return reason
        }
        return "MangaUpdates returned HTTP \(code)."
    }

    // MARK: Helpers

    private static func check(_ response: HTTPURLResponse, data: Data, allowing: Set<Int> = []) throws {
        if response.statusCode == 401 {
            throw Unauthorized()
        }
        guard (200 ..< 300).contains(response.statusCode) || allowing.contains(response.statusCode) else {
            throw TrackerError.api(failureMessage(response.statusCode, data))
        }
    }

    private func send(_ request: URLRequest, allowing: Set<Int> = []) async throws {
        let (data, response) = try await TrackerHTTP.data(
            for: request, step: "Updating MangaUpdates", session: session
        )
        try Self.check(response, data: data, allowing: allowing)
    }

    private func authorized(_ request: URLRequest) -> URLRequest {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
}

private struct SearchPage: Decodable {
    struct Result: Decodable {
        let record: SearchRecord
    }

    let results: [Result]
}

private struct SearchImage: Decodable {
    struct URLs: Decodable {
        let original: String?
    }

    let url: URLs?
}

private struct SearchRecord: Decodable {
    let seriesID: Int64?
    let title: String?
    let url: String?
    let description: String?
    let image: SearchImage?
    let type: String?
    let year: String?

    private enum CodingKeys: String, CodingKey {
        case seriesID = "series_id"
        case title, url, description, image, type, year
    }
}

private struct ListItem: Decodable {
    struct Series: Decodable {
        let title: String?
    }

    struct Status: Decodable {
        let chapter: Int?
    }

    let series: Series?
    let listID: Int?
    let status: Status?

    private enum CodingKeys: String, CodingKey {
        case series, status
        case listID = "list_id"
    }
}
