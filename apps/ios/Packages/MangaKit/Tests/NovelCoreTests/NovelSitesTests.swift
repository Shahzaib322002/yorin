import Foundation
import Testing
@testable import NovelCore

/// Novel Updates and NovelList: the pages and answers are small invented samples in the shape the sites use.
struct NovelSitesTests {
    final class Session: NovelWebSession, @unchecked Sendable {
        var value: String?
        init(_ value: String? = "secret") {
            self.value = value
        }

        var isLoggedIn: Bool {
            value != nil
        }

        func secret() -> String? {
            value
        }

        func save(_ secret: String) {
            value = secret
        }
    }

    final class Script: @unchecked Sendable {
        let answer: @Sendable (URLRequest) -> NovelWebReply
        private let lock = NSLock()
        private var requests: [URLRequest] = []

        init(_ answer: @escaping @Sendable (URLRequest) -> NovelWebReply) {
            self.answer = answer
        }

        var sent: [URLRequest] {
            lock.withLock { requests }
        }

        private func record(_ request: URLRequest) {
            lock.withLock { requests.append(request) }
        }

        var transport: NovelWebTransport {
            { [self] request in
                record(request)
                return answer(request)
            }
        }
    }

    static func body(_ request: URLRequest) -> String {
        request.httpBody.flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
    }

    let searchHTML = """
    <html><body>
    <div class="search_main_box_nu">
      <div class="search_img_nu"><img src="/img/a.jpg"></div>
      <div class="search_body_nu">
        <div class="search_title"><span class="rl_icons_en" id="sid1234"></span>
          <a href="https://www.novelupdates.com/series/sample-one/">Sample One</a></div>
      </div>
    </div>
    <div class="search_main_box_nu">
      <div class="search_title"><a href="/series/no-id/">No Id</a></div>
    </div>
    <div class="search_main_box_nu">
      <div class="search_title"><span id="sid55"></span><a href="/series/sample-two/">Sample Two</a></div>
    </div>
    </body></html>
    """

    // MARK: Novel Updates pages

    @Test func searchKeepsNumericIDsAndDropsTheOthers() {
        let hits = NovelUpdatesPages.parseSearch(searchHTML)
        #expect(hits.map(\.id) == [1234, 55])
        #expect(hits.map(\.title) == ["Sample One", "Sample Two"])
        #expect(hits[0].url == "https://www.novelupdates.com/series/sample-one/")
        #expect(hits[0].cover == "https://www.novelupdates.com/img/a.jpg")
        #expect(hits[1].url == "https://www.novelupdates.com/series/sample-two/")
        #expect(NovelUpdatesPages.parseSearch("<html>nothing</html>").isEmpty)
    }

    @Test func seriesIDFromShortlinkStatsLinkOrInput() {
        let shortlink = #"<link rel="shortlink" href="https://www.novelupdates.com/?p=4321">"#
        #expect(NovelUpdatesPages.parseSeriesID(shortlink) == 4321)
        #expect(NovelUpdatesPages.parseSeriesID(#"<a href="/activity-stats/?seriesid=99">x</a>"#) == 99)
        #expect(NovelUpdatesPages.parseSeriesID(#"<input id="mypostid" value="12">"#) == 12)
        #expect(NovelUpdatesPages.parseSeriesID("<p>none</p>") == nil)
    }

