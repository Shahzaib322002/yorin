import Foundation
import MangaData

/// J2K's AniList statuses (`Anilist.READING` …) and their API names.
enum AniListStatus: Int, CaseIterable, Identifiable {
    case reading = 1
    case completed = 2
    case paused = 3
    case dropped = 4
    case planToRead = 5
    case rereading = 6

    var id: Int {
        rawValue
    }

    /// J2K's display order (`getStatusList`).
    static let ordered: [AniListStatus] = [.reading, .planToRead, .completed, .rereading, .paused, .dropped]

    var title: String {
        switch self {
        case .reading: "Reading"
        case .completed: "Completed"
        case .paused: "Paused"
        case .dropped: "Dropped"
        case .planToRead: "Plan to read"
        case .rereading: "Rereading"
        }
    }

    var apiName: String {
        switch self {
        case .reading: "CURRENT"
        case .completed: "COMPLETED"
        case .paused: "PAUSED"
        case .dropped: "DROPPED"
        case .planToRead: "PLANNING"
        case .rereading: "REPEATING"
        }
    }

    init(apiName: String) {
        self = AniListStatus.allCases.first { $0.apiName == apiName } ?? .reading
    }
}

/// AniList score formats, and J2K's conversions between list position and the stored
/// 0…100 score (`Anilist.getScoreList`, `indexToScore`, `displayScore`).
enum AniListScoreFormat: String, CaseIterable {
    case point100 = "POINT_100"
    case point10 = "POINT_10"
    case point10Decimal = "POINT_10_DECIMAL"
    case point5 = "POINT_5"
    case point3 = "POINT_3"

    var choices: [String] {
        switch self {
        case .point10: (0 ... 10).map(String.init)
        case .point100: (0 ... 100).map(String.init)
        case .point5: (0 ... 5).map { "\($0) ★" }
        case .point3: ["-", "😦", "😐", "😊"]
        case .point10Decimal: (0 ... 100).map { String(Double($0) / 10) }
        }
    }

    func score(forIndex index: Int) -> Double {
        switch self {
        case .point10: Double(index * 10)
        case .point100, .point10Decimal: Double(index)
        case .point5: index == 0 ? 0 : Double(index * 20 - 10)
        case .point3: index == 0 ? 0 : Double(index * 25 + 10)
        }
    }

    func index(forScore score: Double) -> Int {
        let choices = (0 ..< choices.count).map { self.score(forIndex: $0) }
        return choices.enumerated().min { abs($0.element - score) < abs($1.element - score) }?.offset ?? 0
    }

    func display(_ score: Double) -> String {
        switch self {
        case .point5: score == 0 ? "0 ★" : "\(Int((score + 10) / 20)) ★"
        case .point3: score == 0 ? "0" : score <= 35 ? "😦" : score <= 60 ? "😐" : "😊"
        case .point10: score == 0 ? "0" : String(Int(score / 10))
        case .point10Decimal: String(score / 10)
        case .point100: String(Int(score))
        }
    }
}

/// A search result or library entry from AniList.
struct AniListMedia: Identifiable, Hashable, Decodable {
    let id: Int64
    let title: String
    let cover: String?
    let format: String?
    let status: String?
    let chapters: Int?
    let summary: String?
    /// The romaji, English and native titles and synonyms, for matching library series.
    var altTitles: [String] = []
    var year: Int?

    private enum CodingKeys: String, CodingKey {
        case id, title, coverImage, format, status, chapters, description, synonyms, startDate
    }

    private struct Title: Decodable {
        let userPreferred: String
        let romaji: String?
        let english: String?
        let native: String?
    }

