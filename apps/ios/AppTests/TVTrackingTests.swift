import CryptoKit
import Foundation
import MangaData
import Testing
@testable import Tachiyomi

/// Movies & TV tracking: the tracker scope, season codes, the movie and history rules, Trakt's derived status, the
/// Trakt / Simkl request builders and parsers, the Simkl device login and the scrobble policy.
struct TVTrackRulesTests {
    private func track(
        _ status: AnimeStatus,
        progress: Double = 0,
        total: Int = 0,
        tracker: TrackerID = .trakt
    ) -> MediaTrackRecord {
        var track = MediaTrackRecord(mediaID: 1, trackerID: tracker.rawValue, remoteID: 1390)
        track.status = status.stored(for: tracker)
        track.lastEpisodeSeen = progress
        track.totalEpisodes = total
        return track
    }

    // MARK: Scope

    @Test func scopeSplitsTrackersByKind() {
        #expect(TrackerScope.trackers(for: .anime) == [.aniList, .myAnimeList, .kitsu])
        #expect(TrackerScope.trackers(for: .tv) == [.trakt, .simkl])
        #expect(TrackerScope.trackers(for: .movie) == [.trakt, .simkl])
        #expect(!TrackerScope.allows(.simkl, kind: .anime))
        #expect(!TrackerScope.allows(.aniList, kind: .movie))
        #expect(TrackerScope.tracksWithLine(.tv) == "Tracks with Trakt & Simkl")
        #expect(TrackerScope.logInLine(.movie) == "Log in to Trakt / Simkl to track this title")
        #expect(TrackerScope.logInLine(.anime) == "Log in to AniList / MyAnimeList / Kitsu to track this title")
    }

    @Test func wrongKindLinksAreIgnored() {
        let links = [track(.watching, tracker: .aniList), track(.watching, tracker: .simkl), track(.watching)]
        #expect(TrackerScope.scoped(links, kind: .movie).map(\.trackerID) == [7701, 101])
        #expect(TrackerScope.scoped(links, kind: .anime).map(\.trackerID) == [2])
    }

    @Test func mangaNeverSeesTheTVTrackers() {
        #expect(!TrackerID.mangaTrackers.contains(.trakt))
        #expect(!TrackerID.mangaTrackers.contains(.simkl))
        #expect(TrackerID.mangaTrackers.contains(.mangaUpdates))
        #expect(TrackerID.trakt.rawValue == BackupFieldPlan.TrackerID.trakt)
        #expect(TrackerID.simkl.rawValue == BackupFieldPlan.TrackerID.simkl)
    }

    // MARK: Codes

    @Test func seasonCodesEncodeAndDecode() {
        #expect(TVEpisodeCode.encode(season: 2, episode: 5) == 2005)
        #expect(TVEpisodeCode.season(2005) == 2)
        #expect(TVEpisodeCode.episode(2005) == 5)
        #expect(TVEpisodeCode.label(2005) == "S2E5")
        #expect(TVEpisodeCode.label(0) == nil)
        #expect(TVEpisodeCode.of(kind: .tv, number: 5, season: 2) == 2005)
        #expect(TVEpisodeCode.of(kind: .tv, number: 5, season: nil) == 1005)
        #expect(TVEpisodeCode.of(kind: .tv, number: 1, season: 0) == nil)
        #expect(TVEpisodeCode.of(kind: .tv, number: 5.5, season: 1) == nil)
        #expect(TVEpisodeCode.of(kind: .movie, number: 1, season: nil) == 1)
        #expect(TVEpisodeCode.of(kind: .anime, number: 1, season: nil) == nil)
    }

