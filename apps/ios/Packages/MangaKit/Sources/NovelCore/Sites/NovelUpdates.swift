import Foundation
import SwiftSoup

/// What novelupdates.com's pages and ajax answers say, read defensively (the site has no api and changes its markup):
/// a part that is missing gives nil or an empty list, never a crash, and the caller turns that into a message.
/// Port of Android's `NovelUpdatesPages`; the page selectors and the notes convention ("total chapters read: N")
/// follow the open-source Tsundoku app (Apache-2.0, https://github.com/tsundoku-otaku/tsundoku).
public enum NovelUpdatesPages {
    public static let base = "https://www.novelupdates.com"
    public static let loginURL = "\(base)/login"
    /// Cloudflare ties its clearance to the browser's identity: the web view and the requests use the same one.
    public static let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:141.0) Gecko/20100101 Firefox/141.0"

    /// The cookie WordPress sets once the user is logged in.
    public static func isLoggedInCookie(_ cookies: String?) -> Bool {
        cookies?.contains("wordpress_logged_in") == true
    }

    /// The reading lists every account has: 0 Reading, 1 Completed, 2 Plan to Read, 3 On Hold, 4 Dropped.
    public static func status(ofList id: Int) -> Int {
        switch id {
        case 1: 2
        case 2: 5
        case 3: 3
        case 4: 4
        default: 1 // reading, and a list the user made
        }
    }

    public static func list(ofStatus status: Int) -> Int {
        switch NovelSites.status(status) {
        case 1, 6: 0
        case 2: 1
        case 5: 2
        case 3: 3
        default: 4
        }
    }

    public struct Hit: Equatable, Sendable {
        public var id: Int64
        public var title: String
        public var url: String
        public var cover: String?
    }

    /// The series-finder results; a result without a numeric id is left out (nothing can be sent for it).
    public static func parseSearch(_ html: String) -> [Hit] {
        guard let doc = try? SwiftSoup.parse(html, base),
              let boxes = try? doc.select("div.search_main_box_nu") else { return [] }
        return boxes.array().compactMap { box in
            guard let link = try? box.select("div.search_title a").first(),
                  let sidBox = try? box.select("span[id^=sid]").first(), case let sid = sidBox.id(),
                  let digits = SiteText.first("sid(\\d+)", in: sid)?[1], let id = Int64(digits),
                  let title = try? link.text().trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty else { return nil }
            let absolute = (try? link.absUrl("href")) ?? ""
            let url = absolute.isEmpty ? ((try? link.attr("href")) ?? "") : absolute
            let image = try? box.select("div.search_img_nu img").first()
            let src = (image.flatMap { try? $0.absUrl("src") }) ?? ""
            return Hit(id: id, title: title, url: url, cover: src.isEmpty ? nil : src)
        }
    }

    /// Whether the page is a search result page at all, as opposed to a challenge or a changed layout.
    public static func looksLikeSearch(_ html: String) -> Bool {
        html.contains("search_main_box_nu") || html.contains("series-finder") || html.contains("search_results")
    }

    /// The numeric post id of a series page: the shortlink, the activity-stats link or the hidden input.
    public static func parseSeriesID(_ html: String) -> Int64? {
        guard let doc = try? SwiftSoup.parse(html, base) else { return nil }
        if let href = try? doc.select("link[rel=shortlink]").attr("href"),
           let digits = SiteText.first("[?&]p=(\\d+)", in: href)?[1], let id = Int64(digits) {
            return id
        }
        if let href = try? doc.select("a[href*=activity-stats]").attr("href"),
           let digits = SiteText.first("seriesid=(\\d+)", in: href)?[1], let id = Int64(digits) {
            return id
        }
        return (try? doc.select("input#mypostid").attr("value")).flatMap { Int64($0) }
    }

    /// What a series page says about the user's list.
    public enum Listing: Equatable, Sendable {
        /// The page has no list control: logged out, or a layout this app doesn't know.
        case unknown
        case notListed
        case on(Int)
    }

    public static func parseListing(_ html: String) -> Listing {
        guard let doc = try? SwiftSoup.parse(html, base), let box = try? doc.select("div.sticon").first() else {
            return .unknown
        }
        if (try? box.select("img[src*=addme.png]").first()) != nil {
            return .notListed
        }
        let href = (try? box.select("span.sttitle a").first()?.attr("href")) ?? ""
        if let digits = SiteText.first("list=(\\d+)", in: href ?? "")?[1], let id = Int(digits) {
            return .on(id)
        }
        return .unknown
    }

    /// The user's notes and tags of a series' reading-list entry, as the site keeps them.
    public struct Notes: Equatable, Sendable {
        public var notes: String
        public var tags: String
    }

    /// Reads the `wi_notestagsfic` answer: a JSON object that WordPress follows with a stray `0`. Nil when the answer
    /// isn't that (the caller must not write then, or it would replace the user's notes).
    public static func parseNotes(_ body: String) -> Notes? {
        guard let start = body.firstIndex(of: "{"), let end = body.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(body[start ... end].utf8)) as? [String: Any]
        else { return nil }
        if object["notes"] == nil, object["tags"] == nil {
            return nil
        }
        return Notes(notes: object["notes"] as? String ?? "", tags: object["tags"] as? String ?? "")
    }

    private static let progressPattern = "total\\s+chapters\\s+read:\\s*(\\d+)"

    /// The chapters read the notes record, 0 when they don't.
    public static func progress(ofNotes notes: String) -> Int {
        SiteText.first(progressPattern, in: notes, options: .caseInsensitive).flatMap { Int($0[1]) } ?? 0
    }

    /// The notes with the chapter count set to `chapters`; every other word, line and tag stays as it is.
    public static func withProgress(_ notes: String, chapters: Int) -> String {
        let line = "total chapters read: \(chapters)"
        if let regex = try? NSRegularExpression(pattern: progressPattern, options: .caseInsensitive),
           regex.firstMatch(in: notes, range: NSRange(notes.startIndex..., in: notes)) != nil {
            return regex.stringByReplacingMatches(
                in: notes, range: NSRange(notes.startIndex..., in: notes),
                withTemplate: NSRegularExpression.escapedTemplate(for: line)
            )
        }
        if notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return line
        }
        let separator = notes.range(of: "<br", options: .caseInsensitive) != nil ? "<br/>" : "\n"
        return notes + separator + line
    }

    /// A Cloudflare challenge or block, which no login of ours can answer.
    public static func isChallenge(code: Int, body: String) -> Bool {
        code == 403 || code == 503 || body.contains("<title>Just a moment...</title>")
    }
}