    private struct Cover: Decodable {
        let large: String?
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int64.self, forKey: .id)
        let titles = try container.decode(Title.self, forKey: .title)
        title = titles.userPreferred
        let synonyms = try container.decodeIfPresent([String].self, forKey: .synonyms) ?? []
        altTitles = ([titles.romaji, titles.english, titles.native].compactMap(\.self) + synonyms)
            .filter { !$0.isEmpty && $0 != titles.userPreferred }
        year = try? container.decodeIfPresent(FuzzyDate.self, forKey: .startDate)?.year
        cover = try container.decodeIfPresent(Cover.self, forKey: .coverImage)?.large
        format = try container.decodeIfPresent(String.self, forKey: .format)?.replacingOccurrences(of: "_", with: "-")
        status = try container.decodeIfPresent(String.self, forKey: .status)
        chapters = try container.decodeIfPresent(Int.self, forKey: .chapters)
        summary = try container.decodeIfPresent(String.self, forKey: .description)
    }

    var url: String {
        "https://anilist.co/manga/\(id)"
    }

    var media: TrackerMedia {
        TrackerMedia(
            tracker: .aniList,
            id: id,
            title: title,
            cover: cover,
            format: format,
            status: status?.replacingOccurrences(of: "_", with: " ").capitalized,
            chapters: chapters,
            summary: summary,
            url: url,
            year: year,
            altTitles: altTitles
        )
    }
}

/// A date as AniList sends it.
struct FuzzyDate: Codable, Hashable {
    var year: Int?
    var month: Int?
    var day: Int?

    /// Milliseconds since 1970, 0 when incomplete (J2K's `parseDate`).
    var millis: Millis {
        guard let year, let month, let day,
              let date = Calendar.current.date(from: DateComponents(year: year, month: month, day: day))
        else { return 0 }
        return Millis(date.timeIntervalSince1970 * 1000)
    }

    /// J2K's `createDate`: nil leaves the date alone, -1 clears it.
    static func from(millis: Millis) -> FuzzyDate? {
        if millis == -1 {
            return FuzzyDate()
        }
        guard millis > 0 else { return nil }
        let parts = Calendar.current.dateComponents(
            [.year, .month, .day],
            from: Date(timeIntervalSince1970: Double(millis) / 1000)
        )
        return FuzzyDate(year: parts.year, month: parts.month, day: parts.day)
    }
}

enum TrackerError: Error, LocalizedError, Equatable {
    case notLoggedIn
    case api(String)
    /// The tracker rejected the saved login; the user has to log in again.
    case loginExpired(TrackerID)
    /// HTTP 429; `retryAfter` is the server's wait in seconds when it sent one.
    case rateLimited(TrackerID, retryAfter: Double?)

    var errorDescription: String? {
        switch self {
        case let .rateLimited(tracker, _): "\(tracker.name) is busy (too many requests). Try again in a minute."
        case .notLoggedIn: "Log in to this tracker in Settings → Tracking first."
        case let .api(message): message
        case let .loginExpired(tracker): "\(tracker.name) login expired. Log in again in Settings → Tracking."
        }
    }
}

/// AniList's GraphQL API, with J2K's queries (`AnilistApi.kt`).
struct AniListAPI {
    static let clientID = "56585"
    static let redirectScheme = "tachiyomi-ios"
    static let endpoint = URL(string: "https://graphql.anilist.co/")!

    static var authorizeURL: URL {
        var components = URLComponents(string: "https://anilist.co/api/v2/oauth/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "token"),
        ]
        return components.url!
    }

    /// The access token in AniList's redirect (`…#access_token=…&token_type=Bearer&expires_in=…`).
    static func token(fromRedirect url: URL) -> String? {
        let fragment = url.fragment ?? URLComponents(url: url, resolvingAgainstBaseURL: false)?.query ?? ""
        let pairs = fragment.split(separator: "&").map { $0.split(separator: "=", maxSplits: 1).map(String.init) }
        return pairs.first { $0.first == "access_token" && $0.count == 2 }?.last
    }

    /// Thrown when AniList rejects the token (HTTP 401, or "Invalid token"), so the caller can
    /// ask for a new login instead of retrying.
    struct Unauthorized: Error {}

    /// Whether a response means the token is no longer accepted. AniList answers an expired or
    /// revoked token with 401, or 400 and an "Invalid token" error.
    static func isUnauthorized(status: Int, messages: [String]) -> Bool {
        status == 401 || messages.contains { message in
            let lowered = message.lowercased()
            return lowered.contains("invalid token") || lowered == "unauthorized"
        }
    }