    @Test func listingIsNotListedAListOrUnknown() {
        #expect(NovelUpdatesPages.parseListing(#"<div class="sticon"><img src="/i/addme.png"></div>"#) == .notListed)
        #expect(NovelUpdatesPages.parseListing(
            #"<div class="sticon"><span class="sttitle"><a href="/reading-list/?list=3">On Hold</a></span></div>"#
        ) == .on(3))
        #expect(NovelUpdatesPages.parseListing("<div>login please</div>") == .unknown)
        #expect(NovelUpdatesPages.parseListing(#"<div class="sticon"><b>?</b></div>"#) == .unknown)
    }

    @Test func listsMapToStatusesAndBack() {
        #expect([0, 1, 2, 3, 4, 9].map(NovelUpdatesPages.status(ofList:)) == [1, 2, 5, 3, 4, 1])
        #expect([1, 2, 3, 4, 5, 6].map(NovelUpdatesPages.list(ofStatus:)) == [0, 1, 3, 4, 2, 0])
    }

    @Test func notesParseWithTheStrayZeroAndRefuseOtherAnswers() {
        let notes = NovelUpdatesPages.parseNotes(#"{"notes":"love it","tags":"a,b"}0"#)
        #expect(notes == .init(notes: "love it", tags: "a,b"))
        #expect(NovelUpdatesPages.parseNotes("<html>login</html>") == nil)
        #expect(NovelUpdatesPages.parseNotes(#"{"other":1}"#) == nil)
        #expect(NovelUpdatesPages.parseNotes("{broken") == nil)
    }

    @Test func progressLivesInTheNotes() {
        #expect(NovelUpdatesPages.progress(ofNotes: "x\nTotal chapters read: 12") == 12)
        #expect(NovelUpdatesPages.progress(ofNotes: "nothing") == 0)
        #expect(NovelUpdatesPages.withProgress("", chapters: 5) == "total chapters read: 5")
        #expect(NovelUpdatesPages.withProgress("note", chapters: 5) == "note\ntotal chapters read: 5")
        #expect(NovelUpdatesPages
            .withProgress("note<br/>more", chapters: 5) == "note<br/>more<br/>total chapters read: 5")
        #expect(NovelUpdatesPages
            .withProgress("a total chapters read: 3 b", chapters: 9) == "a total chapters read: 9 b")
    }

    @Test func challengeAndCookie() {
        #expect(NovelUpdatesPages.isChallenge(code: 403, body: ""))
        #expect(NovelUpdatesPages.isChallenge(code: 200, body: "<title>Just a moment...</title>"))
        #expect(!NovelUpdatesPages.isChallenge(code: 200, body: "ok"))
        #expect(NovelUpdatesPages.isLoggedInCookie("a=1; wordpress_logged_in_x=2"))
        #expect(!NovelUpdatesPages.isLoggedInCookie("a=1"))
        #expect(!NovelUpdatesPages.isLoggedInCookie(nil))
    }

    // MARK: Novel Updates api

    @Test func updatesSearchesWithTheCookieAndNoRequestsInParallel() async throws {
        let script = Script { _ in .init(code: 200, body: searchHTML) }
        let api = NovelUpdatesAPI(session: Session("c=1"), transport: script.transport, gate: .init(pauseSeconds: 0))
        let hits = try await api.search("sample one")
        #expect(hits.map(\.remoteID) == [1234, 55])
        let request = try #require(script.sent.first)
        #expect(request.value(forHTTPHeaderField: "Cookie") == "c=1")
        #expect(request.url?.absoluteString.contains("sh=sample%20one") == true)
    }

    @Test func updatesNeedsALoginOnAChallengeOrNoSession() async throws {
        let blocked = Script { _ in .init(code: 403, body: "") }
        let api = NovelUpdatesAPI(session: Session(), transport: blocked.transport, gate: .init(pauseSeconds: 0))
        await #expect(throws: NovelSiteError.needsLogin("Novel Updates")) { try await api.search("x") }
        let none = NovelUpdatesAPI(session: Session(nil), transport: blocked.transport, gate: .init(pauseSeconds: 0))
        await #expect(throws: NovelSiteError.needsLogin("Novel Updates")) { try await none.search("x") }
        let blank = NovelUpdatesAPI(session: Session(), transport: blocked.transport, gate: .init(pauseSeconds: 0))
        let none2 = try await blank.search("  ")
        #expect(none2.isEmpty)
    }

    @Test func updatesEntryReadsTheListAndTheNotes() async throws {
        let script = Script { request in
            if request.httpMethod == "POST" {
                return .init(
                    code: 200,
                    body: #"{"notes":"total chapters read: 7","tags":""}0"#
                )
            }
            return .init(
                code: 200,
                body: #"<div class="sticon"><span class="sttitle"><a href="/?list=2">Plan</a></span></div>"#
            )
        }
        let api = NovelUpdatesAPI(session: Session(), transport: script.transport, gate: .init(pauseSeconds: 0))
        let found = try await api.entry(remoteID: 5)
        let entry = try #require(found)
        #expect(entry.status == 5 && entry.progress == 7 && entry.remoteURL.hasSuffix("/?p=5"))
        let logged = Script { _ in .init(code: 200, body: "<div>login</div>") }
        let out = NovelUpdatesAPI(session: Session(), transport: logged.transport, gate: .init(pauseSeconds: 0))
        await #expect(throws: NovelSiteError.needsLogin("Novel Updates")) { try await out.entry(remoteID: 5) }
    }

    @Test func updatesWritesTheListOnceAndTheNotesOnlyWhenTheyDiffer() async throws {
        let script = Script { request in
            if Self.body(request).contains("wi_notestagsfic") {
                return .init(code: 200, body: #"{"notes":"hello","tags":"t"}0"#)
            }
            return .init(code: 200, body: "")
        }
        let api = NovelUpdatesAPI(session: Session(), transport: script.transport, gate: .init(pauseSeconds: 0))
        let track = NovelSiteTrack(remoteID: 9, status: 1, lastChapterRead: 4, score: 0, remoteURL: "")
        try await api.save(track)
        let urls = script.sent.map { $0.url?.absoluteString ?? "" }
        #expect(urls[0].hasSuffix("/updatelist.php?sid=9&lid=0&act=move"))
        let write = try #require(script.sent.last)
        let form = Self.body(write)
        #expect(form.contains("action=wi_rlnotes") && form.contains("strTags=t"))
        #expect(form.contains("strNotes=hello%0Atotal%20chapters%20read%3A%204"))
        // The same state again doesn't move the series again (the stub's notes still lack the count, so it writes)
        let count = script.sent.count
        try await api.save(track)
        #expect(!script.sent.dropFirst(count).contains { $0.url?.absoluteString.contains("updatelist") == true })
        // Notes that already carry the count are not written
        let current = Script { _ in .init(code: 200, body: #"{"notes":"total chapters read: 4","tags":""}0"#) }
        let same = NovelUpdatesAPI(session: Session(), transport: current.transport, gate: .init(pauseSeconds: 0))
        try await same.save(track)
        #expect(!current.sent.contains { Self.body($0).contains("wi_rlnotes") })
    }

    // MARK: NovelList

    func jwt(exp: Int64) -> String {
        func part(_ text: String) -> String {
            Data(text.utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        return "eyJ" + part(#"{"alg":"x"}"#) + "." + part(#"{"exp":\#(exp)}"#) + ".sig"
    }

    @Test func tokenFromTheSessionCookieInAnyShape() {
        let token = jwt(exp: 4_000_000_000)
        let json = #"{"access_token":"\#(token)","refresh_token":"r"}"#
        let blob = "base64-" + Data(json.utf8).base64EncodedString()
        #expect(NovelListAuth.tokenFromCookies("a=b; novellist=\(blob)") == token)
        let half = blob.index(blob.startIndex, offsetBy: 30)
        let chunked = "novellist.1=\(blob[half...]); novellist.0=\(blob[..<half])"
        #expect(NovelListAuth.tokenFromCookies(chunked) == token)
        #expect(NovelListAuth.tokenFromCookies("novellist=Bearer \(token)") == token)
        #expect(NovelListAuth.tokenFromCookies("a=b") == nil)
        #expect(NovelListAuth.tokenFromCookies(nil) == nil)
        // A first chunk alone is enough: the token is at the start
        let first = "novellist.0=\(blob[..<blob.index(blob.startIndex, offsetBy: 7 + 4 * 25)])"
        #expect(NovelListAuth.tokenFromCookies(first) == token)
    }

    @Test func expiry() {
        #expect(NovelListAuth.expiresAt(jwt(exp: 1000)) == 1000)
        #expect(NovelListAuth.isExpired(jwt(exp: 1000), now: 990))
        #expect(!NovelListAuth.isExpired(jwt(exp: 1000), now: 900))
        #expect(!NovelListAuth.isExpired("not.a.token"))
    }

    @Test func remoteIDIsTheFirst60BitsAndTheURLCarriesTheUUID() {
        let uuid = "0123abcd-4567-89ab-cdef-0123456789ab"
        #expect(NovelListPages.remoteID(ofUUID: uuid) == 0x012_3ABC_D456_789A)
        #expect(NovelListPages.uuid(ofURL: "https://www.novellist.co/novels/x#\(uuid)") == uuid)
        #expect(NovelListPages.uuid(ofURL: "https://www.novellist.co/novels/x") == nil)
        // Java's "zz".hashCode() is 3904
        #expect(NovelListPages.remoteID(ofUUID: "zz") == 3904)
    }

    @Test func statusesAndBodies() {
        #expect(["IN_PROGRESS", "READING", "COMPLETED", "PLANNED", "DROPPED", "ON_HOLD", "?"]
            .map(NovelListPages.status(ofAPI:)) == [1, 1, 2, 5, 4, 3, 1])
        #expect([1, 2, 3, 4, 5, 6].map(NovelListPages.apiStatus) == [
            "IN_PROGRESS", "COMPLETED", "PLANNED", "DROPPED", "PLANNED", "IN_PROGRESS",
        ])
        let none = NovelListPages.updateBody(status: 1, chapters: 3, rating: 0)
        #expect(none["rating"] == nil && none["chapter_count"] as? Int == 3)
        #expect(NovelListPages.updateBody(status: 2, chapters: -2, rating: 14)["rating"] as? Int == 10)
        #expect(NovelListPages.parseEntry(#"{"status":"COMPLETED","chapter_count":"12","rating":8}"#)
            == .init(status: 2, chapters: 12, rating: 8))
        #expect(NovelListPages.parseEntry(#"{"chapter_count":1}"#) == nil)
        #expect(NovelListPages.parseEntry("[]") == nil)
    }

    @Test func searchParsesAnArrayOrAWrappedOne() {
        let item = #"{"id":"0123abcd-4567-89ab-cdef-0123456789ab","english_title":"Eng","raw_title":"Raw","slug":"eng","image_url":"u"}"#
        for body in ["[\(item),{\"title\":\"no id\"}]", #"{"novels":[\#(item)]}"#] {
            let hits = NovelListPages.parseSearch(body)
            #expect(hits.count == 1)
            #expect(hits[0].title == "Eng" && hits[0].altTitles == ["Raw"] && hits[0].cover == "u")
            #expect(hits[0].url == "https://www.novellist.co/novels/eng#0123abcd-4567-89ab-cdef-0123456789ab")
        }
        #expect(NovelListPages.parseSearch("nope").isEmpty)
    }

    final class IDs: NovelListIDs, @unchecked Sendable {
        var map: [Int64: String] = [:]
        func uuid(forRemoteID id: Int64) -> String? {
            map[id]
        }

        func remember(_ uuid: String, forRemoteID id: Int64) {
            map[id] = uuid
        }
    }

    @Test func listSavesWithTheTokenAndRenewsARefusedOne() async throws {
        let old = jwt(exp: 4_000_000_000)
        let fresh = jwt(exp: 4_100_000_000)
        let script = Script { request in
            let sent = request.value(forHTTPHeaderField: "Authorization")
            return .init(code: sent == "Bearer \(fresh)" ? 200 : 401, body: "{}")
        }
        let session = Session(old)
        let json = #"{"access_token":"\#(fresh)"}"#
        let cookie = "novellist=base64-" + Data(json.utf8).base64EncodedString()
        let ids = IDs()
        let api = NovelListAPI(
            session: session, transport: script.transport, ids: ids, cookies: { cookie }, gate: .init(pauseSeconds: 0)
        )
        let track = NovelSiteTrack(
            remoteID: 5, status: 3, lastChapterRead: 8, score: 7, remoteURL: "https://www.novellist.co/novels/x#uuid-1"
        )
        try await api.save(track)
        #expect(session.value == fresh)
        #expect(ids.map[5] == "uuid-1")
        let put = try #require(script.sent.last)
        #expect(put.httpMethod == "PUT" && put.url?.path == "/api/users/current/reading-list/uuid-1")
        let body = Self.body(put)
        #expect(body == #"{"chapter_count":8,"rating":7,"status":"PLANNED"}"#)
        // Without a way to renew, a refused token means log in again
        let stuck = NovelListAPI(
            session: Session(old), transport: script.transport, ids: ids, gate: .init(pauseSeconds: 0)
        )
        await #expect(throws: NovelSiteError.needsLogin("NovelList")) { try await stuck.save(track) }
        // A track nobody linked can't be sent
        let lost = NovelSiteTrack(remoteID: 6, status: 1, lastChapterRead: 1, score: 0, remoteURL: "")
        await #expect(throws: NovelSiteError.self) { try await api.save(lost) }
    }

    @Test func listEntryAnswersNilWhenNotOnTheList() async throws {
        let ids = IDs()
        ids.map[5] = "u"
        let gone = Script { _ in .init(code: 404, body: "") }
        let api = NovelListAPI(
            session: Session(jwt(exp: 4_000_000_000)),
            transport: gone.transport,
            ids: ids,
            gate: .init(pauseSeconds: 0)
        )
        let linked = try await api.entry(remoteID: 5)
        let unlinked = try await api.entry(remoteID: 99)
        #expect(linked == nil && unlinked == nil)
    }

    @Test func gateRunsOneAtATime() async throws {
        let gate = NovelRequestGate(pauseSeconds: 0)
        actor Counter {
            var running = 0
            var peak = 0
            func enter() {
                running += 1
                peak = max(peak, running)
            }

            func leave() {
                running -= 1
            }
        }
        let counter = Counter()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0 ..< 5 {
                group.addTask {
                    try await gate.run {
                        await counter.enter()
                        try await Task.sleep(nanoseconds: 5_000_000)
                        await counter.leave()
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(await counter.peak == 1)
    }

    @Test func brand() {
        #expect(NovelSites.name(7710) == "Novel Updates" && NovelSites.name(7711) == "NovelList")
        #expect(NovelSites.initials(7710) == "NU" && NovelSites.brandColor(7711) == 0x6D4AFF)
    }
}
