import Foundation
import GRDB
import Testing
@testable import MangaData

struct MediaSchemaTests {
    @Test func mediaMigrationsRunLastAndCreateTheTables() async throws {
        let database = try AppDatabase.inMemory()
        let applied = try await database.writer.read { try Schema.migrator().appliedIdentifiers($0) }
        #expect(applied.contains("v100-media-core"))
        #expect(applied.contains("v101-media-sources"))
        let tables = try await database.writer.read { db in
            try Set(String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'"))
        }
        let media: Set = [
            "media", "media_external_id", "media_episode", "media_history", "media_category",
            "media_categories", "media_track", "stremio_addon", "media_source_repo", "media_mapping",
        ]
        #expect(media.isSubset(of: tables))
    }

    /// The manga tables are exactly what the migrations before media made.
    @Test func mangaTablesAreUntouched() async throws {
        let full = try AppDatabase.inMemory()
        let queue = try DatabaseQueue()
        // The last migration registered before media (the title_alias cache after it is left out).
        try Schema.migrator().migrate(queue, upTo: "habits-reading-log")
        let query = "SELECT name || ' ' || COALESCE(sql, '') FROM sqlite_master WHERE tbl_name NOT LIKE 'media%' "
            + "AND tbl_name NOT LIKE 'stremio%' AND tbl_name != 'title_alias' AND name NOT LIKE 'cloud%' "
            + "AND tbl_name NOT LIKE 'novel%' AND name NOT LIKE 'novel%' "
            + "AND name != 'grdb_migrations' ORDER BY name"
        let before = try await queue.read { try String.fetchAll($0, sql: query) }
        let after = try await full.writer.read { try String.fetchAll($0, sql: query) }
        #expect(!before.isEmpty)
        #expect(before == after)
    }

    @Test func sourceAndURLAreUnique() async throws {
        let database = try AppDatabase.inMemory()
        _ = try await database.save(MediaRecord(sourceID: 1, url: "/a", title: "A"))
        await #expect(throws: (any Error).self) {
            _ = try await database.save(MediaRecord(sourceID: 1, url: "/a", title: "Again"))
        }
    }
}

struct MediaRepositoryTests {
    func entry(_ database: AppDatabase, kind: MediaKind = .anime, url: String = "/a") async throws -> Int64 {
        let media = try await database.networkToLocalMedia(MediaRecord(kind: kind, sourceID: 9, url: url, title: url))
        return try #require(media.id)
    }

    func episodes(_ count: Int) -> [MediaEpisodeRecord] {
        (1 ... count).map { MediaEpisodeRecord(mediaID: 0, url: "/e/\($0)", name: "E\($0)", episodeNumber: Double($0)) }
    }

