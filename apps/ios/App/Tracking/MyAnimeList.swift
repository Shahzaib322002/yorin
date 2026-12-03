import Foundation
import MangaData

/// J2K's MyAnimeList statuses (`MyAnimeList.READING` …) and their API names. Rereading is
/// "reading" on MAL with `is_rereading` set.
enum MALStatus: Int, CaseIterable, Identifiable {
    case reading = 1
    case completed = 2
    case onHold = 3
    case dropped = 4
    case planToRead = 6
    case rereading = 7

    var id: Int {
        rawValue
    }

    /// J2K's display order (`getStatusList`), plus rereading so a rereading entry shows.
    static let ordered: [MALStatus] = [.reading, .completed, .onHold, .dropped, .planToRead, .rereading]

    var title: String {
        switch self {
        case .reading: "Reading"
        case .completed: "Completed"
        case .onHold: "On hold"
        case .dropped: "Dropped"
        case .planToRead: "Plan to read"
        case .rereading: "Rereading"
        }
    }

    /// J2K's `toMyAnimeListStatus`.
    var apiName: String {
        switch self {
        case .reading, .rereading: "reading"
        case .completed: "completed"
        case .onHold: "on_hold"
        case .dropped: "dropped"
        case .planToRead: "plan_to_read"
        }
    }

    /// J2K's `getStatus`, with the rereading flag winning.
    init(apiName: String, isRereading: Bool = false) {
        if isRereading {
            self = .rereading
            return
        }
        self = MALStatus.allCases.first { $0.apiName == apiName && $0 != .rereading } ?? .reading
    }
}

/// MAL's OAuth tokens, as J2K's `OAuth` (stored as JSON in the Keychain).
struct MALOAuth: Codable, Equatable {
    var refreshToken: String
    var accessToken: String
    var tokenType: String
    /// When the token was issued, in milliseconds since 1970; MAL doesn't send it, so it's set on receipt.
    var createdAt: Millis
    /// Lifetime in seconds.
    var expiresIn: Int64

    private enum CodingKeys: String, CodingKey {
        case refreshToken = "refresh_token"
        case accessToken = "access_token"
        case tokenType = "token_type"
        case createdAt = "created_at"
        case expiresIn = "expires_in"
    }

    init(refreshToken: String, accessToken: String, tokenType: String, createdAt: Millis, expiresIn: Int64) {
        self.refreshToken = refreshToken
        self.accessToken = accessToken
        self.tokenType = tokenType
        self.createdAt = createdAt
        self.expiresIn = expiresIn
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        refreshToken = try container.decode(String.self, forKey: .refreshToken)
        accessToken = try container.decode(String.self, forKey: .accessToken)
        tokenType = try container.decodeIfPresent(String.self, forKey: .tokenType) ?? "Bearer"
        createdAt = try container.decodeIfPresent(Millis.self, forKey: .createdAt) ?? .now
        expiresIn = try container.decode(Int64.self, forKey: .expiresIn)
    }

    /// J2K's `isExpired`.
    func isExpired(now: Millis = .now) -> Bool {
        now > createdAt + expiresIn * 1000
    }
}

/// The user's entry on their MAL list (`my_list_status`).
struct MALListStatus: Decodable, Equatable {
    let status: String
    let score: Int
    let chaptersRead: Double
    let isRereading: Bool
    let startDate: String?
    let finishDate: String?

    private enum CodingKeys: String, CodingKey {
        case status, score
        case chaptersRead = "num_chapters_read"
        case isRereading = "is_rereading"
        case startDate = "start_date"
        case finishDate = "finish_date"
    }

    /// J2K's `parseMangaItem`: copies the entry onto a track; a missing date only clears an unset one.
    func applied(to track: TrackRecord) -> TrackRecord {
        var track = track
        track.status = MALStatus(apiName: status, isRereading: isRereading).rawValue
        track.lastChapterRead = chaptersRead
        track.score = Double(score)
        let started = MyAnimeListAPI.millis(fromISODate: startDate)
        if track.startDate <= 0 || started > 0 {
            track.startDate = started
        }
        let finished = MyAnimeListAPI.millis(fromISODate: finishDate)
        if track.finishDate <= 0 || finished > 0 {
            track.finishDate = finished
        }
        return track
    }
}

