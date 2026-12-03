import Foundation
import MangaData
import MediaCore
import MediaRuntime
import Testing
@testable import Tachiyomi

/// Anime tracking: the status rules, episode numbers, catch-up, merge, scores, the retry queue, and the manager's
/// send / Undo / auto-bind / pull with a fake tracker.
struct MediaTrackRulesTests {
    private func track(
        _ status: AnimeStatus,
        progress: Double = 0,
        total: Int = 12,
        tracker: TrackerID = .aniList
    ) -> MediaTrackRecord {
        var track = MediaTrackRecord(mediaID: 1, trackerID: tracker.rawValue, remoteID: 21)
        track.status = status.stored(for: tracker)
        track.lastEpisodeSeen = progress
        track.totalEpisodes = total
        return track
    }

    @Test func firstEpisodeStartsWatchingWithAStartDate() throws {
        let updated = try #require(MediaTrackRules.afterWatching(
            track(.planToWatch),
            episode: 1,
            airing: nil,
            now: 500
        ))
        #expect(updated.animeStatus == .watching)
        #expect(updated.progress == 1)
        #expect(updated.startDate == 500)
    }

    @Test func onlyForward() {
        #expect(MediaTrackRules.afterWatching(track(.watching, progress: 5), episode: 3, airing: nil, now: 1) == nil)
        #expect(MediaTrackRules.afterWatching(track(.watching, progress: 5), episode: 5, airing: nil, now: 1) == nil)
        let ahead = MediaTrackRules.afterWatching(track(.watching, progress: 5), episode: 7, airing: nil, now: 1)
        #expect(ahead?.progress == 7)
    }

    @Test func lastEpisodeOfAFinishedShowCompletes() throws {
        let done = try #require(MediaTrackRules.afterWatching(
            track(.watching, progress: 11), episode: 12, airing: false, now: 900
        ))
        #expect(done.animeStatus == .completed)
        #expect(done.finishDate == 900)
        let airing = try #require(MediaTrackRules.afterWatching(
            track(.watching, progress: 11), episode: 12, airing: true, now: 900
        ))
        #expect(airing.animeStatus == .watching)
        #expect(airing.finishDate == 0)
    }

    @Test func watchingAgainAfterCompletedRewatches() throws {
        let rewatch = try #require(MediaTrackRules.afterWatching(
            track(.completed, progress: 12, tracker: .myAnimeList), episode: 1, airing: false, now: 1
        ))
        #expect(rewatch.animeStatus == .rewatching)
        #expect(rewatch.status == 6)
        #expect(rewatch.progress == 1)
        #expect(MediaTrackRules
            .afterWatching(track(.completed, progress: 12), episode: 12, airing: false, now: 1) == nil)
        let finished = try #require(MediaTrackRules.afterWatching(
            track(.rewatching, progress: 11), episode: 12, airing: false, now: 1
        ))
        #expect(finished.animeStatus == .completed)
    }

    @Test func specialsAreNeverSent() {
        #expect(MediaTrackRules.trackerEpisode(sourceNumber: 12.5, mapper: nil, entryCount: 24) == nil)
        #expect(MediaTrackRules.trackerEpisode(sourceNumber: 0, mapper: nil, entryCount: 24) == nil)
        #expect(MediaTrackRules.trackerEpisode(sourceNumber: 30, mapper: nil, entryCount: 24) == nil)
        #expect(MediaTrackRules.trackerEpisode(sourceNumber: 3, mapper: nil, entryCount: 0) == 3)
        let json = Data("""
        {"episodeCount": 12, "episodes": {"1": {"seasonNumber": 2, "episodeNumber": 1, "absoluteEpisodeNumber": 25},
         "S1": {"seasonNumber": 0, "episodeNumber": 1}}}
        """.utf8)
        let mapper = try? EpisodeMapper(aniZipJSON: json)
        #expect(MediaTrackRules.trackerEpisode(sourceNumber: 25, mapper: mapper, entryCount: 12) == 1)
        #expect(MediaTrackRules.trackerEpisode(sourceNumber: 1, mapper: mapper, entryCount: 12) == 1)
        #expect(MediaTrackRules.trackerEpisode(sourceNumber: 5, mapper: mapper, entryCount: 12) == nil)
    }

    @Test func catchUpMarksUnwatchedEpisodesUpToTheTracker() {
        let episodes = (1 ... 10).map { number -> MediaEpisodeRecord in
            var episode = MediaEpisodeRecord(
                mediaID: 1,
                url: "/\(number)",
                name: "E\(number)",
                episodeNumber: Double(number)
            )
            episode.id = Int64(number)
            episode.seen = number <= 2
            return episode
        }
        var special = MediaEpisodeRecord(mediaID: 1, url: "/s", name: "Recap", episodeNumber: 6.5)
        special.id = 99
        let catchUp = MediaTrackRules.catchUp(
            episodes: episodes + [special], remoteProgress: 7, mapper: nil, entryCount: 12
        )
        #expect(catchUp?.episodeIDs == [3, 4, 5, 6, 7])
        #expect(MediaTrackRules.catchUp(episodes: episodes, remoteProgress: 2, mapper: nil, entryCount: 12) == nil)
        #expect(MediaTrackRules.catchUpMessage(tracker: .aniList, progress: 7)
            == "AniList says you're at E7. Mark 1–7 watched?")
    }

    @Test func newerSideWinsTheMerge() {
        let local = track(.watching, progress: 5)
        var remote = RemoteAnimeEntry(
            tracker: .aniList, remoteID: 21, animeID: 21, libraryID: 3, title: "X", progress: 8, totalEpisodes: 12,
            status: .watching, score: 0, startDate: 0, finishDate: 0, updatedAt: 2000, url: ""
        )
        guard case let .takeRemote(taken) = MediaTrackRules.merge(
            local: local, localUpdatedAt: 1000, lastSyncedAt: 900, remote: remote
        ) else {
            Issue.record("expected the tracker's copy")
            return
        }
        #expect(taken.progress == 8)
        #expect(MediaTrackRules
            .merge(local: local, localUpdatedAt: 3000, lastSyncedAt: 900, remote: remote) == .pushLocal)
        remote.progress = 5
        remote.libraryID = nil
        remote.title = ""
        #expect(MediaTrackRules.merge(local: local, localUpdatedAt: 3000, lastSyncedAt: 900, remote: remote) == .same)
    }

    @Test func newestScoreGoesToTheOtherTrackers() {
        var aniList = track(.watching, tracker: .aniList)
        aniList.score = 8
        var mal = track(.watching, tracker: .myAnimeList)
        mal.score = 6
        let pushes = MediaTrackRules.scorePushes(
            [aniList, mal],
            updatedAt: [TrackerID.aniList.rawValue: 2000, TrackerID.myAnimeList.rawValue: 1000]
        ) { TrackerScoreScale($0, aniListFormat: .point100) }
        #expect(pushes.count == 1)
        #expect(pushes.first?.trackerID == TrackerID.myAnimeList.rawValue)
        #expect(pushes.first?.score == 8)
    }

    @Test func retryQueueBacksOff() {
        var queue = MediaTrackRetryQueue()
        queue.failed(mediaID: 1, trackerID: 2, now: 0)
        #expect(queue.item(mediaID: 1, trackerID: 2)?.nextAttemptAt == 30000)
        queue.failed(mediaID: 1, trackerID: 2, now: 30000)
        #expect(queue.item(mediaID: 1, trackerID: 2)?.nextAttemptAt == 90000)
        #expect(queue.due(now: 60000).isEmpty)
        #expect(queue.due(now: 90000).count == 1)
        #expect(MediaTrackRetryQueue.delay(afterAttempts: 30) == MediaTrackRetryQueue.maxDelay)
        queue.remove(mediaID: 1, trackerID: 2)
        #expect(queue.items.isEmpty)
    }

    @Test func failuresAreClassified() {
        #expect(MediaTrackFailure(TrackerError.api("Talking to AniList failed: you're offline.")) == .transient(
            "Talking to AniList failed: you're offline."
        ))
        #expect(MediaTrackFailure(TrackerError.api("MyAnimeList returned HTTP 400")) == .rejected(
            "MyAnimeList returned HTTP 400"
        ))
        if case .login = MediaTrackFailure(TrackerError.loginExpired(.aniList)) {} else {
            Issue.record("expected a login failure")
        }
    }

    @Test func importMatchesYearAndMALID() {
        let entry = RemoteAnimeEntry(
            tracker: .aniList, remoteID: 1, animeID: 1, title: "Sousou no Frieren", progress: 0, totalEpisodes: 28,
            status: .watching, score: 0, startDate: 0, finishDate: 0, updatedAt: 0, url: "", malID: 52991,
            altTitles: ["Frieren: Beyond Journey's End"], year: 2023
        )
        func item(_ title: String, year: String) -> AnimeImportLogic.Candidate {
            AnimeImportLogic.Candidate(
                sourceID: 1, item: MediaItem(json: .object([
                    "title": .string(title),
                    "url": .string("/\(title)"),
                    "year": .string(year),
                ]))
            )
        }
        let ranked = AnimeImportLogic.ranked(for: entry, among: [
            item("Sousou no Frieren", year: "2010"),
            item("Frieren: Beyond Journey's End", year: "2024"),
            item("Naruto", year: "2023"),
        ])
        #expect(ranked.map(\.0.item.title) == ["Frieren: Beyond Journey's End"])
        #expect(AnimeImportLogic.malAgrees(entry: entry, sourceMalID: 52991))
        #expect(!AnimeImportLogic.malAgrees(entry: entry, sourceMalID: 1))
        #expect(AnimeImportLogic.malAgrees(entry: entry, sourceMalID: nil))
    }

    @MainActor @Test func toastWordingMerges() {
        #expect(MediaTrackRules
            .updatedMessage([.aniList], episode: 5, completed: false) == "AniList updated · Episode 5")
        #expect(MediaTrackRules.updatedMessage([.aniList, .myAnimeList], episode: 12, completed: true)
            == "AniList & MyAnimeList updated · Episode 12 · Completed")
        #expect(MediaTrackingStrip.chipText(track(.watching, progress: 5, total: 28), scoreLabel: "★8")
            == "Watching · 5/28 · ★8")
    }
}

