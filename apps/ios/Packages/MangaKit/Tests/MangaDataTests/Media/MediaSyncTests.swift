import Foundation
import GRDB
import Testing
@testable import MangaData

/// A device with media: its own database and a clock it sets by hand.
private struct MediaSyncDevice {
    let database: AppDatabase
    let device: SyncPositionDevice

    init(_ id: String, name: String) throws {
        database = try .inMemory()
        device = SyncPositionDevice(id: id, name: name)
    }

    func at(_ time: Millis) async throws {
        try await database.writer.write { try $0.execute(sql: "UPDATE sync_flags SET clock = ?", arguments: [time]) }
    }

    @discardableResult
    func addShow(_ url: String = "/a/1", episodes: Int = 3, favorite: Bool = true) async throws -> Int64 {
        let media = try await database.networkToLocalMedia(MediaRecord(sourceID: 9, url: url, title: "Show \(url)"))
        let id = try #require(media.id)
        try await database.syncEpisodes(
            (1 ... episodes).map { MediaEpisodeRecord(
                mediaID: id,
                url: "\(url)/e/\($0)",
                name: "E\($0)",
                episodeNumber: Double($0)
            ) },
            mediaID: id
        )
        if favorite {
            try await database.setMediaFavorite(mediaID: id, true, now: 1000)
        }
        return id
    }

    func mediaID(_ url: String = "/a/1") async throws -> Int64? {
        try await database.media(sourceID: 9, url: url)?.id
    }

    func episode(_ number: Int, show: String = "/a/1") async throws -> MediaEpisodeRecord? {
        guard let id = try await mediaID(show) else { return nil }
        return try await database.episodes(mediaID: id).first { $0.url == "\(show)/e/\(number)" }
    }

    func episodeID(_ number: Int, show: String = "/a/1") async throws -> Int64 {
        try #require(try await episode(number, show: show)?.id)
    }

    func changeCount() async throws -> Int {
        try await database.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM media_sync_changes") ?? 0 }
    }

    @discardableResult
    func sync(with others: MediaSyncDevice...) async throws -> MediaSyncApplyReport {
        var snapshots: [MediaSyncSnapshot] = []
        for other in others {
            try await snapshots.append(other.database.mediaSyncSnapshot(device: other.device))
        }
        return try await database.applyMediaSync(snapshots, device: device).report
    }
}

struct MediaSyncTests {
    private let phone: MediaSyncDevice
    private let tablet: MediaSyncDevice

    init() throws {
        phone = try MediaSyncDevice("P", name: "iPhone")
        tablet = try MediaSyncDevice("T", name: "iPad")
    }

    @Test func libraryAndWatchStateReachAnotherDevice() async throws {
        try await phone.at(1000)
        let id = try await phone.addShow()
        try await phone.database.setExternalIDs(mediaID: id, ["mal": "21"])
        try await phone.at(2000)
        try await phone.database.saveProgress(
            episodeID: phone.episodeID(1),
            MediaProgress(positionMs: 1_400_000, durationMs: 1_440_000, watchedMs: 600_000, markSeen: true),
            at: 2000
        )
        try await phone.database.saveProgress(
            episodeID: phone.episodeID(2),
            MediaProgress(positionMs: 751_000, durationMs: 1_440_000, watchedMs: 300_000),
            at: 2100
        )

        let report = try await tablet.sync(with: phone)
        #expect(report.mediaAdded == 1)
        let tabletID = try #require(try await tablet.mediaID())
        #expect(try await tablet.database.media(id: tabletID)?.favorite == true)
        #expect(try await tablet.database.externalIDs(mediaID: tabletID)["mal"] == "21")
        let first = try #require(try await tablet.episode(1))
        #expect(first.seen)
        let second = try #require(try await tablet.episode(2))
        #expect(second.positionMs == 751_000)
        #expect(second.durationMs == 1_440_000)
        #expect(try await tablet.database.recentMediaHistory().first?.episode.url == "/a/1/e/2")

        // The position carries the phone as its device: "Continue at 12:31 · iPhone".
        let position = try #require(try await tablet.database.latestWatchPosition(mediaID: tabletID))
        #expect(position.positionMs == 751_000)
        #expect(position.device == SyncPositionDevice(id: "P", name: "iPhone"))
        // On the phone itself the position is its own.
        #expect(try await phone.database.latestWatchPosition(mediaID: id)?.device == nil)
    }