    /// Empty for public queries, which AniList answers without a login.
    let token: String
    var session: URLSession = TrackerHTTP.session

    /// The POST for a GraphQL document and its variables.
    static func request(_ query: String, variables: [String: Any], token: String) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        return request
    }

    func run<Response: Decodable>(
        _ query: String,
        variables: [String: Any] = [:],
        as _: Response.Type
    ) async throws
        -> Response {
        let request = try Self.request(query, variables: variables, token: token)
        let (data, response) = try await TrackerHTTP.data(for: request, step: "Talking to AniList", session: session)
        if response.statusCode == 429 {
            throw TrackerError.rateLimited(.aniList, retryAfter: TrackerHTTP.retryAfter(response))
        }
        let envelope = try? JSONDecoder().decode(GraphQLEnvelope<Response>.self, from: data)
        let messages = envelope?.errors?.map(\.message) ?? []
        if Self.isUnauthorized(status: response.statusCode, messages: messages) {
            throw Unauthorized()
        }
        if !messages.isEmpty {
            throw TrackerError.api(messages.joined(separator: "\n"))
        }
        guard let result = envelope?.data else {
            throw TrackerError.api((200 ..< 300).contains(response.statusCode)
                ? "AniList sent an unexpected response."
                : "AniList returned HTTP \(response.statusCode)")
        }
        return result
    }

    /// The logged-in user's ID and score format.
    func viewer() async throws -> (id: Int, scoreFormat: AniListScoreFormat) {
        let viewer = try await run(Queries.currentUser, as: ViewerResponse.self).viewer
        return (viewer.id, AniListScoreFormat(rawValue: viewer.mediaListOptions.scoreFormat) ?? .point10)
    }

    func search(_ query: String) async throws -> [AniListMedia] {
        try await run(Queries.search, variables: ["query": query], as: SearchResponse.self).page.media
    }

    /// The user's list entry for a manga, if any.
    func libraryEntry(mediaID: Int64, userID: Int) async throws -> TrackRecord? {
        let response = try await run(
            Queries.findLibraryManga,
            variables: ["id": userID, "manga_id": mediaID],
            as: LibraryResponse.self
        )
        guard let entry = response.page.mediaList.first else { return nil }
        return TrackRecord(
            mangaID: 0,
            syncID: TrackerID.aniList.rawValue,
            mediaID: entry.media.id,
            libraryID: entry.id,
            title: entry.media.title,
            lastChapterRead: Double(entry.progress),
            totalChapters: entry.media.chapters ?? 0,
            status: AniListStatus(apiName: entry.status).rawValue,
            score: Double(entry.scoreRaw),
            trackingURL: entry.media.url,
            startDate: entry.startedAt?.millis ?? 0,
            finishDate: entry.completedAt?.millis ?? 0,
            isPrivate: entry.private ?? false
        )
    }

    /// Adds a manga to the user's list; returns the list entry ID.
    func add(_ track: TrackRecord) async throws -> Int64 {
        var variables: [String: Any] = [
            "mangaId": track.mediaID,
            "progress": Int(track.lastChapterRead),
            "status": (AniListStatus(rawValue: track.status) ?? .reading).apiName,
            "private": track.isPrivate,
        ]
        if let started = FuzzyDate.from(millis: track.startDate) {
            variables["startedAt"] = started.dictionary
        }
        if let completed = FuzzyDate.from(millis: track.finishDate) {
            variables["completedAt"] = completed.dictionary
        }
        return try await run(Queries.addToLibrary, variables: variables, as: SaveResponse.self).entry.id
    }

    func update(_ track: TrackRecord) async throws {
        var variables: [String: Any] = [
            "listId": track.libraryID ?? 0,
            "progress": Int(track.lastChapterRead),
            "status": (AniListStatus(rawValue: track.status) ?? .reading).apiName,
            "score": Int(track.score),
            "private": track.isPrivate,
        ]
        if let started = FuzzyDate.from(millis: track.startDate) {
            variables["startedAt"] = started.dictionary
        }
        if let completed = FuzzyDate.from(millis: track.finishDate) {
            variables["completedAt"] = completed.dictionary
        }
        _ = try await run(Queries.updateInLibrary, variables: variables, as: SaveResponse.self)
    }

    func remove(listID: Int64) async throws {
        _ = try await run(Queries.deleteFromLibrary, variables: ["listId": listID], as: EmptyResponse.self)
    }

    /// J2K's GraphQL documents.
    enum Queries {
        static let addToLibrary = """
        mutation AddManga($mangaId: Int, $progress: Int, $status: MediaListStatus, $private: Boolean, \
        $startedAt: FuzzyDateInput, $completedAt: FuzzyDateInput) {
          SaveMediaListEntry (mediaId: $mangaId, progress: $progress, status: $status, private: $private, \
        startedAt: $startedAt, completedAt: $completedAt) { id status }
        }
        """

        static let deleteFromLibrary = """
        mutation DeleteManga($listId: Int) { DeleteMediaListEntry (id: $listId) { deleted } }
        """

        static let updateInLibrary = """
        mutation UpdateManga($listId: Int, $progress: Int, $status: MediaListStatus, $score: Int, $private: Boolean, \
        $startedAt: FuzzyDateInput, $completedAt: FuzzyDateInput) {
          SaveMediaListEntry (id: $listId, progress: $progress, status: $status, scoreRaw: $score, private: $private, \
        startedAt: $startedAt, completedAt: $completedAt) {
            id status progress startedAt { year month day } completedAt { year month day }
          }
        }
        """

        static let media = """
        id title { userPreferred romaji english native } synonyms coverImage { large } format status chapters \
        description startDate { year month day }
        """

        static let search = """
        query Search($query: String) {
          Page (perPage: 50) { media(search: $query, type: MANGA, format_not_in: [NOVEL]) { \(media) } }
        }
        """

        static let findLibraryManga = """
        query ($id: Int!, $manga_id: Int!) {
          Page { mediaList(userId: $id, type: MANGA, mediaId: $manga_id) {
            id status scoreRaw: score(format: POINT_100) progress private
            startedAt { year month day } completedAt { year month day }
            media { \(media) }
          } }
        }
        """

        static let currentUser = """
        query User { Viewer { id mediaListOptions { scoreFormat } } }
        """
    }
}