/// A tracker that records what it was sent.
@MainActor
final class FakeAnimeTracker {
    var remote: [Int: RemoteAnimeEntry] = [:]
    var saved: [MediaTrackRecord] = []
    var failNext: Error?
    var mappings: AniZipMappings?
    var aniList: AniListAnime?

    func service() -> AnimeTrackerService {
        AnimeTrackerService(
            isLoggedIn: { $0 == .aniList || $0 == .myAnimeList },
            search: { _, _ in [] },
            findEntry: { [unowned self] _, tracker in remote[tracker.rawValue] },
            entry: { [unowned self] track in remote[track.trackerID] },
            save: { [unowned self] track in
                if let error = failNext {
                    failNext = nil
                    throw error
                }
                saved.append(track)
                var stored = track
                stored.libraryID = stored.libraryID ?? 55
                return (stored, 5000)
            },
            remove: { _ in },
            list: { _ in [] },
            mappings: { [unowned self] _ in mappings },
            aniListAnime: { [unowned self] _, _ in aniList },
            aniListScoreFormat: { .point100 }
        )
    }
}

@MainActor
struct MediaTrackingManagerTests {
    let database: AppDatabase
    let fake = FakeAnimeTracker()
    let manager: MediaTrackingManager
    let mediaID: Int64

