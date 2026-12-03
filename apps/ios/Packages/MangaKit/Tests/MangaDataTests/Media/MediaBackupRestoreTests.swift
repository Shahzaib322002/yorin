import Foundation
import MangaCore
import Testing
@testable import MangaData

struct MediaBackupRestoreTests {
    /// A library with manga (as `BackupRestoreTests` builds it) and media of every kind.
    func populated() async throws -> AppDatabase {
        let database = try await BackupRestoreTests().populated()
        try await database.restore(Backup(
            anime: MediaFixtures.small().anime,
            animeCategories: MediaFixtures.small().animeCategories,
            extras: MediaFixtures.extras()
        ))
        return database
    }

    @Test func createEncodeDecodeRestoreRoundTrip() async throws {
        let original = try await populated()
        let backup = try await original.createBackup()
        #expect(backup.manga.count == 1)
        #expect(backup.anime.count == 4)
        let decoded = try Backup.decode(backup.encoded())
        #expect(decoded == backup)

        let fresh = try AppDatabase.inMemory()
        let result = try await fresh.restore(decoded)
        #expect(result.errors.isEmpty)
        #expect(result.mangaRestored == 1)
        #expect(result.mediaRestored == 4)
        #expect(result.mediaCategoriesCreated == 2)
        // Settings live in the app's preferences, so a backup only has those the app passes in.
        #expect(result.settings.isEmpty)
        #expect(try await fresh.library().count == 1)

        // Same insertion order, so the same local ids: the second backup equals the first.
        let again = try await fresh.createBackup()
        #expect(again.anime == backup.anime)
        #expect(again.extras == backup.extras)
        #expect(again.animeCategories.map(\.name) == backup.animeCategories.map(\.name))
    }

    @Test func restoredMediaLooksRight() async throws {
        let database = try await populated()
        let library = try await database.mediaLibrary()
        #expect(library.count == 4)
        let one = try #require(library.first { $0.media.url == "/anime/1" })
        let two = try #require(library.first { $0.media.url == "/anime/2" })
        #expect(two.media.parentID == one.media.id)
        #expect(two.media.seasonNumber == 2)
        #expect(one.media.year == 2023)
        #expect(one.categoryIDs.count == 1)
        #expect(two.categoryIDs.count == 2)
        #expect(try await database.externalIDs(mediaID: one.id) == ["anilist": "154587", "mal": "52991"])
        let episodes = try await database.episodes(mediaID: one.id)
        #expect(episodes.map(\.positionMs) == [1_400_000, 751_500])
        #expect(episodes.map(\.seasonNumber) == [1, 1])
        #expect(try await database.mediaTracks(mediaID: one.id).map(\.trackerID) == [1, 2])
        #expect(try await database.recentMediaHistory().first?.history.lastSeen == 1_700_000_400_000)
        let movie = try #require(library.first { $0.media.kind == .movie })
        #expect(movie.media.stremioRef == BackupStremioRef(type: "movie", id: "tt0000099"))
        #expect(try await database.stremioAddons().count == 2)
        #expect(try await database.mediaSourceRepos().count == 2)
    }