    @Test func aLaterLowerPositionWins() async throws {
        try await phone.at(1000)
        try await phone.addShow()
        try await tablet.sync(with: phone)
        try await phone.at(2000)
        try await phone.database.saveProgress(
            episodeID: phone.episodeID(1),
            MediaProgress(positionMs: 1_200_000, durationMs: 1_440_000)
        )
        try await tablet.sync(with: phone)
        // Watching again from the start on the tablet, later: the lower position wins everywhere.
        try await tablet.at(3000)
        try await tablet.database.saveProgress(
            episodeID: tablet.episodeID(1),
            MediaProgress(positionMs: 60000, durationMs: 1_440_000)
        )
        try await phone.sync(with: tablet)
        #expect(try await phone.episode(1)?.positionMs == 60000)
        let id = try #require(try await phone.mediaID())
        #expect(try await phone.database.latestWatchPosition(mediaID: id)?.device?.name == "iPad")
        // And the tablet keeps it after hearing back from the phone.
        try await tablet.sync(with: phone)
        #expect(try await tablet.episode(1)?.positionMs == 60000)
    }

    @Test func seenFromAnyDeviceLandsAndAnExplicitUnseenTravels() async throws {
        try await phone.at(1000)
        try await phone.addShow()
        try await tablet.at(1000)
        try await tablet.addShow(favorite: false)
        try await tablet.sync(with: phone)
        // Seen on the phone, untouched on the tablet: seen everywhere.
        try await phone.at(2000)
        try await phone.database.setSeen(episodeIDs: [phone.episodeID(2)], true)
        try await tablet.at(2500)
        try await tablet.database.setSeen(episodeIDs: [tablet.episodeID(3)], true)
        try await tablet.sync(with: phone)
        try await phone.sync(with: tablet)
        for device in [phone, tablet] {
            #expect(try await device.episode(2)?.seen == true)
            #expect(try await device.episode(3)?.seen == true)
        }
        // A later "mark unseen" on the tablet is a newer change and travels too.
        try await tablet.at(4000)
        try await tablet.database.setSeen(episodeIDs: [tablet.episodeID(2)], false)
        try await phone.sync(with: tablet)
        #expect(try await phone.episode(2)?.seen == false)
    }

    @Test func applyingDoesNotEchoAsLocalChanges() async throws {
        try await phone.at(1000)
        let id = try await phone.addShow()
        try await phone.at(2000)
        try await phone.database.saveProgress(
            episodeID: phone.episodeID(1),
            MediaProgress(positionMs: 5000, durationMs: 10000)
        )
        try await tablet.at(9000)
        try await tablet.sync(with: phone)
        // Everything landed with the phone's times, not the tablet's clock.
        let stamps = try await tablet.database.writer.read { db in
            try Millis.fetchAll(db, sql: "SELECT updated_at FROM media_sync_changes")
        }
        #expect(!stamps.isEmpty)
        #expect(stamps.allSatisfy { $0 < 9000 })
        // Syncing again changes nothing and the two snapshots agree.
        let again = try await tablet.sync(with: phone)
        #expect(again.total == 0)
        let phoneSnapshot = try await phone.database.mediaSyncSnapshot(device: phone.device)
        let tabletSnapshot = try await tablet.database.mediaSyncSnapshot(device: tablet.device)
        #expect(phoneSnapshot.media.map(\.episodes) == tabletSnapshot.media.map(\.episodes))
        #expect(phoneSnapshot.media.map(\.library) == tabletSnapshot.media.map(\.library))
        _ = id
    }

