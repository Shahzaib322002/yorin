import Foundation
import MangaData
import Testing
@testable import Tachiyomi

/// Kitsu request building and response parsing, against fixtures shaped like Kitsu's JSON:API
/// and Algolia responses. No credentials: tokens and passwords here are placeholders.
struct KitsuTests {
    let api = KitsuAPI(token: "placeholder-token")

    private func json(_ request: URLRequest) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
    }

    private func form(_ request: URLRequest) -> [String: String] {
        let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        var fields: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            fields[parts[0]] = parts[1].removingPercentEncoding
        }
        return fields
    }

    // MARK: Fixtures

    static let tokenJSON = """
    {"access_token":"acc","token_type":"Bearer","expires_in":2592000,"refresh_token":"ref",
     "scope":"public","created_at":1700000000}
    """

    static let userJSON = #"{"data":[{"id":"424242","type":"users","attributes":{"name":"reader"}}]}"#

    static let algoliaKeyJSON = #"{"media":{"key":"search-key","index":"production_media"}}"#

    static let searchJSON = """
    {"hits":[
      {"id":8,"canonicalTitle":"Berserk","subtype":"manga","startDate":620006400,"endDate":null,
       "chapterCount":null,"synopsis":"Guts.","posterImage":{"original":"https://media.kitsu.app/b.jpg"}},
      {"id":9,"canonicalTitle":"A Novel","subtype":"novel","chapterCount":3,"posterImage":null},
      {"id":10,"canonicalTitle":"Done","subtype":"manhwa","endDate":"2020-01-01","chapterCount":120,
       "posterImage":null}
    ]}
    """

    static let entriesJSON = """
    {"data":[{"id":"5550001","type":"libraryEntries",
      "attributes":{"status":"on_hold","progress":42,"ratingTwenty":15,"private":true,
                    "startedAt":"2024-03-01T00:00:00.000Z","finishedAt":null},
      "relationships":{"manga":{"data":{"type":"manga","id":"8"}}}}],
     "included":[{"id":"8","type":"manga","attributes":{"canonicalTitle":"Berserk","chapterCount":380,
      "mangaType":"manga","synopsis":"Guts.","posterImage":{"original":"https://media.kitsu.app/b.jpg"}}}]}
    """

    // MARK: Requests

    @Test func loginUsesPasswordGrantWithJ2KClient() {
        let request = KitsuAPI.loginRequest(username: "me@example.org", password: "p&ss word")
        #expect(request.url?.absoluteString == "https://kitsu.io/api/oauth/token")
        #expect(request.httpMethod == "POST")
        #expect(form(request) == [
            "username": "me@example.org", "password": "p&ss word", "grant_type": "password",
            "client_id": KitsuAPI.clientID, "client_secret": KitsuAPI.clientSecret,
        ])
        let refresh = form(KitsuAPI.refreshRequest(refreshToken: "ref"))
        #expect(refresh["grant_type"] == "refresh_token" && refresh["refresh_token"] == "ref")
    }

    @Test func entryLookupsFilterByMangaAndUser() {
        let find = api.findEntryRequest(mangaID: 8, userID: "424242").url?.absoluteString
        #expect(find == "https://kitsu.io/api/edge/library-entries?filter%5Bmanga_id%5D=8"
            + "&filter%5Buser_id%5D=424242&include=manga")
        let byID = api.entryRequest(libraryID: 5_550_001)
        #expect(byID.url?.absoluteString.contains("filter%5Bid%5D=5550001") == true)
        #expect(byID.value(forHTTPHeaderField: "Authorization") == "Bearer placeholder-token")
        #expect(byID.value(forHTTPHeaderField: "Accept") == "application/vnd.api+json")
    }

    @Test func addRequestLinksUserAndManga() throws {
        let track = TrackRecord(mangaID: 1, syncID: 3, mediaID: 8, title: "Berserk", lastChapterRead: 4.5, status: 1)
        let request = api.addRequest(track, mangaID: 8, userID: "424242")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/vnd.api+json")
        let data = try #require(json(request)["data"] as? [String: Any])
        let attributes = try #require(data["attributes"] as? [String: Any])
        #expect(attributes["status"] as? String == "current")
        #expect(attributes["progress"] as? Int == 4)
        let relationships = try #require(data["relationships"] as? [String: Any])
        let media = try #require((relationships["media"] as? [String: Any])?["data"] as? [String: Any])
        #expect(media["id"] as? Int == 8 && media["type"] as? String == "manga")
        let user = try #require((relationships["user"] as? [String: Any])?["data"] as? [String: Any])
        #expect(user["id"] as? String == "424242")
    }

    @Test func updateRequestCapsProgressAndConvertsScoreAndDates() throws {
        let started = KitsuAPI.millis(fromISODate: "2024-03-01T00:00:00.000Z")
        let track = TrackRecord(
            mangaID: 1, syncID: 3, mediaID: 5_550_001, title: "B", lastChapterRead: 400, totalChapters: 380,
            status: KitsuStatus.completed.rawValue, score: 7.5, startDate: started
        )
        let request = api.updateRequest(track)
        #expect(request.httpMethod == "PATCH")
        #expect(request.url?.absoluteString == "https://kitsu.io/api/edge/library-entries/5550001")
        let data = try #require(json(request)["data"] as? [String: Any])
        let attributes = try #require(data["attributes"] as? [String: Any])
        #expect(attributes["status"] as? String == "completed")
        #expect(attributes["progress"] as? Int == 380)
        #expect(attributes["ratingTwenty"] as? String == "15")
        #expect(attributes["startedAt"] as? String == "2024-03-01T00:00:00.000Z")
        #expect(attributes["finishedAt"] is NSNull)

        var unscored = track
        unscored.score = 0
        let cleared = try #require(json(api.updateRequest(unscored))["data"] as? [String: Any])
        #expect((cleared["attributes"] as? [String: Any])?["ratingTwenty"] is NSNull)
    }

    @Test func algoliaSearchEncodesTheQuery() throws {
        let request = KitsuAPI.algoliaRequest(query: "one piece & co", key: "search-key")
        #expect(request.value(forHTTPHeaderField: "X-Algolia-API-Key") == "search-key")
        #expect(request.value(forHTTPHeaderField: "X-Algolia-Application-Id") == "AWQO5J657S")
        let params = try #require(json(request)["params"] as? String)
        #expect(params.hasPrefix("query=one%20piece%20%26%20co&facetFilters="))
    }

    // MARK: Parsing

    @Test func parsesTokenUserAndKey() throws {
        let oauth = try JSONDecoder().decode(KitsuOAuth.self, from: Data(Self.tokenJSON.utf8))
        #expect(oauth.accessToken == "acc" && oauth.refreshToken == "ref" && oauth.createdAt == 1_700_000_000)
        #expect(!oauth.isExpired(now: Date(timeIntervalSince1970: 1_700_000_000 + 2_592_000 - 3601)))
        #expect(oauth.isExpired(now: Date(timeIntervalSince1970: 1_700_000_000 + 2_592_000 - 3599)))
        #expect(try KitsuAPI.parseUserID(Data(Self.userJSON.utf8)) == "424242")
        #expect(try KitsuAPI.parseAlgoliaKey(Data(Self.algoliaKeyJSON.utf8)) == "search-key")
    }

    @Test func parsesSearchHitsWithoutNovels() throws {
        let results = try KitsuAPI.parseSearch(Data(Self.searchJSON.utf8))
        #expect(results.map(\.id) == [8, 10])
        #expect(results[0].title == "Berserk" && results[0].status == "Publishing")
        #expect(results[0].cover == "https://media.kitsu.app/b.jpg" && results[0].chapters == nil)
        #expect(results[0].url == "https://kitsu.io/manga/8")
        #expect(results[1].status == "Finished" && results[1].chapters == 120)
    }

    @Test func parsesLibraryEntryAsJ2KTrack() throws {
        let track = try #require(try KitsuAPI.parseEntries(Data(Self.entriesJSON.utf8)).first)
        // J2K keeps the library entry ID as the track's media ID.
        #expect(track.mediaID == 5_550_001 && track.libraryID == 5_550_001)
        #expect(track.syncID == TrackerID.kitsu.rawValue)
        #expect(track.title == "Berserk" && track.totalChapters == 380)
        #expect(track.status == KitsuStatus.onHold.rawValue)
        #expect(track.lastChapterRead == 42 && track.score == 7.5 && track.isPrivate)
        #expect(track.startDate == 1_709_251_200_000 && track.finishDate == 0)
        #expect(track.trackingURL == "https://kitsu.io/manga/8")
        #expect(try KitsuAPI.parseEntries(Data(#"{"data":[],"meta":{"count":0}}"#.utf8)).isEmpty)
    }

    @Test func updateResponseDatesWinOnlyWhenSet() throws {
        let local = TrackRecord(mangaID: 1, syncID: 3, mediaID: 1, title: "T", startDate: 5, finishDate: 9)
        let response = #"{"data":{"id":"1","attributes":{"startedAt":"2024-03-01T00:00:00.000Z","finishedAt":null}}}"#
        let updated = try KitsuAPI.applyUpdateResponse(Data(response.utf8), to: local)
        #expect(updated.startDate == 1_709_251_200_000)
        #expect(updated.finishDate == 9)
        #expect(try KitsuAPI.parseCreatedID(Data(#"{"data":{"id":"777","type":"libraryEntries"}}"#.utf8)) == 777)
    }

    @Test func scoresFollowJ2KList() {
        #expect(KitsuStatus.scoreChoices.count == 20)
        #expect(KitsuStatus.scoreChoices[1] == "1" && KitsuStatus.scoreChoices[2] == "1.5")
        #expect(KitsuStatus.scoreChoices.last == "10")
        #expect(KitsuStatus.score(forIndex: 0) == 0 && KitsuStatus.score(forIndex: 1) == 1)
        #expect(KitsuStatus.score(forIndex: 14) == 7.5)
        for index in KitsuStatus.scoreChoices.indices {
            #expect(KitsuStatus.index(forScore: KitsuStatus.score(forIndex: index)) == index)
        }
    }

    @Test func failureMessagesNameTheCause() {
        let grant = #"{"error":"invalid_grant","error_description":"The provided authorization grant is invalid."}"#
        #expect(KitsuAPI.failureMessage(400, Data(grant.utf8)) == "The provided authorization grant is invalid.")
        let challenge = Data("<!DOCTYPE html><html><head><title>Just a moment...</title>".utf8)
        #expect(KitsuAPI.failureMessage(403, challenge).contains("Cloudflare"))
        #expect(KitsuAPI.failureMessage(500, Data()) == "Kitsu returned HTTP 500.")
    }
}