/// Novel Updates as a tracker: only reads and writes what the user asks for (search, bind, a chapter read); never
/// lists or refreshes the whole library. The reading list is the status; chapters read live in the entry's notes as
/// `total chapters read: N`; there is no score and no date on the site.
public actor NovelUpdatesAPI {
    public static let name = "Novel Updates"
    private static let ajax = "\(NovelUpdatesPages.base)/wp-admin/admin-ajax.php"

    private let session: any NovelWebSession
    private let transport: NovelWebTransport
    private let gate: NovelRequestGate
    /// The list each series was last moved to in this run, so a chapter read doesn't move it again.
    private var movedTo: [Int64: Int] = [:]

    public init(
        session: any NovelWebSession,
        transport: @escaping NovelWebTransport,
        gate: NovelRequestGate = .init()
    ) {
        self.session = session
        self.transport = transport
        self.gate = gate
    }

    private func needsLogin() -> NovelSiteError {
        .needsLogin(Self.name)
    }

    private func send(_ url: String, form: [(String, String)]? = nil) async throws -> NovelWebReply {
        guard let cookies = session.secret(), let target = URL(string: url) else { throw needsLogin() }
        var request = URLRequest(url: target)
        request.setValue(cookies, forHTTPHeaderField: "Cookie")
        request.setValue(NovelUpdatesPages.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("\(NovelUpdatesPages.base)/", forHTTPHeaderField: "Referer")
        request.setValue("en-US,en;q=0.7", forHTTPHeaderField: "Accept-Language")
        if let form {
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = SiteText.formEncode(form)
        }
        let sender = transport
        let built = request
        let reply = try await gate.run { try await sender(built) }
        if NovelUpdatesPages.isChallenge(code: reply.code, body: reply.body) {
            throw needsLogin()
        }
        guard (200 ... 299).contains(reply.code) else { throw NovelSiteError.http(reply.code) }
        return reply
    }

    public func search(_ query: String) async throws -> [NovelSiteHit] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        var parts = URLComponents(string: "\(NovelUpdatesPages.base)/series-finder/")
        parts?.queryItems = [
            .init(name: "sf", value: "1"), .init(name: "sh", value: text),
            .init(name: "sort", value: "sdate"), .init(name: "order", value: "desc"),
        ]
        guard let url = parts?.url?.absoluteString else { return [] }
        let body = try await send(url).body
        let hits = NovelUpdatesPages.parseSearch(body)
        if hits.isEmpty, !NovelUpdatesPages.looksLikeSearch(body) {
            throw NovelSiteError.message("Novel Updates answered with a page this app can't read. Try again later.")
        }
        return hits.map {
            NovelSiteHit(remoteID: $0.id, title: $0.title, altTitles: [], cover: $0.cover, url: $0.url)
        }
    }

    private func notes(_ id: Int64) async throws -> NovelUpdatesPages.Notes {
        let body = try await send(Self.ajax, form: [("action", "wi_notestagsfic"), ("strSID", String(id))]).body
        guard let notes = NovelUpdatesPages.parseNotes(body) else {
            throw NovelSiteError.message("Novel Updates didn't return your notes in a form this app can read.")
        }
        return notes
    }

    public func entry(remoteID: Int64) async throws -> NovelSiteEntry? {
        let html = try await send("\(NovelUpdatesPages.base)/series/?p=\(remoteID)").body
        let listID: Int
        switch NovelUpdatesPages.parseListing(html) {
        case .notListed: return nil
        case .unknown: throw needsLogin()
        case let .on(id): listID = id
        }
        movedTo[remoteID] = listID
        let current = try await notes(remoteID)
        let progress = NovelUpdatesPages.progress(ofNotes: current.notes)
        return NovelSiteEntry(
            remoteID: remoteID, status: NovelUpdatesPages.status(ofList: listID), progress: progress, score: 0,
            remoteURL: "\(NovelUpdatesPages.base)/?p=\(remoteID)"
        )
    }

    public func save(_ track: NovelSiteTrack) async throws {
        let id = track.remoteID
        let list = NovelUpdatesPages.list(ofStatus: track.status)
        if movedTo[id] != list {
            _ = try await send("\(NovelUpdatesPages.base)/updatelist.php?sid=\(id)&lid=\(list)&act=move")
            movedTo[id] = list
        }
        let chapters = Int(track.lastChapterRead)
        if chapters >= 1 {
            let current = try await notes(id)
            if NovelUpdatesPages.progress(ofNotes: current.notes) != chapters {
                _ = try await send(Self.ajax, form: [
                    ("action", "wi_rlnotes"), ("strSID", String(id)),
                    ("strNotes", NovelUpdatesPages.withProgress(current.notes, chapters: chapters)),
                    ("strTags", current.tags),
                ])
            }
        }
    }
}
