import Foundation

/// NovelList keeps its session in a cookie named `novellist` (or `novellist.0`, `novellist.1`, ... when it is too
/// long for one cookie): `base64-` and the base64 of a JSON session whose `access_token` is the JWT the api wants.
/// Port of Android's `NovelListAuth`; the cookie formats follow the open-source Tsundoku app (Apache-2.0).
public enum NovelListAuth {
    /// The JWT in a cookie header (`a=b; novellist.0=...`), or nil when there is no NovelList session in it.
    public static func tokenFromCookies(_ header: String?) -> String? {
        guard let header, !header.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let whole = SiteText.first("(?:^|;\\s*)novellist=([^;]*)", in: header)?[1]
        var joined = whole.flatMap { $0.isEmpty ? nil : $0 }
        if joined == nil {
            let chunks = SiteText.all("(?:^|;\\s*)novellist\\.(\\d+)=([^;]*)", in: header)
                .compactMap { match in Int(match[1]).map { ($0, match[2]) } }
                .sorted { $0.0 < $1.0 }
            let text = chunks.map(\.1).joined()
            joined = text.isEmpty ? nil : text
        }
        return joined.flatMap(tokenFromSession)
    }

    /// The JWT in one cookie value: the session JSON or a bare token (with or without `Bearer `).
    public static func tokenFromSession(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        let raw = trimmed.contains("%") ? (trimmed.removingPercentEncoding ?? trimmed) : trimmed
        guard !raw.isEmpty else { return nil }
        if let blob = SiteText.first("base64-([A-Za-z0-9+/=_-]+)", in: raw)?[1], let json = decode(blob),
           let token = SiteText.first("\"access_token\"\\s*:\\s*\"([^\"]+)\"", in: json)?[1] {
            return token
        }
        if let token = SiteText.first("\"access_token\"\\s*:\\s*\"([^\"]+)\"", in: raw)?[1] {
            return token
        }
        return SiteText.first("eyJ[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+", in: raw)?[0]
    }

    /// Decodes base64 or base64url, tolerating a cut-off end: the access token is at the start of the session, so a
    /// first chunk alone decodes far enough to hold it.
    static func decode(_ blob: String) -> String? {
        var clean = blob.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while clean.hasSuffix("=") {
            clean.removeLast()
        }
        // One character over a whole group can't be decoded; two or three are the end of the data
        if clean.count % 4 == 1 {
            clean.removeLast()
        }
        clean += String(repeating: "=", count: (4 - clean.count % 4) % 4)
        // swiftlint:disable:next optional_data_string_conversion
        return Data(base64Encoded: clean).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The token's `exp` in epoch seconds, or nil when it can't be read.
    public static func expiresAt(_ token: String) -> Int64? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count > 1, let json = decode(String(parts[1])) else { return nil }
        return SiteText.first("\"exp\"\\s*:\\s*(\\d+)", in: json).flatMap { Int64($0[1]) }
    }

    /// Expired, or about to be (a minute's margin). A token whose end can't be read counts as valid.
    public static func isExpired(_ token: String, now: Int64 = Int64(Date().timeIntervalSince1970)) -> Bool {
        expiresAt(token).map { $0 <= now + 60 } ?? false
    }
}

/// NovelList's answers and bodies; port of Android's `NovelListPages`.
public enum NovelListPages {
    public static let site = "https://www.novellist.co"
    public static let loginURL = "\(site)/login"
    public static let api = "https://novellist-be-960019704910.asia-east1.run.app"

    public struct Hit: Equatable, Sendable {
        public var remoteID: Int64
        public var uuid: String
        public var title: String
        public var altTitles: [String]
        public var cover: String?
        public var url: String
    }

    public struct Entry: Equatable, Sendable {
        public var status: Int
        public var chapters: Int
        public var rating: Int
    }

    /// A stable positive number from a uuid: its first 60 bits (a non-hex id falls back to Java's string hash, as
    /// Android does).
    public static func remoteID(ofUUID uuid: String) -> Int64 {
        let hex = String(uuid.filter { $0.isLetter || $0.isNumber }.prefix(15))
        if let value = Int64(hex, radix: 16) {
            return value
        }
        var hash: Int32 = 0
        for unit in uuid.utf16 {
            hash = hash &* 31 &+ Int32(unit)
        }
        return Int64(hash) & 0x7FFF_FFFF
    }