    init() async throws {
        database = try AppDatabase.inMemory()
        let defaults = try #require(UserDefaults(suiteName: "media-tracking-\(UUID().uuidString)"))
        manager = MediaTrackingManager(
            database: database, service: fake.service(), store: MediaTrackSyncStore(defaults: nil), defaults: defaults
        )
        manager.now = { 1000 }
        let media = try await database.networkToLocalMedia(MediaRecord(sourceID: 7, url: "/frieren", title: "Frieren"))
        mediaID = try #require(media.id)
        let episodes = (1 ... 12).map { MediaEpisodeRecord(
            mediaID: 0,
            url: "/e\($0)",
            name: "E\($0)",
            episodeNumber: Double($0)
        ) }
        _ = try await database.syncEpisodes(episodes, mediaID: mediaID)
    }

    private func link(progress: Double = 0, status: AnimeStatus = .planToWatch) async throws {
        var track = MediaTrackRecord(mediaID: mediaID, trackerID: TrackerID.aniList.rawValue, remoteID: 21)
        track.libraryID = 3
        track.totalEpisodes = 12
        track.lastEpisodeSeen = progress
        track.status = status.stored(for: .aniList)
        try await database.saveMediaTrack(track)
    }

    private func aniListTrack() async -> MediaTrackRecord? {
        await manager.tracks(mediaID: mediaID).first { $0.trackerID == TrackerID.aniList.rawValue }
    }