// MARK: - Response shapes (AniList's keys are capitalised)

private struct ViewerResponse: Decodable {
    struct Viewer: Decodable {
        let id: Int
        let mediaListOptions: Options
    }

    struct Options: Decodable {
        let scoreFormat: String
    }

    let viewer: Viewer

    enum CodingKeys: String, CodingKey {
        case viewer = "Viewer"
    }
}

private struct SearchResponse: Decodable {
    struct Page: Decodable {
        let media: [AniListMedia]
    }

    let page: Page

    enum CodingKeys: String, CodingKey {
        case page = "Page"
    }
}

private struct LibraryEntry: Decodable {
    let id: Int64
    let status: String
    let scoreRaw: Int
    let progress: Int
    let `private`: Bool?
    let startedAt: FuzzyDate?
    let completedAt: FuzzyDate?
    let media: AniListMedia
}

private struct LibraryResponse: Decodable {
    struct Page: Decodable {
        let mediaList: [LibraryEntry]
    }

    let page: Page

    enum CodingKeys: String, CodingKey {
        case page = "Page"
    }
}

private struct SaveResponse: Decodable {
    struct Entry: Decodable {
        let id: Int64
    }

    let entry: Entry

    enum CodingKeys: String, CodingKey {
        case entry = "SaveMediaListEntry"
    }
}

private struct EmptyResponse: Decodable {}

/// GraphQL's response wrapper: data, or errors.
struct GraphQLEnvelope<Response: Decodable>: Decodable {
    struct Message: Decodable {
        let message: String
    }

    let data: Response?
    let errors: [Message]?
}

extension FuzzyDate {
    var dictionary: [String: Any] {
        var values: [String: Any] = [:]
        values["year"] = year ?? NSNull()
        values["month"] = month ?? NSNull()
        values["day"] = day ?? NSNull()
        return values
    }
}