    /// The uuid after `#` in a track's url.
    public static func uuid(ofURL url: String) -> String? {
        guard let hash = url.firstIndex(of: "#") else { return nil }
        let text = String(url[url.index(after: hash)...])
        return text.trimmingCharacters(in: .whitespaces).isEmpty ? nil : text
    }

    private static func text(_ object: [String: Any], _ key: String) -> String? {
        (object[key] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    }

    /// The results of `/api/novels/filter`: an array, or an object holding one; a result without an id is dropped.
    public static func parseSearch(_ body: String) -> [Hit] {
        guard let root = try? JSONSerialization.jsonObject(with: Data(body.utf8), options: [.fragmentsAllowed])
        else { return [] }
        let array: [Any]
        if let list = root as? [Any] {
            array = list
        } else if let object = root as? [String: Any],
                  let list = ["novels", "results", "data", "items"].lazy.compactMap({ object[$0] as? [Any] }).first {
            array = list
        } else {
            return []
        }
        return array.compactMap { element in
            guard let object = element as? [String: Any], let uuid = text(object, "id") else { return nil }
            let titles = ["english_title", "raw_title", "title"].compactMap { text(object, $0) }
            guard let title = titles.first else { return nil }
            let slug = text(object, "slug") ?? uuid
            return Hit(
                remoteID: remoteID(ofUUID: uuid), uuid: uuid, title: title, altTitles: Array(titles.dropFirst()),
                cover: text(object, "cover_image_link") ?? text(object, "image_url"),
                url: "\(site)/novels/\(slug)#\(uuid)"
            )
        }
    }

    public static func status(ofAPI status: String?) -> Int {
        switch status?.uppercased() {
        case "COMPLETED": 2
        case "PLANNED", "PLAN_TO_READ": 5
        case "DROPPED": 4
        case "ON_HOLD", "PAUSED": 3
        default: 1 // IN_PROGRESS, READING and anything else
        }
    }

    /// NovelList has no On hold that is known to be accepted: it is kept as Planned.
    public static func apiStatus(_ status: Int) -> String {
        switch NovelSites.status(status) {
        case 2: "COMPLETED"
        case 5, 3: "PLANNED"
        case 4: "DROPPED"
        default: "IN_PROGRESS"
        }
    }

    /// The user's entry: nil when the answer has no status (the novel isn't on their list) or isn't an object.
    public static func parseEntry(_ body: String) -> Entry? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any],
              let status = text(object, "status") else { return nil }
        func number(_ key: String) -> Int {
            if let value = object[key] as? NSNumber {
                return value.intValue
            }
            return (object[key] as? String).flatMap(Double.init).map { Int($0) } ?? 0
        }
        return Entry(
            status: Self.status(ofAPI: status), chapters: max(0, number("chapter_count")),
            rating: min(max(0, number("rating")), 10)
        )
    }

    /// The PUT body; the rating is left out below 1, which the api answers with a 422.
    public static func updateBody(status: Int, chapters: Int, rating: Int) -> [String: Any] {
        var body: [String: Any] = ["status": apiStatus(status), "chapter_count": max(0, chapters)]
        if rating >= 1 {
            body["rating"] = min(rating, 10)
        }
        return body
    }
}

/// Remembers the uuid behind a track's numeric remote id (the track row's url carries it too).
public protocol NovelListIDs: Sendable {
    func uuid(forRemoteID id: Int64) -> String?
    func remember(_ uuid: String, forRemoteID id: Int64)
}