    @Test func libraryCountsAndFiltersByKind() async throws {
        let database = try AppDatabase.inMemory()
        let anime = try await entry(database)
        let movie = try await entry(database, kind: .movie, url: "/m")
        _ = try await entry(database, url: "/not-in-library")
        let category = try await database.createMediaCategory(named: "Watching")
        try await database.setMediaFavorite(mediaID: anime, true, categories: [#require(category.id)], now: 50)
        try await database.setMediaFavorite(mediaID: movie, true)
        try await database.syncEpisodes(episodes(2), mediaID: anime, now: 90)
        try await database.syncEpisodes(episodes(3), mediaID: anime, now: 100)
        let first = try #require(try await database.episodes(mediaID: anime).first?.id)
        try await database.setSeen(episodeIDs: [first], true)

        let all = try await database.mediaLibrary()
        #expect(all.count == 2)
        let row = try #require(all.first { $0.id == anime })
        #expect(row.unseen == 2 && row.seen == 1 && row.totalEpisodes == 3)
        #expect(row.latestFetch == 100)
        // Only E3 came after the first sync and after the title was added.
        #expect(row.newEpisodes == 1)
        #expect(row.categoryIDs == [category.id])
        #expect(row.media.dateAdded == 50)
        #expect(try await database.mediaLibrary(kinds: [.movie]).map(\.id) == [movie])
    }

    @Test func updatesListRefreshFoundEpisodesOfLibraryEntries() async throws {
        let database = try AppDatabase.inMemory()
        let anime = try await entry(database)
        let other = try await entry(database, url: "/not-in-library")
        try await database.setMediaFavorite(mediaID: anime, true, now: 150)
        try await database.syncEpisodes(episodes(2), mediaID: anime, now: 100)
        try await database.syncEpisodes(episodes(3), mediaID: anime, now: 120) // before it was added
        try await database.syncEpisodes(episodes(4), mediaID: anime, now: 200)
        try await database.syncEpisodes(episodes(1), mediaID: other, now: 100)
        try await database.syncEpisodes(episodes(2), mediaID: other, now: 200)

        let updates = try await database.mediaEpisodeUpdates(since: 0)
        #expect(updates.map(\.episode.url) == ["/e/4"])
        #expect(updates.first?.media.id == anime)
        #expect(try await database.mediaEpisodeUpdates(since: 201).isEmpty)
        #expect(try await database.mediaEpisodeUpdates(since: 0, kinds: [.movie]).isEmpty)
    }

    @Test func syncEpisodesKeepsTheFirstOfARepeatedLink() async throws {
        let database = try AppDatabase.inMemory()
        let media = try await entry(database)
        // A source listing the same video twice used to fail the whole sync on the unique (media, url) index.
        let list = [
            MediaEpisodeRecord(mediaID: 0, url: "/movie", name: "Movie"),
            MediaEpisodeRecord(mediaID: 0, url: "/movie", name: "Movie (again)"),
            MediaEpisodeRecord(mediaID: 0, url: "/extra", name: "Extra"),
        ]
        try await database.syncEpisodes(list, mediaID: media, now: 100)
        try await database.syncEpisodes(list, mediaID: media, now: 200)
        let stored = try await database.episodes(mediaID: media)
        #expect(stored.map(\.url).sorted() == ["/extra", "/movie"])
        #expect(stored.first { $0.url == "/movie" }?.name == "Movie")
    }

    @Test func syncEpisodesKeepsStateAndDropsOnlyStatelessGoneEpisodes() async throws {
        let database = try AppDatabase.inMemory()
        let media = try await entry(database)
        // A first sync is never new.
        #expect(try await database.syncEpisodes(episodes(3), mediaID: media, now: 100) == 0)
        let stored = try await database.episodes(mediaID: media)
        try await database.saveProgress(
            episodeID: #require(stored[1].id),
            MediaProgress(positionMs: 5000, durationMs: 9000)
        )

        // The source now lists only episode 1 renamed, plus a new episode 4.
        var renamed = episodes(1)[0]
        renamed.name = "Pilot"
        let added = try await database.syncEpisodes(
            [renamed, MediaEpisodeRecord(mediaID: 0, url: "/e/4", name: "E4")],
            mediaID: media,
            now: 200
        )
        #expect(added == 1)
        let after = try await database.episodes(mediaID: media)
        #expect(Set(after.map(\.url)) == ["/e/1", "/e/2", "/e/4"]) // /e/2 has progress, /e/3 is gone
        #expect(after.first { $0.url == "/e/1" }?.name == "Pilot")
        #expect(after.first { $0.url == "/e/1" }?.dateFetch == 0)
        #expect(after.first { $0.url == "/e/4" }?.dateFetch == 200)
        #expect(after.first { $0.url == "/e/2" }?.positionMs == 5000)
    }

    @Test func progressHistoryAndContinueWatching() async throws {
        let database = try AppDatabase.inMemory()
        let one = try await entry(database, url: "/one")
        let two = try await entry(database, url: "/two")
        try await database.syncEpisodes(episodes(2), mediaID: one)
        try await database.syncEpisodes(episodes(1), mediaID: two)
        let oneEpisodes = try await database.episodes(mediaID: one).compactMap(\.id)
        let twoEpisode = try #require(try await database.episodes(mediaID: two).first?.id)

        try await database.saveProgress(episodeID: oneEpisodes[0], MediaProgress(
            positionMs: 1_300_000, durationMs: 1_440_000, watchedMs: 60000, markSeen: true
        ), at: 1000)
        try await database.saveProgress(episodeID: oneEpisodes[1], MediaProgress(
            positionMs: 30000, durationMs: 1_440_000, watchedMs: 30000
        ), at: 2000)
        try await database.saveProgress(episodeID: oneEpisodes[1], MediaProgress(
            positionMs: 60000, durationMs: 0, watchedMs: 30000
        ), at: 3000)
        try await database.saveProgress(episodeID: twoEpisode, MediaProgress(
            positionMs: 10, durationMs: 100, watchedMs: 10, markSeen: true
        ), at: 2500)

        let history = try await database.recentMediaHistory()
        #expect(history.map(\.media.id) == [one, two])
        let latest = try #require(history.first)
        #expect(latest.episode.id == oneEpisodes[1])
        #expect(latest.history.lastSeen == 3000)
        #expect(latest.history.watchDurationMs == 60000)
        #expect(latest.episode.durationMs == 1_440_000) // a zero duration doesn't erase it
        #expect(latest.remainingMs == 1_380_000)
        #expect(try await database.episode(id: oneEpisodes[0])?.seen == true)

        #expect(try await database.continueWatching().map(\.media.id) == [one])
        try await database.removeMediaHistory(mediaID: one)
        #expect(try await database.recentMediaHistory().map(\.media.id) == [two])
    }

    @Test func unseenResetsPositionAndBookmarks() async throws {
        let database = try AppDatabase.inMemory()
        let media = try await entry(database)
        try await database.syncEpisodes(episodes(1), mediaID: media)
        let id = try #require(try await database.episodes(mediaID: media).first?.id)
        try await database.saveProgress(episodeID: id, MediaProgress(positionMs: 500, durationMs: 1000, markSeen: true))
        try await database.setEpisodeBookmark(episodeIDs: [id], true)
        try await database.setSeen(episodeIDs: [id], false)
        let episode = try #require(try await database.episode(id: id))
        #expect(!episode.seen && episode.positionMs == 0 && episode.bookmark)
    }

    @Test func categoriesAndTracks() async throws {
        let database = try AppDatabase.inMemory()
        let media = try await entry(database)
        let watching = try await database.createMediaCategory(named: "Watching")
        let later = try await database.createMediaCategory(named: "Later")
        try await database.reorderMediaCategories([#require(later.id), #require(watching.id)])
        #expect(try await database.mediaCategories().map(\.name) == ["Later", "Watching"])
        try await database.setMediaCategories(mediaID: media, [#require(watching.id), #require(later.id)])
        #expect(try await database.mediaCategoryIDs(mediaID: media).count == 2)
        try await database.deleteMediaCategory(id: #require(later.id))
        #expect(try await database.mediaCategoryIDs(mediaID: media) == [watching.id])

        var track = MediaTrackRecord(mediaID: media, trackerID: BackupFieldPlan.TrackerID.aniList, remoteID: 21)
        track.lastEpisodeSeen = 3
        try await database.saveMediaTrack(track)
        track.lastEpisodeSeen = 4
        try await database.saveMediaTrack(track)
        try await database.saveMediaTrack(MediaTrackRecord(
            mediaID: media,
            trackerID: BackupFieldPlan.TrackerID.trakt,
            remoteID: 5
        ))
        let tracks = try await database.mediaTracks(mediaID: media)
        #expect(tracks.map(\.trackerID) == [2, 7701])
        #expect(tracks.first?.lastEpisodeSeen == 4)
        try await database.deleteMediaTrack(mediaID: media, trackerID: 7701)
        #expect(try await database.mediaTracks(mediaID: media).count == 1)
    }

    @Test func externalIDsAddonsReposAndMappings() async throws {
        let database = try AppDatabase.inMemory()
        let media = try await entry(database)
        try await database.setExternalIDs(mediaID: media, ["anilist": "21", "mal": "21"])
        try await database.setExternalIDs(mediaID: media, ["mal": "22"])
        #expect(try await database.externalIDs(mediaID: media) == ["anilist": "21", "mal": "22"])
        #expect(try await database.media(provider: "anilist", externalID: "21").map(\.id) == [media])

        try await database.saveStremioAddon(StremioAddonRecord(transportURL: "https://b", position: 1))
        try await database.saveStremioAddon(StremioAddonRecord(transportURL: "https://a", position: 0))
        #expect(try await database.stremioAddons().map(\.transportURL) == ["https://a", "https://b"])
        try await database.removeStremioAddon(transportURL: "https://a")
        try await database.saveMediaSourceRepo(MediaSourceRepoRecord(url: "https://r", kind: "zangetsu"))
        #expect(try await database.mediaSourceRepos().map(\.kind) == ["zangetsu"])

        try await database.saveMediaMapping(MediaMappingRecord(
            catalogProvider: "anilist", catalogID: "21", sourceID: 9, url: "/manual", manual: true
        ))
        try await database.saveMediaMapping(MediaMappingRecord(
            catalogProvider: "anilist", catalogID: "21", sourceID: 9, url: "/auto"
        ))
        #expect(try await database.mediaMappings(catalogProvider: "anilist", catalogID: "21").map(\.url) == ["/manual"])
    }
}