    @Test func watchedEpisodeIsSentWithAToastAndUndoRestores() async throws {
        try await link()
        await manager.episodeWatched(mediaID: mediaID, sourceNumber: 1, incognito: false)
        #expect(fake.saved.last?.progress == 1)
        #expect(fake.saved.last?.animeStatus == .watching)
        let toast = try #require(manager.toasts.toasts.first)
        #expect(toast.message == "AniList updated · Episode 1")
        #expect(toast.actionTitle == "Undo")
        await manager.toasts.perform(toast.id)
        let restored = await aniListTrack()
        #expect(restored?.animeStatus == .planToWatch)
        #expect(restored?.progress == 0)
        #expect(fake.saved.last?.startDate == -1)
        #expect(restored?.startDate == 0)
    }

    @Test func incognitoAndNeverSendNothing() async throws {
        try await link()
        await manager.episodeWatched(mediaID: mediaID, sourceNumber: 1, incognito: true)
        manager.updateMode = .never
        await manager.episodeWatched(mediaID: mediaID, sourceNumber: 2, incognito: false)
        #expect(fake.saved.isEmpty)
        #expect(await aniListTrack()?.progress == 0)
    }

    @Test func askModeWaitsForTheButton() async throws {
        try await link()
        manager.updateMode = .ask
        await manager.episodeWatched(mediaID: mediaID, sourceNumber: 3, incognito: false)
        #expect(fake.saved.isEmpty)
        let toast = try #require(manager.toasts.toasts.first)
        #expect(toast.message == "Update AniList to episode 3?")
        await manager.toasts.perform(toast.id)
        #expect(fake.saved.last?.progress == 3)
    }

    @Test func offlineFailureIsQueuedAndRetried() async throws {
        try await link(progress: 2, status: .watching)
        fake.failNext = TrackerError.api("Talking to AniList failed: you're offline.")
        await manager.episodeWatched(mediaID: mediaID, sourceNumber: 3, incognito: false)
        #expect(manager.state(mediaID: mediaID, trackerID: 2) == .queued)
        #expect(manager.toasts.toasts.last?.persistent == true)
        #expect(await aniListTrack()?.progress == 3)
        manager.now = { 1000 + MediaTrackRetryQueue.baseDelay }
        await manager.processQueue()
        #expect(fake.saved.last?.progress == 3)
        #expect(manager.state(mediaID: mediaID, trackerID: 2) == .synced)
    }

    @Test func autoBindUsesTheSourceIDs() async throws {
        try await database.setExternalIDs(mediaID: mediaID, ["mal": "52991"])
        let data = Data("""
        {"id": 154587, "idMal": 52991, "title": {"userPreferred": "Frieren"}, "episodes": 28, "status": "FINISHED"}
        """.utf8)
        fake.aniList = try JSONDecoder().decode(AniListAnime.self, from: data)
        let bound = await manager.autoBind(mediaID: mediaID)
        #expect(bound == [.aniList, .myAnimeList])
        let tracks = await manager.tracks(mediaID: mediaID)
        #expect(tracks.map(\.remoteID).sorted() == [52991, 154_587])
        #expect(tracks.allSatisfy { $0.animeStatus == .planToWatch })
    }

    @Test func pullTakesTheNewerTrackerAndOffersCatchUp() async throws {
        try await link(progress: 2, status: .watching)
        fake.remote[TrackerID.aniList.rawValue] = RemoteAnimeEntry(
            tracker: .aniList, remoteID: 21, animeID: 21, libraryID: 3, title: "Frieren", progress: 7,
            totalEpisodes: 12, status: .watching, score: 0, startDate: 0, finishDate: 0, updatedAt: 4000, url: ""
        )
        await manager.pull(mediaID: mediaID, interactive: true)
        #expect(await aniListTrack()?.progress == 7)
        let offer = try #require(manager.catchUpOffers[mediaID])
        #expect(offer.episodeIDs.count == 7)
        #expect(offer.message == "AniList says you're at E7. Mark 1–7 watched?")
        #expect(await manager.acceptCatchUp(mediaID: mediaID) == 7)
        let seen = try await database.episodes(mediaID: mediaID).filter(\.seen).count
        #expect(seen == 7)
    }
}
