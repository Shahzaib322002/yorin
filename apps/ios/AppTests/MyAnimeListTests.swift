import Foundation
import MangaData
import Testing
@testable import Tachiyomi

struct MyAnimeListTests {
    let api = MyAnimeListAPI(token: "access")

    private func form(_ request: URLRequest) -> [String: String] {
        let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        var fields: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            fields[parts[0]] = parts[1].removingPercentEncoding
        }
        return fields
    }

    private func query(_ request: URLRequest) -> [String: String] {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    @Test func authorizeURLUsesPlainPKCE() throws {
        let url = MyAnimeListAPI.authorizeURL(codeVerifier: "verifier-123", state: "s1")
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let values = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        #expect(url.absoluteString.hasPrefix("https://myanimelist.net/v1/oauth2/authorize?"))
        #expect(values["client_id"] == MyAnimeListAPI.clientID)
        #expect(values["response_type"] == "code")
        #expect(values["code_challenge"] == "verifier-123")
        #expect(values["code_challenge_method"] == "plain")
        #expect(values["redirect_uri"] == nil)
    }

    @Test func readsMALsRedirectError() throws {
        let denied = try #require(URL(string:
            "tachiyomi://myanimelist-auth?error=access_denied&error_description=The+user+denied+access"))
        #expect(MyAnimeListAPI.authError(fromRedirect: denied) == "The user denied access")
        let fine = try #require(URL(string: "tachiyomi://myanimelist-auth?code=abc&state=s"))
        #expect(MyAnimeListAPI.authError(fromRedirect: fine) == nil)
    }

    @Test func codeVerifierIsURLSafe() {
        let verifier = MyAnimeListAPI.makeCodeVerifier()
        #expect(verifier.count >= 43 && verifier.count <= 128)
        #expect(verifier.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        #expect(verifier != MyAnimeListAPI.makeCodeVerifier())
    }

    @Test func readsTheCodeFromTheRedirect() throws {
        let url = try #require(URL(string: "tachiyomi://myanimelist-auth?code=abc123&state=s1"))
        #expect(MyAnimeListAPI.authCode(fromRedirect: url, state: "s1") == "abc123")
        #expect(MyAnimeListAPI.authCode(fromRedirect: url, state: "other") == nil)
    }

    @Test func tokenAndRefreshRequests() {
        let token = MyAnimeListAPI.tokenRequest(code: "c", codeVerifier: "v")
        #expect(token.httpMethod == "POST")
        #expect(token.url?.absoluteString == "https://myanimelist.net/v1/oauth2/token")
        #expect(form(token) == [
            "client_id": MyAnimeListAPI.clientID, "code": "c", "code_verifier": "v",
            "grant_type": "authorization_code",
        ])
        let oauth = MALOAuth(refreshToken: "r", accessToken: "a", tokenType: "Bearer", createdAt: 0, expiresIn: 10)
        let refresh = MyAnimeListAPI.refreshRequest(oauth)
        #expect(form(refresh)["grant_type"] == "refresh_token")
        #expect(form(refresh)["refresh_token"] == "r")
        #expect(refresh.value(forHTTPHeaderField: "Authorization") == "Bearer a")
    }

    @Test func oauthParsesAndExpires() throws {
        let json = #"{"token_type":"Bearer","expires_in":2678400,"access_token":"a.b","refresh_token":"r.t"}"#
        var oauth = try JSONDecoder().decode(MALOAuth.self, from: Data(json.utf8))
        #expect(oauth.accessToken == "a.b" && oauth.refreshToken == "r.t")
        oauth.createdAt = 1000
        #expect(!oauth.isExpired(now: 1000 + 2_678_400 * 1000))
        #expect(oauth.isExpired(now: 1001 + 2_678_400 * 1000))
        let stored = try JSONDecoder().decode(MALOAuth.self, from: JSONEncoder().encode(oauth))
        #expect(stored == oauth)
    }

    @Test func searchRequestTrimsTheQuery() {
        let request = api.searchRequest(String(repeating: "x", count: 80))
        let values = query(request)
        #expect(request.url?.path == "/v2/manga")
        #expect(values["q"]?.count == 64)
        #expect(values["nsfw"] == "true")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access")
    }

    @Test func parsesSearchResultsWithoutNovels() throws {
        let json = """
        {"data":[
          {"node":{"id":2,"title":"Berserk","main_picture":{"medium":"m.jpg","large":"l.jpg"},
            "synopsis":"Guts","num_chapters":0,"status":"currently_publishing","media_type":"manga"}},
          {"node":{"id":9,"title":"Novel","media_type":"light_novel","num_chapters":5}}
        ],"paging":{}}
        """
        let results = try MyAnimeListAPI.parseSearch(Data(json.utf8))
        #expect(results.count == 1)
        let berserk = try #require(results.first)
        #expect(berserk.tracker == .myAnimeList)
        #expect(berserk.id == 2 && berserk.title == "Berserk" && berserk.cover == "l.jpg")
        #expect(berserk.chapters == nil)
        #expect(berserk.status == "Currently Publishing")
        #expect(berserk.url == "https://myanimelist.net/manga/2")
    }

    @Test func updateRequestSendsTheEntry() {
        let start = MyAnimeListAPI.millis(fromISODate: "2024-03-09")
        let track = TrackRecord(
            mangaID: 1, syncID: 1, mediaID: 2, title: "Berserk", lastChapterRead: 12.5, totalChapters: 0,
            status: MALStatus.rereading.rawValue, score: 8, startDate: start
        )
        let request = api.updateRequest(track)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.absoluteString == "https://api.myanimelist.net/v2/manga/2/my_list_status")
        #expect(form(request) == [
            "status": "reading", "is_rereading": "true", "score": "8", "num_chapters_read": "12",
            "start_date": "2024-03-09", "finish_date": "",
        ])
        #expect(api.removeRequest(mediaID: 2).httpMethod == "DELETE")
        let fields = query(api.listEntryRequest(mediaID: 2))["fields"]
        #expect(fields == "num_chapters,my_list_status{start_date,finish_date}")
    }

    @Test func parsesTheListEntry() throws {
        let json = """
        {"id":2,"title":"Berserk","num_chapters":380,"my_list_status":{"status":"on_hold","is_rereading":false,
          "num_volumes_read":0,"num_chapters_read":120,"score":9,"updated_at":"2024-01-01T00:00:00+00:00",
          "start_date":"2023-05-01"}}
        """
        let found = try MyAnimeListAPI.parseListEntry(Data(json.utf8))
        #expect(found.totalChapters == 380)
        let entry = try #require(found.entry)
        let local = TrackRecord(mangaID: 1, syncID: 1, mediaID: 2, title: "Berserk", finishDate: 5)
        let track = entry.applied(to: local)
        #expect(track.status == MALStatus.onHold.rawValue)
        #expect(track.lastChapterRead == 120 && track.score == 9)
        #expect(track.startDate == MyAnimeListAPI.millis(fromISODate: "2023-05-01"))
        // A date MAL doesn't have keeps the local one, as J2K.
        #expect(track.finishDate == 5)

        let missing = try MyAnimeListAPI.parseListEntry(Data(#"{"id":2,"title":"Berserk","num_chapters":0}"#.utf8))
        #expect(missing.entry == nil)
    }

    @Test func statusesMapToAPINames() {
        #expect(MALStatus(apiName: "plan_to_read") == .planToRead)
        #expect(MALStatus(apiName: "reading", isRereading: true) == .rereading)
        #expect(MALStatus(apiName: "unknown") == .reading)
        #expect(MALStatus.onHold.apiName == "on_hold")
        #expect(TrackerID.myAnimeList.statuses.first?.value == MALStatus.reading.rawValue)
    }

    @Test func readingProgressUsesMALStatuses() {
        let track = TrackRecord(
            mangaID: 1, syncID: TrackerID.myAnimeList.rawValue, mediaID: 2, title: "T",
            lastChapterRead: 1, totalChapters: 3, status: MALStatus.planToRead.rawValue
        )
        #expect(TrackingManager.progressed(track, chapter: 2)?.status == MALStatus.reading.rawValue)
        #expect(TrackingManager.progressed(track, chapter: 3)?.status == MALStatus.completed.rawValue)
    }

    @Test func syncToastNamesEveryTracker() {
        let results = [
            TrackSyncResult(tracker: .myAnimeList, chapter: 4, error: nil),
            TrackSyncResult(tracker: .aniList, chapter: 4, error: nil),
        ]
        #expect(TrackSyncResult.message(for: results) == "Synced to MyAnimeList, AniList · ch 4")
    }

    @Test func rejectsFailuresWithMALsMessage() throws {
        let url = try #require(URL(string: "https://api.myanimelist.net/v2/manga"))
        let unauthorized = try #require(HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil))
        #expect(throws: MyAnimeListAPI.Unauthorized.self) { try MyAnimeListAPI.check(unauthorized, data: Data()) }
        let bad = try #require(HTTPURLResponse(url: url, statusCode: 400, httpVersion: nil, headerFields: nil))
        #expect(throws: TrackerError.self) {
            try MyAnimeListAPI.check(bad, data: Data(#"{"error":"invalid_grant","message":"bad"}"#.utf8))
        }
    }
}
