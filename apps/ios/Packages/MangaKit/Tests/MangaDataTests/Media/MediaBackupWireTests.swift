import Foundation
import Testing
@testable import MangaData

/// The bytes on the wire: manga unchanged, media in Aniyomi's shape, our extras round trip.
struct MediaBackupWireTests {
    @Test func mangaOnlyBackupIsByteIdenticalToThePreMediaEncoder() {
        #expect(MangaGolden.backup().protobuf() == MangaGolden.preChangeBytes)
    }

    @Test func stockMihonSeesExactlyThePreMediaMangaBytes() throws {
        let bytes = MediaFixtures.small().protobuf()
        let mihon = try StockMihonShape(bytes)
        let golden = try StockMihonShape(MangaGolden.preChangeBytes)
        #expect(mihon.manga == golden.manga)
        #expect(mihon.manga == MangaGolden.backup().manga.map { $0.protobuf() })
        #expect(mihon.reencoded() == MangaGolden.preChangeBytes)
        // And our full decoder reads the same manga back.
        #expect(try Backup(protobuf: bytes).manga == MangaGolden.backup().manga)
    }

    @Test func mediaFieldsFollowAniyomisLayout() throws {
        let aniyomi = try AniyomiShape(MediaFixtures.small().protobuf())
        #expect(aniyomi.isLegacy == false)
        #expect(aniyomi.topFields.isDisjoint(with: [3, 4, 103, 504, 506]))
        #expect(aniyomi.topFields == [1, 2, 101, 500, 501, 502, 503, 7700])
        #expect(aniyomi.categories.map(\.name) == ["Watching", "Plan to watch"])
        #expect(aniyomi.sources.map(\.id).contains(MediaFixtures.animeSource))
        #expect(aniyomi.anime.count == 4)
        for anime in aniyomi.anime {
            #expect(anime.fieldNumbers.contains(1) && anime.fieldNumbers.contains(2))
            #expect(anime.fieldNumbers.isDisjoint(with: [4, 501, 504, 506]))
        }
        let first = try #require(aniyomi.anime.first)
        #expect(first.title == "Synthetic Anime One")
        #expect(first.categories == [0])
        #expect(first.episodes.map(\.url) == ["/anime/1/ep/1", "/anime/1/ep/2"])
        #expect(first.episodes[0].seen && first.episodes[0].totalSeconds == 1_440_000)
        #expect(first.episodes[1].lastSecondSeen == 751_500)
        #expect(first.episodes[1].bookmark)
        #expect(first.history.map(\.1) == [1_700_000_300_000, 1_700_000_400_000])
        #expect(first.tracks.map(\.syncID) == [2, 1])
        // kotlinx requires `libraryId` (no default), so it is written even when 0.
        let everyTrackHasLibraryID = first.tracks.allSatisfy(\.libraryIDPresent)
        #expect(everyTrackHasLibraryID)
        #expect(first.tracks[0].mediaID == 154_587)
        #expect(aniyomi.anime[1].seasonNumber == 2)
        #expect(aniyomi.anime[1].episodes.first?.filler == true)
    }

    @Test func noMediaMeansNoMediaFields() throws {
        var backup = MangaGolden.backup()
        backup.extras = ShioriExtras()
        let fields = try AniyomiShape(backup.protobuf()).topFields
        #expect(fields == [1, 2, 101])
    }

    @Test func fullModelRoundTrip() throws {
        let small = MediaFixtures.small()
        #expect(try Backup.decode(small.encoded()) == small)
        let large = MediaFixtures.large()
        #expect(try Backup.decode(large.encoded()) == large)
    }

    @Test func settingsKeepTheirTypes() throws {
        let decoded = try Backup(protobuf: MediaFixtures.small().protobuf())
        let settings = try #require(decoded.extras?.settings)
        #expect(settings == MediaFixtures.extras().settings)
        #expect(decoded.extras?.appID == "shiori-ios")
        #expect(decoded.extras?.formatVersion == 1)
        #expect(decoded.extras?.stremioAddons.last?.enabled == false)
    }

    @Test func protobufPrimitives() throws {
        var writer = Protobuf.Writer()
        writer.double(1, -1.5, always: true)
        writer.sint64(2, -10, always: true)
        writer.sint64(3, Int64.min, always: true)
        var reader = Protobuf.Reader(writer.data)
        let fields = try reader.fields()
        #expect(fields[0].1.double == -1.5)
        #expect(fields[1].1.sint64 == -10)
        #expect(fields[1].1.uint64 == 19)
        #expect(fields[2].1.sint64 == Int64.min)
    }

    /// Aniyomi's old layout: anime at 3, categories at 4, sources at 103, no field 500.
    @Test func readsAniyomisLegacyLayout() throws {
        var writer = Protobuf.Writer()
        writer.bytes(1, MangaGolden.backup().manga[0].protobuf())
        writer.bytes(3, MediaFixtures.frieren().protobuf())
        writer.bytes(4, BackupCategory(name: "Watching", order: 0).protobuf())
        writer.message(103) { source in
            source.string(1, "Old Source")
            source.int(2, MediaFixtures.animeSource)
        }
        let backup = try Backup(protobuf: writer.data)
        #expect(backup.manga.count == 1)
        #expect(backup.anime == [MediaFixtures.frieren()])
        #expect(backup.animeCategories.map(\.name) == ["Watching"])
        #expect(backup.animeSources.map(\.name) == ["Old Source"])
    }

    /// A backup that says `isLegacy = false` is current: fields 3/4/103 mean nothing there.
    @Test func ignoresLegacyFieldsInACurrentBackup() throws {
        var writer = Protobuf.Writer()
        writer.bool(500, false, always: true)
        writer.bytes(3, MediaFixtures.frieren().protobuf())
        writer.bytes(501, MediaFixtures.show().protobuf())
        let backup = try Backup(protobuf: writer.data)
        #expect(backup.anime.map(\.title) == ["Synthetic Show"])
    }

    /// Bytes as kotlinx writes an Aniyomi `BackupEpisode` (packed into a BackupAnime): positions
    /// are milliseconds and decode as such.
    @Test func decodesKotlinxAnimeBytes() throws {
        var episode: [UInt8] = [0x0A, 0x02] + Array("/e".utf8) + [0x12, 0x02] + Array("E1".utf8)
        episode += [0x30, 0xE0, 0xA7, 0x12] // 6: lastSecondSeen = 300000
        episode += [0x80, 0x01, 0x80, 0xF2, 0x57] // 16: totalSeconds = 1440000
        episode += [0xA8, 0x1F, 0x01] // 501: fillermark
        var anime: [UInt8] = [0x08, 0x05, 0x12, 0x02] + Array("/a".utf8)
        anime += [0x82, 0x01, UInt8(episode.count)] + episode
        anime += [0x8A, 0x01, 0x02, 0x00, 0x01] // 17: categories packed [0, 1]
        let decoded = try BackupAnime(protobuf: Data(anime))
        #expect(decoded.source == 5)
        #expect(decoded.categories == [0, 1])
        #expect(decoded.favorite) // Aniyomi's default when 100 is absent
        let first = try #require(decoded.episodes.first)
        #expect(first.lastSecondSeen == 300_000)
        #expect(first.totalSeconds == 1_440_000)
        #expect(first.fillermark)
    }
}