    @Test func codesGoOnlyForwardAndCompleteOnTheFinalEpisode() throws {
        let started = try #require(MediaTrackRules.afterWatching(
            track(.planToWatch),
            episode: 1001,
            airing: nil,
            now: 5
        ))
        #expect(started.animeStatus == .watching)
        #expect(started.progress == 1001)
        #expect(MediaTrackRules.afterWatching(track(.watching, progress: 2003), episode: 1008, airing: nil, now: 5)
            == nil)
        let next = try #require(MediaTrackRules.afterWatching(
            track(.watching, progress: 1010), episode: 2001, airing: nil, now: 5
        ))
        #expect(next.progress == 2001)
        // Ended show: the total is the final episode's code.
        let done = try #require(MediaTrackRules.afterWatching(
            track(.watching, progress: 3009, total: 3010), episode: 3010, airing: false, now: 9
        ))
        #expect(done.animeStatus == .completed)
        // Still airing: total 0, never completes.
        let airing = try #require(MediaTrackRules.afterWatching(
            track(.watching, progress: 3009), episode: 3010, airing: true, now: 9
        ))
        #expect(airing.animeStatus == .watching)
    }

    @Test func sheetStepperMovesWithinTheSeason() {
        #expect(TVTrackRules.stepped(2005, by: 1) == 2006)
        #expect(TVTrackRules.stepped(2001, by: -1) == 2001)
        #expect(TVTrackRules.stepped(1001, by: -1) == 0)
        #expect(TVTrackRules.stepped(0, by: 1) == 1001)
    }

    // MARK: Movies

    @Test func movieWatchedCompletesOnceThenRewatches() throws {
        let watched = try #require(TVTrackRules.movieWatched(track(.planToWatch), now: 77))
        #expect(watched.animeStatus == .completed)
        #expect(watched.progress == 1)
        #expect(watched.totalEpisodes == 1)
        #expect(watched.finishDate == 77)
        #expect(TVTrackRules.isMovieRewatch(watched))
        #expect(TVTrackRules.movieWatched(watched, now: 80) == nil)
    }

    @Test func movieToggleIsWatchedOrNot() {
        let on = TVTrackRules.movieToggled(track(.planToWatch), watched: true, now: 5)
        #expect(on.progress == 1)
        #expect(on.animeStatus == .completed)
        let off = TVTrackRules.movieToggled(on, watched: false, now: 6)
        #expect(off.progress == 0)
        #expect(off.animeStatus == .planToWatch)
        #expect(off.finishDate == 0)
    }

    // MARK: History

    @Test func historyForwardAddsAiredUnwatchedUpToTheTarget() {
        let diff = TVTrackRules.historyDiff(
            aired: [1001, 1002, 1003, 2001, 2002],
            watched: [1001],
            previous: 1001,
            target: 2001
        )
        #expect(diff.add == [1002, 1003, 2001])
        #expect(diff.remove.isEmpty)
    }

    @Test func historyBackwardRemovesOnlyWhatItUndoes() {
        let diff = TVTrackRules.historyDiff(
            aired: [1001, 1002, 1003, 1004],
            watched: [1001, 1002, 1003, 1004],
            previous: 1003,
            target: 1002
        )
        #expect(diff.add.isEmpty)
        #expect(diff.remove == [1003])
    }

    @Test func rewatchingNeverRemoves() {
        let diff = TVTrackRules.historyDiff(
            aired: [1001, 1002, 1003],
            watched: [1001, 1002, 1003],
            previous: nil,
            target: 1001
        )
        #expect(diff.isEmpty)
    }

    @Test func bySeasonGroupsCodes() {
        let grouped = TVTrackRules.bySeason([2002, 1001, 2001])
        #expect(grouped.map(\.season) == [1, 2])
        #expect(grouped.map(\.episodes) == [[1], [1, 2]])
    }

    // MARK: Trakt status

    @Test func traktStatusIsDerivedFromHistory() {
        #expect(TVTrackRules.traktStatus(
            kind: .movie,
            watchedCount: 1,
            airedCount: 1,
            ended: true,
            onWatchlist: false
        ) == .completed)
        #expect(TVTrackRules.traktStatus(
            kind: .tv,
            watchedCount: 10,
            airedCount: 10,
            ended: true,
            onWatchlist: false
        ) == .completed)
        #expect(TVTrackRules.traktStatus(
            kind: .tv,
            watchedCount: 10,
            airedCount: 10,
            ended: false,
            onWatchlist: false
        ) == .watching)
        #expect(TVTrackRules.traktStatus(
            kind: .tv,
            watchedCount: 0,
            airedCount: 10,
            ended: true,
            onWatchlist: true
        ) == .planToWatch)
        #expect(TVTrackRules.traktStatus(
            kind: .tv,
            watchedCount: 0,
            airedCount: 10,
            ended: true,
            onWatchlist: false
        ) == nil)
    }

    @Test func derivedStatusKeepsLocalOnHoldAndUnknownScores() {
        var local = track(.onHold, progress: 1003)
        local.score = 7
        let remote = TraktRequests.entry(
            traktID: 1390, kind: .tv, title: "Show", url: nil, status: .watching, progress: 1005, total: 0,
            rating: nil, updatedAt: 10
        )
        remote.apply(to: &local)
        #expect(local.animeStatus == .onHold)
        #expect(local.progress == 1005)
        #expect(local.score == 7)
        var watching = track(.planToWatch)
        remote.apply(to: &watching)
        #expect(watching.animeStatus == .watching)
    }

    // MARK: Wording

    @Test func wordingUsesSeasonCodes() {
        #expect(TVTrackRules.updatedMessage([.trakt], kind: .tv, progress: 1005) == "Trakt updated · S1E5")
        #expect(TVTrackRules.askMessage([.simkl], kind: .tv, progress: 2001) == "Update Simkl to S2E1?")
        #expect(TVTrackRules.catchUpMessage(tracker: .trakt, kind: .tv, progress: 2003) == "Trakt is at S2E3")
        #expect(TVTrackRules.watchedAgainMessage([.trakt]) == "Trakt updated · Watched again")
        var show = track(.watching, progress: 1005)
        #expect(MediaTrackingStrip.chipText(show, kind: .tv, scoreLabel: nil) == "Watching · S1E5")
        show.status = AnimeStatus.completed.rawValue
        #expect(MediaTrackingStrip.chipText(show, kind: .movie, scoreLabel: nil) == "Completed")
    }

    // MARK: Scrobbles

    @Test func scrobblePolicyStartsPausesAndStops() {
        var policy = ScrobblePolicy()
        #expect(policy.onPlay(1, progress: 10, now: 0).map(\.action) == [.start])
        #expect(policy.onPlay(1, progress: 10, now: 1000).isEmpty)
        #expect(policy.onPause(1, progress: 20, now: 2000).isEmpty)
        #expect(policy.onPause(1, progress: 20, now: 6000).map(\.action) == [.pause])
        let watched = policy.onWatched(1, progress: 75, now: 9000)
        #expect(watched == [ScrobblePolicy.Send(action: .stop, progress: 80, episodeID: 1)])
        #expect(policy.onClose(progress: 90, now: 20000).isEmpty)
        #expect(policy.onPlay(1, progress: 95, now: 30000).isEmpty)
    }

    @Test func closingEarlyStopsBelowWatched() {
        var policy = ScrobblePolicy()
        _ = policy.onPlay(1, progress: 50, now: 0)
        let stop = ScrobblePolicy.Send(action: .stop, progress: 79, episodeID: 1)
        #expect(policy.onClose(progress: 85, now: 9000) == [stop])
        var switching = ScrobblePolicy()
        _ = switching.onPlay(1, progress: 30, now: 0)
        let next = switching.onPlay(2, progress: 0, now: 9000)
        #expect(next.map(\.action) == [.stop, .start])
        #expect(next.first?.episodeID == 1)
    }
}