/// NovelList as a tracker: its web app's own api with the JWT the login page leaves in the `novellist` cookie. Reads
/// and writes the user's reading-list entry of one novel (status, chapters, rating 1-10) only when the user binds or
/// reads a chapter; never lists or refreshes the library.
public actor NovelListAPI {
    public static let name = "NovelList"

    private let session: any NovelWebSession
    private let transport: NovelWebTransport
    private let ids: any NovelListIDs
    /// The web view's cookies for novellist.co, to pick up a renewed session without a new login.
    private let cookies: @Sendable () async -> String?
    private let gate: NovelRequestGate

    public init(
        session: any NovelWebSession, transport: @escaping NovelWebTransport, ids: any NovelListIDs,
        cookies: @escaping @Sendable () async -> String? = { nil }, gate: NovelRequestGate = .init()
    ) {
        self.session = session
        self.transport = transport
        self.ids = ids
        self.cookies = cookies
        self.gate = gate
    }

    private func needsLogin() -> NovelSiteError {
        .needsLogin(Self.name)
    }

    /// The token to send: the stored one, or a newer one from the web view's cookies when it has run out.
    private func token() async throws -> String {
        guard let stored = session.secret() else { throw needsLogin() }
        if !NovelListAuth.isExpired(stored) {
            return stored
        }
        guard let fresh = await renewed(stored) else { throw needsLogin() }
        return fresh
    }

    private func renewed(_ old: String) async -> String? {
        guard let fresh = await NovelListAuth.tokenFromCookies(cookies()), fresh != old,
              !NovelListAuth.isExpired(fresh) else { return nil }
        session.save(fresh)
        return fresh
    }

    private func request(_ path: String, token: String?, method: String, body: [String: Any]? = nil) throws
        -> URLRequest {
        guard let url = URL(string: NovelListPages.api + path) else { throw NovelSiteError.message("Bad address.") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(NovelListPages.site, forHTTPHeaderField: "Origin")
        request.setValue("\(NovelListPages.site)/", forHTTPHeaderField: "Referer")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        return request
    }

    private func send(_ request: URLRequest) async throws -> NovelWebReply {
        let sender = transport
        return try await gate.run { try await sender(request) }
    }

    /// One call with the login; a refused token is renewed from the cookies once, else the user logs in again.
    private func authed(_ path: String, method: String, body: [String: Any]? = nil) async throws -> NovelWebReply {
        var token = try await token()
        var reply = try await send(request(path, token: token, method: method, body: body))
        if reply.code == 401 || reply.code == 403 {
            guard let fresh = await renewed(token) else { throw needsLogin() }
            token = fresh
            reply = try await send(request(path, token: token, method: method, body: body))
            if reply.code == 401 || reply.code == 403 {
                throw needsLogin()
            }
        }
        return reply
    }

    public func search(_ query: String) async throws -> [NovelSiteHit] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let body: [String: Any] = [
            "page": 1, "sort_order": "MOST_TRENDING", "title_search_query": text, "language": "UNKNOWN",
            "label_ids": [String](), "excluded_label_ids": [String](),
        ]
        let reply = try await send(request("/api/novels/filter", token: nil, method: "POST", body: body))
        guard (200 ... 299).contains(reply.code) else { throw NovelSiteError.http(reply.code) }
        return NovelListPages.parseSearch(reply.body).map { hit in
            ids.remember(hit.uuid, forRemoteID: hit.remoteID)
            return NovelSiteHit(
                remoteID: hit.remoteID, title: hit.title, altTitles: hit.altTitles, cover: hit.cover, url: hit.url
            )
        }
    }

    public func entry(remoteID: Int64) async throws -> NovelSiteEntry? {
        guard let uuid = ids.uuid(forRemoteID: remoteID) else { return nil }
        let reply = try await authed("/api/users/current/reading-list/\(uuid)", method: "GET")
        if reply.code == 404 {
            return nil
        }
        guard (200 ... 299).contains(reply.code) else { throw NovelSiteError.http(reply.code) }
        guard let entry = NovelListPages.parseEntry(reply.body) else {
            throw NovelSiteError.message("NovelList answered in a form this app can't read.")
        }
        return NovelSiteEntry(
            remoteID: remoteID, status: entry.status, progress: entry.chapters, score: Double(entry.rating),
            remoteURL: ""
        )
    }

    public func save(_ track: NovelSiteTrack) async throws {
        guard let uuid = NovelListPages.uuid(ofURL: track.remoteURL) ?? ids.uuid(forRemoteID: track.remoteID) else {
            throw NovelSiteError.message("NovelList: pick this novel again to link it.")
        }
        ids.remember(uuid, forRemoteID: track.remoteID)
        let body = NovelListPages.updateBody(
            status: track.status, chapters: Int(track.lastChapterRead), rating: Int(track.score)
        )
        let reply = try await authed("/api/users/current/reading-list/\(uuid)", method: "PUT", body: body)
        if reply.code == 422 {
            throw NovelSiteError.message("NovelList didn't accept this update (status \(reply.code)).")
        }
        guard (200 ... 299).contains(reply.code) else { throw NovelSiteError.http(reply.code) }
    }
}