    @Test func mergeRules() async throws {
        let database = try await populated()
        var entry = MediaFixtures.frieren()
        // Episode 1 is seen here: a lower position from elsewhere doesn't matter.
        entry.episodes[0].seen = false
        entry.episodes[0].lastSecondSeen = 10
        // Episode 2: a higher position wins, a lower bookmark doesn't clear it.
        entry.episodes[1].lastSecondSeen = 900_000
        entry.episodes[1].bookmark = false
        entry.history = [BackupHistory(url: "/anime/1/ep/2", lastRead: 1, readDuration: 1)]
        entry.categories = [1]
        entry.tracking[0].lastEpisodeSeen = 2
        let cinemeta = BackupStremioAddon(transportURL: "https://v3-cinemeta.strem.io", position: 9)
        let result = try await database.restore(Backup(
            anime: [entry],
            animeCategories: [BackupCategory(name: "plan to watch", order: 1)],
            extras: ShioriExtras(stremioAddons: [cinemeta])
        ))
        #expect(result.mediaCategoriesCreated == 0)
        #expect(result.episodesAdded == 0)
        let one = try #require(try await database.media(sourceID: MediaFixtures.animeSource, url: "/anime/1")?.id)
        let episodes = try await database.episodes(mediaID: one)
        #expect(episodes[0].seen && episodes[0].positionMs == 1_400_000)
        #expect(episodes[1].positionMs == 900_000 && episodes[1].bookmark)
        #expect(try await database.recentMediaHistory().first?.history.lastSeen == 1_700_000_400_000)
        #expect(try await database.mediaCategoryIDs(mediaID: one).count == 2)
        #expect(try await database.mediaTracks(mediaID: one).first { $0.trackerID == 2 }?.lastEpisodeSeen == 2)
        #expect(try await database.stremioAddons().first?.position == 0) // installed add-ons stay as they are
    }

    @Test func onlyEpisodesWithStateUnlessFullLists() async throws {
        let database = try AppDatabase.inMemory()
        let media = try await database.networkToLocalMedia(MediaRecord(sourceID: 3, url: "/s", title: "S"))
        let id = try #require(media.id)
        try await database.setMediaFavorite(mediaID: id, true)
        try await database.syncEpisodes(
            (1 ... 5).map { MediaEpisodeRecord(mediaID: 0, url: "/s/\($0)", name: "E\($0)") },
            mediaID: id
        )
        let episodes = try await database.episodes(mediaID: id).compactMap(\.id)
        try await database.setSeen(episodeIDs: [episodes[0]], true)
        try await database.setEpisodeBookmark(episodeIDs: [episodes[1]], true)
        try await database.saveProgress(episodeID: episodes[2], MediaProgress(positionMs: 0, durationMs: 100), at: 5)

        let lean = try await database.createBackup()
        #expect(lean.anime.first?.episodes.map(\.url) == ["/s/1", "/s/2", "/s/3"]) // /s/3 has history
        let full = try await database.createBackup(media: MediaBackupOptions(fullEpisodeLists: true))
        #expect(full.anime.first?.episodes.count == 5)
    }

    @Test func importsAnAniyomiBackupIntoMediaTables() async throws {
        // As Aniyomi writes it: no kind, no extras, 500 = false, anime at 501.
        var writer = Protobuf.Writer()
        writer.bool(500, false, always: true)
        var anime = MediaFixtures.frieren()
        anime.kind = 0
        anime.externalIDs = []
        anime.year = nil
        writer.bytes(501, anime.protobuf())
        writer.bytes(502, BackupCategory(name: "Watching", order: 0).protobuf())
        let backup = try Backup(protobuf: writer.data)
        let database = try AppDatabase.inMemory()
        let result = try await database.restore(backup)
        #expect(result.mediaRestored == 1 && result.mangaRestored == 0)
        let entry = try #require(try await database.mediaLibrary().first)
        #expect(entry.media.kind == .anime)
        #expect(entry.categoryIDs.count == 1)
        #expect(try await database.episodes(mediaID: entry.id).map(\.durationMs) == [1_440_000, 1_440_000])
    }

    @Test func importsAnAniyomiLegacyBackup() async throws {
        var writer = Protobuf.Writer()
        writer.bytes(3, MediaFixtures.frieren().protobuf())
        writer.bytes(4, BackupCategory(name: "Watching", order: 0).protobuf())
        writer.message(103) { source in
            source.string(1, "Old")
            source.int(2, MediaFixtures.animeSource)
        }
        let database = try AppDatabase.inMemory()
        let result = try await database.restore(Backup(protobuf: writer.data))
        #expect(result.mediaRestored == 1)
        #expect(result.mediaSources == [MediaFixtures.animeSource: "Old"])
        #expect(try await database.mediaLibrary().first?.categoryIDs.count == 1)
    }
}