/// MyAnimeList's v2 REST API, with J2K's requests (`MyAnimeListApi.kt`). The access token is
/// refreshed by `TrackingManager`, as J2K's `MyAnimeListInterceptor`.
struct MyAnimeListAPI {
    static let clientID = "28e86daacfeb9c1e58fe0003b06fa31a"
    static let redirectScheme = "tachiyomi"
    static let redirectURI = "tachiyomi://myanimelist-auth"
    static let oauthBase = "https://myanimelist.net/v1/oauth2"
    static let apiBase = "https://api.myanimelist.net/v2"
    static let detailFields =
        "id,title,alternative_titles,synopsis,num_chapters,main_picture,status,media_type,start_date"

    /// Thrown on HTTP 401 so the caller can refresh the token and retry.
    struct Unauthorized: Error {}

    // MARK: OAuth

    /// J2K's `PkceUtil.generateCodeVerifier`: 50 random bytes, base64url without padding.
    static func makeCodeVerifier() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0 ..< 50).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The login page. MAL only supports PKCE "plain", so the challenge is the verifier itself.
    /// No `redirect_uri`, as J2K: MAL then uses the one registered for the client, so a small
    /// difference from it (a trailing slash) can't fail the login.
    static func authorizeURL(codeVerifier: String, state: String) -> URL {
        var components = URLComponents(string: "\(oauthBase)/authorize")!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "code_challenge", value: codeVerifier),
            URLQueryItem(name: "code_challenge_method", value: "plain"),
            URLQueryItem(name: "state", value: state),
        ]
        return components.url!
    }

    /// MAL's reason when the redirect carries an error instead of a code (the user denied
    /// access, or the client is misconfigured).
    static func authError(fromRedirect url: URL) -> String? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let error = items.first(where: { $0.name == "error" })?.value else { return nil }
        let message = items.first { $0.name == "error_description" }?.value ?? error
        return message.replacingOccurrences(of: "+", with: " ")
    }

    /// The authorization code in MAL's redirect (`tachiyomi://myanimelist-auth?code=…&state=…`),
    /// if the state matches.
    static func authCode(fromRedirect url: URL, state: String) -> String? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == state else { return nil }
        return items.first { $0.name == "code" }?.value.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// J2K's `getAccessToken`.
    static func tokenRequest(code: String, codeVerifier: String) -> URLRequest {
        formRequest(URL(string: "\(oauthBase)/token")!, method: "POST", fields: [
            ("client_id", clientID),
            ("code", code),
            ("code_verifier", codeVerifier),
            ("grant_type", "authorization_code"),
        ])
    }

    /// J2K's `refreshTokenRequest`.
    static func refreshRequest(_ oauth: MALOAuth) -> URLRequest {
        var request = formRequest(URL(string: "\(oauthBase)/token")!, method: "POST", fields: [
            ("client_id", clientID),
            ("refresh_token", oauth.refreshToken),
            ("grant_type", "refresh_token"),
        ])
        request.setValue("Bearer \(oauth.accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Exchanges a code or refresh token for tokens, stamping when they were issued. `step`
    /// names the call in a network error. A timeout is retried once: a code MAL never received
    /// is still good, and one it did receive fails with MAL's own message instead of a timeout.
    static func fetchToken(
        _ request: URLRequest,
        step: String = "Refreshing the MyAnimeList login",
        session: URLSession = TrackerHTTP.session
    ) async throws -> MALOAuth {
        let (data, response) = try await TrackerHTTP.data(for: request, step: step, session: session, retries: 1)
        try check(response, data: data)
        var oauth = try JSONDecoder().decode(MALOAuth.self, from: data)
        oauth.createdAt = .now
        return oauth
    }

    // MARK: Requests

    let token: String
    var session: URLSession = TrackerHTTP.session

    func currentUserRequest() -> URLRequest {
        authorized(URL(string: "\(Self.apiBase)/users/@me")!)
    }

    /// MAL rejects queries over 64 characters, so J2K trims them.
    func searchRequest(_ query: String) -> URLRequest {
        var components = URLComponents(string: "\(Self.apiBase)/manga")!
        components.queryItems = [
            URLQueryItem(name: "q", value: String(query.prefix(64))),
            URLQueryItem(name: "nsfw", value: "true"),
            URLQueryItem(name: "fields", value: Self.detailFields),
        ]
        return authorized(components.url!)
    }

    func detailsRequest(mediaID: Int64) -> URLRequest {
        var components = URLComponents(string: "\(Self.apiBase)/manga/\(mediaID)")!
        components.queryItems = [URLQueryItem(name: "fields", value: Self.detailFields)]
        return authorized(components.url!)
    }

    /// J2K's `findListItem`.
    func listEntryRequest(mediaID: Int64) -> URLRequest {
        var components = URLComponents(string: "\(Self.apiBase)/manga/\(mediaID)")!
        components.queryItems = [
            URLQueryItem(name: "fields", value: "num_chapters,my_list_status{start_date,finish_date}"),
        ]
        return authorized(components.url!)
    }

    /// J2K's `updateItem`: an empty date clears it on MAL.
    func updateRequest(_ track: TrackRecord) -> URLRequest {
        let status = MALStatus(rawValue: track.status) ?? .reading
        var request = Self.formRequest(listStatusURL(track.mediaID), method: "PUT", fields: [
            ("status", status.apiName),
            ("is_rereading", status == .rereading ? "true" : "false"),
            ("score", String(Int(track.score))),
            ("num_chapters_read", String(Int(track.lastChapterRead))),
            ("start_date", Self.isoDate(fromMillis: track.startDate)),
            ("finish_date", Self.isoDate(fromMillis: track.finishDate)),
        ])
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    func removeRequest(mediaID: Int64) -> URLRequest {
        var request = authorized(listStatusURL(mediaID))
        request.httpMethod = "DELETE"
        return request
    }

    // MARK: Calls

    /// The logged-in user's name.
    func currentUser() async throws -> String {
        try await Self.parseUserName(send(currentUserRequest(), step: "Loading your MyAnimeList profile"))
    }

    /// Searches MAL; `id:123` looks up one manga, as J2K. Novels are left out.
    func search(_ query: String) async throws -> [TrackerMedia] {
        if query.hasPrefix("id:"), let id = Int64(query.dropFirst(3)) {
            return try await [Self.parseManga(send(detailsRequest(mediaID: id)))]
        }
        return try await Self.parseSearch(send(searchRequest(query)))
    }

    /// The manga's total chapters and the user's list entry, if any.
    func listEntry(mediaID: Int64) async throws -> MALListEntry {
        try await Self.parseListEntry(send(listEntryRequest(mediaID: mediaID)))
    }

    /// Adds or updates the list entry; returns what MAL saved.
    func update(_ track: TrackRecord) async throws -> MALListStatus {
        try await JSONDecoder().decode(MALListStatus.self, from: send(updateRequest(track)))
    }

    func remove(mediaID: Int64) async throws {
        _ = try await send(removeRequest(mediaID: mediaID))
    }

    // MARK: Parsing

    static func parseUserName(_ data: Data) throws -> String {
        struct User: Decodable {
            let name: String
        }
        return try JSONDecoder().decode(User.self, from: data).name
    }

    static func parseSearch(_ data: Data) throws -> [TrackerMedia] {
        try JSONDecoder().decode(MALSearchPage.self, from: data).data
            .map(\.node)
            .filter { !($0.mediaType ?? "").contains("novel") }
            .map(\.media)
    }

    static func parseManga(_ data: Data) throws -> TrackerMedia {
        try JSONDecoder().decode(MALManga.self, from: data).media
    }

    static func parseListEntry(_ data: Data) throws -> MALListEntry {
        try JSONDecoder().decode(MALListEntry.self, from: data)
    }

    // MARK: Helpers

    static func millis(fromISODate string: String?) -> Millis {
        guard let string, let date = isoFormatter.date(from: string) else { return 0 }
        return Millis(date.timeIntervalSince1970 * 1000)
    }

    /// J2K's `convertToIsoDate`: empty for an unset date.
    static func isoDate(fromMillis millis: Millis) -> String {
        guard millis > 0 else { return "" }
        return isoFormatter.string(from: Date(timeIntervalSince1970: Double(millis) / 1000))
    }

    static var isoFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    func listStatusURL(_ mediaID: Int64) -> URL {
        URL(string: "\(Self.apiBase)/manga/\(mediaID)/my_list_status")!
    }

    func authorized(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    static func formRequest(_ url: URL, method: String, fields: [(String, String)]) -> URLRequest {
        var request = TrackerHTTP.formRequest(url, method: method, fields: fields)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    func send(_ request: URLRequest, step: String = "Talking to MyAnimeList") async throws -> Data {
        let (data, response) = try await TrackerHTTP.data(
            for: request,
            step: step,
            session: session,
            retries: request.httpMethod == "GET" || request.httpMethod == nil ? 1 : 0
        )
        try Self.check(response, data: data)
        return data
    }

    /// Throws `Unauthorized` on 401, and MAL's message on other failures.
    static func check(_ response: URLResponse, data: Data) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 {
            throw Unauthorized()
        }
        if code == 429, let http = response as? HTTPURLResponse {
            throw TrackerError.rateLimited(.myAnimeList, retryAfter: TrackerHTTP.retryAfter(http))
        }
        guard (200 ..< 300).contains(code) else {
            let failure = try? JSONDecoder().decode(MALFailure.self, from: data)
            let detail = [failure?.error, failure?.message].compactMap(\.self).filter { !$0.isEmpty }
            throw TrackerError.api(
                "MyAnimeList returned HTTP \(code)" + (detail.isEmpty ? "" : ": " + detail.joined(separator: " – "))
            )
        }
    }
}

/// A manga's chapter count and the user's list entry on it (J2K's `findListItem`).
struct MALListEntry: Decodable {
    let totalChapters: Int
    let title: String
    let entry: MALListStatus?

    private enum CodingKeys: String, CodingKey {
        case title
        case totalChapters = "num_chapters"
        case entry = "my_list_status"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        totalChapters = try container.decodeIfPresent(Int.self, forKey: .totalChapters) ?? 0
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        entry = try container.decodeIfPresent(MALListStatus.self, forKey: .entry)
    }
}

private struct MALSearchPage: Decodable {
    struct Item: Decodable {
        let node: MALManga
    }

    let data: [Item]
}

private struct MALFailure: Decodable {
    let error: String?
    let message: String?
}

/// A manga as MAL's API sends it.
private struct MALManga: Decodable {
    struct Picture: Decodable {
        let large: String?
        let medium: String?
    }

    let id: Int64
    let title: String
    let synopsis: String?
    let numChapters: Int?
    let mainPicture: Picture?
    let status: String?
    let mediaType: String?
    let alternativeTitles: AlternativeTitles?
    let startDate: String?

    struct AlternativeTitles: Decodable {
        let synonyms: [String]?
        let en: String?
        let ja: String?
    }

    enum CodingKeys: String, CodingKey {
        case id, title, synopsis, status
        case numChapters = "num_chapters"
        case mainPicture = "main_picture"
        case mediaType = "media_type"
        case alternativeTitles = "alternative_titles"
        case startDate = "start_date"
    }

    var media: TrackerMedia {
        TrackerMedia(
            tracker: .myAnimeList,
            id: id,
            title: title,
            cover: mainPicture?.large ?? mainPicture?.medium,
            format: mediaType.map { $0.replacingOccurrences(of: "_", with: " ").capitalized },
            status: status.map { $0.replacingOccurrences(of: "_", with: " ").capitalized },
            chapters: numChapters.flatMap { $0 > 0 ? $0 : nil },
            summary: synopsis,
            url: "https://myanimelist.net/manga/\(id)",
            year: startDate.flatMap { Int($0.prefix(4)) },
            altTitles: ([alternativeTitles?.en, alternativeTitles?.ja].compactMap(\.self)
                + (alternativeTitles?.synonyms ?? [])).filter { !$0.isEmpty && $0 != title }
        )
    }
}