    @Test func removalsAndCategoriesTravel() async throws {
        try await phone.at(1000)
        let id = try await phone.addShow()
        let category = try await phone.database.createMediaCategory(named: "Airing")
        try await phone.database.setMediaCategories(mediaID: id, [#require(category.id)])
        var track = MediaTrackRecord(mediaID: id, trackerID: 2, remoteID: 555, title: "Show")
        track.lastEpisodeSeen = 4
        try await phone.database.saveMediaTrack(track)
        try await tablet.sync(with: phone)
        let tabletID = try #require(try await tablet.mediaID())
        #expect(try await tablet.database.mediaCategories().map(\.name) == ["Airing"])
        #expect(try await tablet.database.mediaCategoryIDs(mediaID: tabletID).count == 1)
        #expect(try await tablet.database.mediaTracks(mediaID: tabletID).first?.lastEpisodeSeen == 4)

        try await phone.at(3000)
        try await phone.database.setMediaFavorite(mediaID: id, false)
        try await phone.database.deleteMediaTrack(mediaID: id, trackerID: 2)
        try await tablet.sync(with: phone)
        #expect(try await tablet.database.media(id: tabletID)?.favorite == false)
        #expect(try await tablet.database.mediaTracks(mediaID: tabletID).isEmpty)
    }

    @Test func mergeIsOrderIndependentAndKeepsTheWinningDevice() {
        let key = MediaSyncKey(source: 1, url: "/x")
        func entry(position: Int, at time: Millis, device: String, seen: Bool, seenAt: Millis) -> MediaSyncSnapshot {
            var episode = MediaSyncEpisode(url: "/x/1")
            episode.position = Stamped(position, at: time)
            episode.positionDevice = SyncPositionDevice(id: device, name: device)
            episode.seen = Stamped(seen, at: seenAt)
            var media = MediaSyncEntry(key: key)
            media.episodes = [episode]
            return MediaSyncSnapshot(media: [media])
        }
        let early = entry(position: 900_000, at: 100, device: "A", seen: true, seenAt: 100)
        let late = entry(position: 30000, at: 200, device: "B", seen: false, seenAt: 0)
        let forward = MediaSyncMerge.merge([early, late]).snapshot
        let backward = MediaSyncMerge.merge([late, early]).snapshot
        #expect(forward == backward)
        let merged = forward.media[0].episodes[0]
        #expect(merged.position.value == 30000)
        #expect(merged.positionDevice?.id == "B")
        // Seen on A, never touched on B: seen.
        #expect(merged.seen.value)
        #expect(MediaSyncMerge.merge([forward]).snapshot == forward)
    }

    @Test func snapshotRoundTripsThroughJSON() throws {
        var episode = MediaSyncEpisode(url: "/x/1")
        episode.info = MediaSyncEpisodeInfo(name: "Pilot", number: 1, season: 1)
        episode.position = Stamped(751_000, at: 5)
        episode.positionDevice = SyncPositionDevice(id: "A", name: "iPad")
        episode.durationMs = 1_440_000
        episode.lastSeen = 5
        var media = MediaSyncEntry(key: MediaSyncKey(source: 3, url: "/x"))
        media.kind = 1
        media.title = "X"
        media.externalIDs = ["imdb": "tt1"]
        media.library = Stamped(SyncLibraryState(favorite: true, dateAdded: 4), at: 4)
        media.tracks = [MediaSyncTrack(trackerID: 9, link: Stamped(MediaSyncTrackLink(remoteID: 7, title: "X"), at: 4))]
        media.episodes = [episode]
        let snapshot = MediaSyncSnapshot(
            categories: [SyncCategory(id: "c1", name: Stamped("Airing", at: 2))],
            media: [media]
        )
        let data = try JSONEncoder().encode(snapshot)
        #expect(try JSONDecoder().decode(MediaSyncSnapshot.self, from: data) == snapshot)
    }
}
