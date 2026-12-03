import Foundation
import MangaData
import Testing
@testable import Tachiyomi

/// The anime request builders and parsers for AniList, MyAnimeList, Kitsu and ani.zip.
struct AnimeTrackerRequestTests {
    private func form(_ request: URLRequest) -> [String: String] {
        let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        var fields: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            fields[parts[0]] = parts[1].removingPercentEncoding
        }
        return fields
    }

    private func json(_ request: URLRequest) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
    }

    private func track(_ tracker: TrackerID, status: AnimeStatus, progress: Double = 5) -> MediaTrackRecord {
        var track = MediaTrackRecord(mediaID: 1, trackerID: tracker.rawValue, remoteID: 21, title: "One Piece")
        track.status = status.stored(for: tracker)
        track.lastEpisodeSeen = progress
        track.totalEpisodes = 12
        track.score = 8
        return track
    }

    // MARK: Statuses

    @Test func statusesMapPerTracker() {
        // One set for every tracker, as Android (Mihon's constants).
        #expect(AnimeStatus.planToWatch.stored(for: .myAnimeList) == 5)
        #expect(AnimeStatus.rewatching.stored(for: .myAnimeList) == 6)
        #expect(AnimeStatus(stored: 6, tracker: .kitsu) == .rewatching)
        #expect(AnimeStatus.planToWatch.stored(for: .aniList) == 5)
        #expect(AnimeStatus(aniListName: "REPEATING") == .rewatching)
        #expect(AnimeStatus.onHold.aniListName == "PAUSED")
        #expect(AnimeStatus(malName: "watching", rewatching: true) == .rewatching)
        #expect(AnimeStatus(malName: "plan_to_watch", rewatching: false) == .planToWatch)
        #expect(AnimeStatus(kitsuName: "current", reconsuming: true) == .rewatching)
        #expect(AnimeStatus.rewatching.kitsuName == "current")
        #expect(AnimeStatus.onHold.libraryCategory == .onHold)
    }

    // MARK: AniList

    @Test func aniListSaveAddsByMediaIDAndUpdatesByListID() {
        var entry = track(.aniList, status: .watching)
        var variables = AniListAPI.animeSaveVariables(entry)
        #expect(variables["mediaId"] as? Int64 == 21)
        #expect(variables["listId"] == nil)
        #expect(variables["status"] as? String == "CURRENT")
        #expect(variables["progress"] as? Int == 5)
        // Stored 0–10; AniList takes its raw 0–100.
        #expect(variables["score"] as? Int == 80)
        entry.libraryID = 99
        entry.status = AnimeStatus.rewatching.stored(for: .aniList)
        variables = AniListAPI.animeSaveVariables(entry)
        #expect(variables["listId"] as? Int64 == 99)
        #expect(variables["mediaId"] == nil)
        #expect(variables["status"] as? String == "REPEATING")
    }

    @Test func aniListClearsADateSentAsMinusOne() throws {
        var entry = track(.aniList, status: .planToWatch)
        entry.startDate = -1
        let variables = AniListAPI.animeSaveVariables(entry)
        let started = try #require(variables["startedAt"] as? [String: Any])
        #expect(started["year"] is NSNull)
        #expect(variables["completedAt"] == nil)
    }

    @Test func aniListQueriesAreAnime() throws {
        let request = try AniListAPI.request(
            AniListAPI.AnimeQueries.search, variables: ["query": "frieren"], token: "t"
        )
        let body = try json(request)
        #expect((body["query"] as? String)?.contains("type: ANIME") == true)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer t")
        #expect(AniListAPI.AnimeQueries.save.contains("SaveMediaListEntry"))
        #expect(AniListAPI.AnimeQueries.libraryEntry.contains("type: ANIME"))
        #expect(AniListAPI.AnimeQueries.list.contains("MediaListCollection(userId: $userId, type: ANIME)"))
    }

    // MARK: MyAnimeList

    @Test func malUpdateIsAPatchWithWatchedEpisodes() {
        let api = MyAnimeListAPI(token: "access")
        let request = api.animeUpdateRequest(track(.myAnimeList, status: .rewatching))
        let fields = form(request)
        #expect(request.httpMethod == "PATCH")
        #expect(request.url?.absoluteString == "https://api.myanimelist.net/v2/anime/21/my_list_status")
        #expect(fields["status"] == "watching")
        #expect(fields["is_rewatching"] == "true")
        #expect(fields["num_watched_episodes"] == "5")
        #expect(fields["score"] == "8")
        #expect(fields["start_date"] == "")
        let planned = form(api.animeUpdateRequest(track(.myAnimeList, status: .planToWatch)))
        #expect(planned["status"] == "plan_to_watch")
        #expect(planned["is_rewatching"] == "false")
    }

    @Test func malSearchAndDetailUseAnimeEndpoints() throws {
        let api = MyAnimeListAPI(token: "access")
        let search = try #require(api.animeSearchRequest("Frieren").url)
        #expect(search.path == "/v2/anime")
        #expect(search.query?.contains("num_episodes") == true)
        let detail = try #require(api.animeDetailRequest(animeID: 52991).url?.absoluteString.removingPercentEncoding)
        #expect(detail.contains("/v2/anime/52991"))
        #expect(detail.contains("my_list_status{start_date,finish_date,updated_at}"))
    }

    @Test func malParsesTheListStatus() throws {
        let data = Data("""
        {"id": 52991, "title": "Sousou no Frieren", "num_episodes": 28, "status": "finished_airing",
         "my_list_status": {"status": "watching", "score": 9, "num_episodes_watched": 7, "is_rewatching": false,
          "start_date": "2024-01-02", "updated_at": "2024-02-01T10:00:00+00:00"}}
        """.utf8)
        let anime = try MyAnimeListAPI.parseAnime(data)
        let entry = try #require(anime.listStatus.map { anime.entry($0) })
        #expect(entry.progress == 7)
        #expect(entry.totalEpisodes == 28)
        #expect(entry.status == .watching)
        #expect(entry.airing == false)
        #expect(entry.updatedAt == 1_706_781_600_000)
        #expect(entry.startDate > 0)
    }

    // MARK: Kitsu

    @Test func kitsuUpdateCapsProgressAndMarksReconsuming() throws {
        let api = KitsuAPI(token: "t")
        var entry = track(.kitsu, status: .rewatching, progress: 30)
        entry.libraryID = 777
        let request = api.updateAnimeRequest(entry)
        let attributes = try #require(try (json(request)["data"] as? [String: Any])?["attributes"] as? [String: Any])
        #expect(request.httpMethod == "PATCH")
        #expect(request.url?.absoluteString.hasSuffix("library-entries/777") == true)
        #expect(attributes["progress"] as? Int == 12)
        #expect(attributes["status"] as? String == "current")
        #expect(attributes["reconsuming"] as? Bool == true)
        #expect(attributes["ratingTwenty"] as? String == "16")
    }

    @Test func kitsuAddsAnAnimeEntry() throws {
        let request = KitsuAPI(token: "t").addAnimeRequest(track(.kitsu, status: .watching), animeID: 42, userID: "9")
        let data = try #require(try (json(request))["data"] as? [String: Any])
        let media = try #require(((data["relationships"] as? [String: Any])?["media"] as? [String: Any])?["data"]
            as? [String: Any])
        #expect(media["type"] as? String == "anime")
        #expect(media["id"] as? Int == 42)
        let find = KitsuAPI(token: "t").findAnimeEntryRequest(animeID: 42, userID: "9")
        #expect(find.url?.absoluteString.contains("filter%5Banime_id%5D=42") == true)
        #expect(find.url?.absoluteString.contains("include=anime") == true)
    }

    @Test func kitsuParsesAnimeEntries() throws {
        let data = Data("""
        {"data": [{"id": "777", "attributes": {"status": "completed", "progress": 12, "ratingTwenty": 17,
          "reconsuming": false, "updatedAt": "2024-02-01T10:00:00.000Z"},
          "relationships": {"anime": {"data": {"id": "42", "type": "anime"}}}}],
         "included": [{"id": "42", "type": "anime", "attributes": {"canonicalTitle": "Frieren",
          "episodeCount": 28, "status": "finished"}}]}
        """.utf8)
        let entry = try #require(try KitsuAPI.parseAnimeEntries(data).first)
        #expect(entry.remoteID == 777)
        #expect(entry.animeID == 42)
        #expect(entry.status == .completed)
        #expect(entry.score == 8.5)
        #expect(entry.url == "https://kitsu.io/anime/42")
        #expect(entry.airing == false)
        #expect(entry.record(mediaID: 1).kitsuAnimeID == 42)
    }

    // MARK: ani.zip

    @Test func aniZipGivesIdsAndEpisodes() throws {
        let data = Data("""
        {"episodes": {"1": {"episodeNumber": 1, "seasonNumber": 1, "absoluteEpisodeNumber": 13},
                      "S1": {"episodeNumber": 1, "seasonNumber": 0}},
         "episodeCount": 12,
         "mappings": {"anilist_id": 1, "mal_id": 2, "kitsu_id": 3, "imdb_id": "tt1"}}
        """.utf8)
        let mappings = try AniZipMappings.parse(data)
        #expect(mappings.ids["anilist"] == "1")
        #expect(mappings.ids["mal"] == "2")
        #expect(mappings.ids["kitsu"] == "3")
        #expect(mappings.ids["imdb"] == "tt1")
        #expect(mappings.mapper?.resolveSourceNumber(13) == 1)
        #expect(AniZipClient.query(for: ["mal": "2", "kitsu": "3"])?.name == "mal_id")
    }
}
