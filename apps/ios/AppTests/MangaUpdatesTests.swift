import Foundation
import MangaData
import Testing
@testable import Tachiyomi

/// MangaUpdates request building and response parsing, against fixtures shaped like the v1 API.
/// No credentials: the session token and password are placeholders.
struct MangaUpdatesTests {
    let api = MangaUpdatesAPI(token: "placeholder-session")

    private func body(_ request: URLRequest) throws -> Any {
        try JSONSerialization.jsonObject(with: request.httpBody ?? Data())
    }

    static let loginJSON = """
    {"status":"success","reason":"Successfully authenticated","context":{"session_token":"sess","uid":12345}}
    """

    static let searchJSON = """
    {"total_hits":2,"page":1,"per_page":25,"results":[
      {"record":{"series_id":51239621230,"title":"Berserk","url":"https://www.mangaupdates.com/series/njeqwry/berserk",
       "description":"Guts &amp; Puck","image":{"url":{"original":"https://cdn.mangaupdates.com/image/i501230.png",
       "thumb":"https://cdn.mangaupdates.com/image/thumb/i501230.png"},"height":400,"width":284},
       "type":"Manga","year":"1989","bayesian_rating":8.98},"hit_title":"Berserk"},
      {"record":{"title":"No ID"}}
    ]}
    """

    static let listItemJSON = """
    {"series":{"id":51239621230,"url":"https://www.mangaupdates.com/series/njeqwry/berserk","title":"Berserk"},
     "list_id":4,"status":{"volume":0,"chapter":363},"priority":0,"time_added":{"timestamp":1700000000}}
    """

    @Test func loginAndSearchRequests() throws {
        let login = MangaUpdatesAPI.loginRequest(username: "reader", password: "placeholder")
        #expect(login.httpMethod == "PUT")
        #expect(login.url?.absoluteString == "https://api.mangaupdates.com/v1/account/login")
        #expect(try body(login) as? [String: String] == ["username": "reader", "password": "placeholder"])
        #expect(login.value(forHTTPHeaderField: "Authorization") == nil)

        let search = MangaUpdatesAPI.searchRequest("berserk")
        #expect(search.httpMethod == "POST")
        #expect(search.url?.absoluteString == "https://api.mangaupdates.com/v1/series/search")
        let fields = try #require(body(search) as? [String: Any])
        #expect(fields["search"] as? String == "berserk")
        #expect(fields["filter_types"] as? [String] == ["drama cd", "novel"])
    }

    @Test func listRequestsMatchJ2KBody() throws {
        let track = TrackRecord(
            mangaID: 1, syncID: 7, mediaID: 51_239_621_230, title: "Berserk", lastChapterRead: 12.9,
            status: MangaUpdatesStatus.onHold.rawValue, score: 8.5
        )
        let add = api.listRequest(track, adding: true)
        #expect(add.url?.absoluteString == "https://api.mangaupdates.com/v1/lists/series")
        #expect(add.value(forHTTPHeaderField: "Authorization") == "Bearer placeholder-session")
        let update = api.listRequest(track, adding: false)
        #expect(update.url?.absoluteString == "https://api.mangaupdates.com/v1/lists/series/update")
        let item = try #require((body(update) as? [[String: Any]])?.first)
        #expect((item["series"] as? [String: Any])?["id"] as? Int64 == 51_239_621_230)
        #expect(item["list_id"] as? Int == 4)
        #expect((item["status"] as? [String: Any])?["chapter"] as? Int == 12)

        let rating = api.ratingUpdateRequest(track)
        #expect(rating.httpMethod == "PUT")
        #expect(rating.url?.absoluteString == "https://api.mangaupdates.com/v1/series/51239621230/rating")
        #expect(try (body(rating) as? [String: Any])?["rating"] as? Double == 8.5)
        var unrated = track
        unrated.score = 0
        #expect(api.ratingUpdateRequest(unrated).httpMethod == "DELETE")

        let remove = api.removeRequest(seriesID: 51_239_621_230)
        #expect(remove.url?.absoluteString == "https://api.mangaupdates.com/v1/lists/series/delete")
        #expect(try body(remove) as? [Int64] == [51_239_621_230])
    }

    @Test func parsesLoginAndSearch() throws {
        let session = try MangaUpdatesAPI.parseSession(Data(Self.loginJSON.utf8))
        #expect(session == MangaUpdatesSession(sessionToken: "sess", uid: 12345))
        let results = try MangaUpdatesAPI.parseSearch(Data(Self.searchJSON.utf8))
        #expect(results.count == 1)
        let berserk = try #require(results.first)
        #expect(berserk.id == 51_239_621_230 && berserk.tracker == .mangaUpdates)
        #expect(berserk.summary == "Guts & Puck")
        #expect(berserk.cover == "https://cdn.mangaupdates.com/image/i501230.png")
        #expect(berserk.url == "https://www.mangaupdates.com/series/njeqwry/berserk")
        #expect(berserk.format == "Manga" && berserk.status == "1989")
    }

    @Test func parsesListItemAndRating() throws {
        let local = TrackRecord(mangaID: 1, syncID: 7, mediaID: 51_239_621_230, title: "")
        let track = try #require(try MangaUpdatesAPI.applyListItem(Data(Self.listItemJSON.utf8), to: local))
        #expect(track.status == MangaUpdatesStatus.onHold.rawValue)
        #expect(track.lastChapterRead == 363 && track.title == "Berserk")
        // Not on a list: MangaUpdates answers an empty object.
        #expect(try MangaUpdatesAPI.applyListItem(Data("{}".utf8), to: local) == nil)
        #expect(MangaUpdatesAPI.parseRating(Data(#"{"rating":7.5}"#.utf8)) == 7.5)
        #expect(MangaUpdatesAPI.parseRating(Data("{}".utf8)) == 0)
    }

    @Test func failureUsesMangaUpdatesReason() {
        let failure = #"{"status":"exception","reason":"No user found or the password was incorrect. Try again."}"#
        #expect(MangaUpdatesAPI.failureMessage(401, Data(failure.utf8))
            == "No user found or the password was incorrect. Try again.")
        #expect(MangaUpdatesAPI.failureMessage(502, Data()) == "MangaUpdates returned HTTP 502.")
    }

    @Test func scoresFollowJ2KList() {
        let choices = MangaUpdatesStatus.scoreChoices
        #expect(choices.count == 92 && choices.first == "-" && choices[1] == "1.0" && choices.last == "10.0")
        #expect(MangaUpdatesStatus.score(forIndex: 0) == 0)
        #expect(MangaUpdatesStatus.score(forIndex: 76) == 8.5)
        for index in choices.indices {
            #expect(MangaUpdatesStatus.index(forScore: MangaUpdatesStatus.score(forIndex: index)) == index)
        }
    }

    @Test func statusesMatchJ2KIDs() {
        #expect(TrackerID.mangaUpdates.rawValue == 7 && TrackerID.kitsu.rawValue == 3)
        #expect(TrackerID.mangaUpdates.readingStatus == 0)
        #expect(TrackerID.mangaUpdates.planningStatus == 1)
        #expect(TrackerID.mangaUpdates.completedStatus == 2)
        #expect(TrackerID.mangaUpdates.statuses.map(\.value) == [0, 2, 4, 3, 1])
        #expect(TrackerID.kitsu.statuses.map(\.value) == [1, 5, 2, 3, 4])
        #expect(TrackerID.kitsu.usesPasswordLogin && TrackerID.mangaUpdates.usesPasswordLogin)
        #expect(!TrackerID.shikimori.isAvailable && !TrackerID.bangumi.isAvailable)
    }
}