/// The Trakt and Simkl request builders and parsers.
struct TVTrackerRequestTests {
    private func json(_ request: URLRequest) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
    }

    @Test func pkceChallengeIsS256() throws {
        let verifier = TraktRequests.makeCodeVerifier()
        #expect(verifier.count == 64)
        // RFC 7636 appendix B.
        #expect(TraktRequests.codeChallenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
            == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let url = TraktRequests.authorizeURL(challenge: "abc", state: "s1")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(url.host() == "auth.trakt.tv")
        #expect(items.first { $0.name == "code_challenge_method" }?.value == "S256")
        #expect(items.first { $0.name == "redirect_uri" }?.value == "tachiyomi://trakt-auth")
        #expect(try TraktRequests.authCode(
            fromRedirect: #require(URL(string: "tachiyomi://trakt-auth?code=xyz&state=s1")),
            state: "s1"
        ) == "xyz")
        #expect(try TraktRequests.authCode(
            fromRedirect: #require(URL(string: "tachiyomi://trakt-auth?code=xyz&state=no")),
            state: "s1"
        ) == nil)
    }

    @Test func traktTokenExchangeHasNoSecret() throws {
        let body = try json(TraktRequests.exchange(code: "c", verifier: "v", redirect: TraktRequests.redirectOOB))
        #expect(body["code_verifier"] as? String == "v")
        #expect(body["redirect_uri"] as? String == "urn:ietf:wg:oauth:2.0:oob")
        #expect(body["client_secret"] == nil)
        let token = try TraktRequests.parseToken(
            Data(#"{"access_token":"a","refresh_token":"r","expires_in":100,"created_at":1000}"#.utf8), now: 0
        )
        #expect(token == TraktToken(accessToken: "a", refreshToken: "r", expiresAt: 1_100_000))
    }

    @Test func traktHeaders() {
        let api = TraktRequests.authorized(TraktRequests.settings(), accessToken: "tok")
        #expect(api.value(forHTTPHeaderField: "trakt-api-version") == "2")
        #expect(api.value(forHTTPHeaderField: "trakt-api-key") == TraktRequests.clientID)
        #expect(api.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
        let auth = TraktRequests.authorized(TraktRequests.refresh(refreshToken: "r", redirect: "x"), accessToken: "tok")
        #expect(auth.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func traktHistoryBodyGroupsSeasons() throws {
        let body = try json(TraktRequests.addHistory(.tv, traktID: 1390, codes: [1001, 1002, 2001], watchedAt: nil))
        let show = try #require((body["shows"] as? [[String: Any]])?.first)
        let seasons = try #require(show["seasons"] as? [[String: Any]])
        #expect(seasons.map { $0["number"] as? Int } == [1, 2])
        #expect((seasons[0]["episodes"] as? [[String: Any]])?.count == 2)
        let movie = try json(TraktRequests.addHistory(.movie, traktID: 9, codes: [], watchedAt: 0))
        #expect((movie["movies"] as? [[String: Any]])?.first?["watched_at"] != nil)
    }

    @Test func traktScrobbleBody() throws {
        let request = TraktRequests.scrobble(.stop, kind: .tv, traktID: 1390, code: 2005, progress: 80)
        #expect(request.url?.path() == "/scrobble/stop")
        let body = try json(request)
        let episode = try #require(body["episode"] as? [String: Any])
        #expect(episode["season"] as? Int == 2)
        #expect(episode["number"] as? Int == 5)
        #expect(body["progress"] as? Double == 80)
    }

    @Test func traktParsesProgressAndSearch() {
        let progress = TraktRequests.parseProgress(Data("""
        {"last_watched_at": "2024-01-02T03:04:05.000Z",
         "seasons": [{"number": 0, "episodes": [{"number": 1, "completed": true}]},
                     {"number": 1, "episodes": [{"number": 1, "completed": true}, {"number": 2, "completed": false}]}],
         "next_episode": {"season": 1, "number": 2, "title": "Two"}}
        """.utf8))
        #expect(progress.aired == [1001, 1002])
        #expect(progress.watched == [1001])
        #expect(progress.next == 1002)
        #expect(progress.lastWatchedAt > 0)
        let items = TraktRequests.parseSearch(Data("""
        [{"type": "show", "show": {"title": "GoT", "year": 2011,
          "ids": {"trakt": 1390, "slug": "game-of-thrones", "imdb": "tt0944947", "tmdb": 1399}}},
         {"type": "person", "person": {"name": "x"}}]
        """.utf8))
        #expect(items.count == 1)
        #expect(items.first?.ids["imdb"] == "tt0944947")
        #expect(items.first?.url == "https://trakt.tv/shows/game-of-thrones")
        #expect(TraktRequests.kind(ofURL: "https://trakt.tv/movies/x") == .movie)
        #expect(TVRecommendation(items[0])?.stremioURL == "series/tt0944947")
    }

    @Test func simklCarriesAppParameters() throws {
        let request = SimklRequests.authorized(SimklRequests.activities(), token: "tok", version: "2.0")
        let items = try URLComponents(url: #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.first { $0.name == "client_id" }?.value == SimklRequests.clientID)
        #expect(items.first { $0.name == "app-name" }?.value == "yorin")
        #expect(items.first { $0.name == "app-version" }?.value == "2.0")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
        for login in [SimklRequests.deviceCode(), SimklRequests.pollToken("dev")] {
            #expect(SimklRequests.authorized(login, token: "tok").value(forHTTPHeaderField: "Authorization") == nil)
        }
    }

    @Test func simklDeviceCodeRequest() throws {
        let request = SimklRequests.authorized(SimklRequests.deviceCode(), token: nil)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/oauth2/device")
        #expect(try json(request) as? [String: String] == ["client_id": SimklRequests.clientID])
        let code = try SimklRequests.parseDeviceCode(Data(#"""
        {"device_code":"dev","user_code":"ZGAP-KDGG","verification_uri":"https://simkl.com/pin",
         "verification_uri_complete":"https://simkl.com/pin?user_code=ZGAP-KDGG","expires_in":900,"interval":5}
        """#.utf8))
        #expect(code == SimklDeviceCode(
            deviceCode: "dev",
            userCode: "ZGAP-KDGG",
            verificationURL: "https://simkl.com/pin?user_code=ZGAP-KDGG",
            expiresIn: 900,
            interval: 5
        ))
        let plain = try SimklRequests.parseDeviceCode(Data(#"{"device_code":"d","user_code":"AB"}"#.utf8))
        #expect(plain.verificationURL == "https://simkl.com/pin")
        #expect(throws: TrackerError.self) {
            try SimklRequests.parseDeviceCode(Data(#"{"error":"unauthorized_client","message":"no"}"#.utf8))
        }
    }

    @Test func simklDevicePoll() throws {
        let request = SimklRequests.pollToken("dev")
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/oauth2/token")
        #expect(try json(request) as? [String: String] == [
            "client_id": SimklRequests.clientID,
            "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
            "device_code": "dev",
        ])
        func poll(_ body: String, _ status: Int = 400) throws -> SimklRequests.PollResult {
            try SimklRequests.parsePoll(Data(body.utf8), status: status)
        }
        #expect(try poll(#"{"access_token":"t","token_type":"bearer","scope":"public"}"#, 200) == .token("t"))
        #expect(try poll(#"{"error":"authorization_pending","error_description":"waiting"}"#) == .pending)
        #expect(try poll(#"{"error":"slow_down"}"#) == .slowDown)
        #expect(try poll(#"{"error":"expired_token"}"#) == .expired)
        #expect(try poll(#"{"error":"access_denied"}"#) == .denied)
        #expect(throws: TrackerError.self) { try poll(#"{"error":"invalid_client"}"#) }
    }

    @Test func simklWatchedAndHistory() throws {
        let watched = try #require(SimklRequests.parseWatched(Data("""
        [{"simkl": 17465, "list": "watching", "episodes_to_be_aired": 0,
          "seasons": [{"number": 1, "episodes": [{"number": 1, "watched": true, "aired": true},
                                                 {"number": 2, "watched": false, "aired": true}]}]}]
        """.utf8), kind: .tv))
        #expect(watched.aired == [1001, 1002])
        let entry = try #require(SimklRequests.entry(watched, kind: .tv, title: ""))
        #expect(entry.progress == 1001)
        #expect(entry.totalEpisodes == 1002)
        #expect(entry.status == .watching)
        #expect(entry.score == -1)
        let body = try json(SimklRequests.addHistory(.tv, simklID: 17465, codes: [1002], status: nil, watchedAt: nil))
        let show = try #require((body["shows"] as? [[String: Any]])?.first)
        #expect((show["seasons"] as? [[String: Any]])?.first?["number"] as? Int == 1)
        #expect(SimklRequests.listName(.onHold, kind: .movie) == "plantowatch")
        #expect(SimklRequests.kind(ofURL: SimklRequests.webURL(kind: .movie, simklID: 5)) == .movie)
    }
}

/// The manager with a fake Trakt: kind scoping, season codes from the player, the movie play.
@MainActor
struct TVTrackingManagerTests {
    let database: AppDatabase
    let manager: MediaTrackingManager
    let showID: Int64
    let movieID: Int64
    let saved: SavedTracks

    @MainActor
    final class SavedTracks {
        var tracks: [MediaTrackRecord] = []
        var plays = 0
        var scrobbles: [ScrobbleAction] = []
    }

    init() async throws {
        database = try AppDatabase.inMemory()
        let saved = SavedTracks()
        self.saved = saved
        var service = AnimeTrackerService(
            isLoggedIn: { $0 == .trakt || $0 == .aniList },
            search: { _, _ in [] },
            findEntry: { _, _ in nil },
            entry: { _ in nil },
            save: { track in
                saved.tracks.append(track)
                return (track, 5000)
            },
            remove: { _ in },
            list: { _ in [] },
            mappings: { _ in nil },
            aniListAnime: { _, _ in nil },
            aniListScoreFormat: { .point100 }
        )
        service.tv.lookup = { tracker, kind, ids in
            ids["imdb"] == "tt0944947" ? TrackerMedia(
                tracker: tracker, id: 1390, title: "", cover: nil, format: "TV", status: nil, chapters: nil,
                summary: nil, url: TraktRequests.webURL(kind: kind, slug: "1390")
            ) : nil
        }
        service.tv.addPlay = { _ in saved.plays += 1 }
        service.tv.scrobble = { _, action, _, _ in saved.scrobbles.append(action) }
        let defaults = try #require(UserDefaults(suiteName: "tv-tracking-\(UUID().uuidString)"))
        manager = MediaTrackingManager(
            database: database, service: service, store: MediaTrackSyncStore(defaults: nil), defaults: defaults
        )
        manager.now = { 1000 }
        let show = try await database.networkToLocalMedia(MediaRecord(
            kind: .tv, sourceID: MediaRecord.stremioSourceID, url: "series/tt0944947", title: "Game of Thrones"
        ))
        showID = try #require(show.id)
        let movie = try await database.networkToLocalMedia(MediaRecord(
            kind: .movie, sourceID: MediaRecord.stremioSourceID, url: "movie/tt0111161", title: "Shawshank"
        ))
        movieID = try #require(movie.id)
    }

    private func link(_ mediaID: Int64, tracker: TrackerID, status: AnimeStatus, progress: Double, url: String)
        async throws {
        var track = MediaTrackRecord(mediaID: mediaID, trackerID: tracker.rawValue, remoteID: 1390)
        track.status = status.rawValue
        track.lastEpisodeSeen = progress
        track.remoteURL = url
        try await database.saveMediaTrack(track)
    }

    @Test func scopedTracksIgnoreAWrongKindLink() async throws {
        try await link(showID, tracker: .aniList, status: .watching, progress: 3, url: "")
        try await link(showID, tracker: .trakt, status: .watching, progress: 1001, url: "https://trakt.tv/shows/1")
        #expect(await manager.tracks(mediaID: showID).map(\.trackerID) == [7701])
        #expect(await manager.trackedCount(mediaID: showID) == 1)
        #expect(try await database.mediaTracks(mediaID: showID).count == 2)
        #expect(manager.loggedInTrackers(for: .tv) == [.trakt])
        #expect(manager.loggedInTrackers(for: .anime) == [.aniList])
    }

    @Test func watchedEpisodeSendsTheSeasonCode() async throws {
        try await link(showID, tracker: .trakt, status: .watching, progress: 1001, url: "https://trakt.tv/shows/1")
        await manager.episodeWatched(mediaID: showID, sourceNumber: 2, season: 1, incognito: false)
        #expect(saved.tracks.last?.progress == 1002)
        #expect(manager.toasts.toasts.first?.message == "Trakt updated · S1E2")
    }

    @Test func rewatchedMovieAddsAPlay() async throws {
        try await link(movieID, tracker: .trakt, status: .completed, progress: 1, url: "https://trakt.tv/movies/1")
        await manager.episodeWatched(mediaID: movieID, sourceNumber: 1, incognito: false)
        #expect(saved.plays == 1)
        #expect(saved.tracks.isEmpty)
        #expect(manager.toasts.toasts.first?.message == "Trakt updated · Watched again")
    }

    @Test func autoBindLooksUpTheIMDbID() async throws {
        let bound = await manager.autoBind(mediaID: showID)
        #expect(bound == [.trakt])
        let track = try #require(await manager.tracks(mediaID: showID).first)
        #expect(track.remoteID == 1390)
        #expect(track.title == "Game of Thrones")
        #expect(try await database.externalIDs(mediaID: showID)["trakt"] == "1390")
    }

    @Test func bindingRefusesTheWrongKind() async {
        let media = TrackerMedia(
            tracker: .aniList, id: 1, title: "x", cover: nil, format: nil, status: nil, chapters: nil, summary: nil,
            url: ""
        )
        await #expect(throws: TrackerError.self) { try await manager.bind(media, mediaID: movieID) }
    }

    @Test func scrobblesOnlyInAlwaysAndNeverIncognito() async throws {
        try await link(showID, tracker: .trakt, status: .watching, progress: 1001, url: "https://trakt.tv/shows/1")
        await manager.scrobble(
            mediaID: showID,
            sourceNumber: 2,
            season: 1,
            action: .start,
            progress: 1,
            incognito: true
        )
        manager.updateMode = .ask
        await manager.scrobble(
            mediaID: showID,
            sourceNumber: 2,
            season: 1,
            action: .start,
            progress: 1,
            incognito: false
        )
        #expect(saved.scrobbles.isEmpty)
        manager.updateMode = .always
        await manager.scrobble(
            mediaID: showID,
            sourceNumber: 2,
            season: 1,
            action: .start,
            progress: 1,
            incognito: false
        )
        #expect(saved.scrobbles == [.start])
    }
}
