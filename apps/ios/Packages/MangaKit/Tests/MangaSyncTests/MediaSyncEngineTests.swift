import Foundation
import MangaData
import Testing
@testable import MangaSync

/// Media sync through a real folder: each install writes `media/<installID>.json.gz` and reads
/// the others', next to (and apart from) the manga files.
struct MediaSyncEngineTests {
    let folder: SyncFolder
    let phone: SyncEngine
    let tablet: SyncEngine

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("media-sync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        folder = SyncFolder(root: root)
        phone = try SyncEngine(
            database: .inMemory(),
            folder: folder,
            device: SyncDevice(installID: "AAA", name: "iPhone", brand: "Yorin")
        )
        tablet = try SyncEngine(
            database: .inMemory(),
            folder: folder,
            device: SyncDevice(installID: "BBB", name: "iPad", brand: "Yorin")
        )
    }

    private func addShow(_ engine: SyncEngine, url: String) async throws -> Int64 {
        let media = try await engine.database.networkToLocalMedia(MediaRecord(sourceID: 4, url: url, title: url))
        let id = try #require(media.id)
        try await engine.database.syncEpisodes(
            [MediaEpisodeRecord(mediaID: id, url: "\(url)/1", name: "E1")],
            mediaID: id
        )
        try await engine.database.setMediaFavorite(mediaID: id, true)
        return id
    }

    @Test func installsExchangeMediaThroughTheirOwnFiles() async throws {
        let id = try await addShow(phone, url: "/show")
        let episode = try #require(try await phone.database.episodes(mediaID: id).first?.id)
        try await phone.database.saveProgress(
            episodeID: episode,
            MediaProgress(positionMs: 751_000, durationMs: 1_440_000)
        )

        let first = try await phone.run()
        #expect(first.wroteMediaFile)
        let second = try await tablet.run()
        #expect(second.mediaReport.mediaAdded == 1)
        // The tablet has nothing of its own yet beyond what it took in, which it publishes too.
        #expect(second.wroteMediaFile)

        let tabletID = try #require(try await tablet.database.media(sourceID: 4, url: "/show")?.id)
        let position = try #require(try await tablet.database.latestWatchPosition(mediaID: tabletID))
        #expect(position.positionMs == 751_000)
        #expect(position.device?.name == "iPhone")

        let media = try FileManager.default.contentsOfDirectory(atPath: folder.mediaDirectory.path).sorted()
        #expect(media == ["AAA.json.gz", "BBB.json.gz"])
        // The manga files are untouched by media: still plain JSON with no media in them.
        let manga = try SyncFile.decode(Data(contentsOf: folder.fileURL(installID: "AAA")))
        #expect(manga.snapshot.manga.isEmpty)
        let raw = try String(contentsOf: folder.fileURL(installID: "AAA"), encoding: .utf8)
        #expect(!raw.contains("/show"))
    }

    @Test func aDeviceWithoutMediaWritesNoMediaFile() async throws {
        let result = try await phone.run()
        #expect(!result.wroteMediaFile)
        #expect(!FileManager.default.fileExists(atPath: folder.mediaDirectory.path))
    }

    @Test func unchangedMediaIsNotRewritten() async throws {
        _ = try await addShow(phone, url: "/show")
        let now = Date()
        #expect(try await phone.run(now: now).wroteMediaFile)
        #expect(try await !phone.run(now: now.addingTimeInterval(60)).wroteMediaFile)
    }

    @Test func mediaFileRoundTrips() throws {
        var entry = MediaSyncEntry(key: MediaSyncKey(source: 1, url: "/m"))
        entry.title = "Movie"
        entry.kind = 2
        let file = MediaSyncFile(
            device: SyncDevice(installID: "X", name: "iPad", brand: "Yorin"),
            writtenAt: 42,
            snapshot: MediaSyncSnapshot(media: [entry])
        )
        let data = try file.encoded()
        #expect(data.starts(with: [0x1F, 0x8B]))
        let decoded = try MediaSyncFile.decode(data)
        #expect(decoded.snapshot == file.snapshot)
        #expect(decoded.device == file.device)
        #expect(decoded.writtenAt == 42)
    }

    @Test func newerMediaFormatsAreSkippedWithAReason() throws {
        let json = #"{"fv":9,"mr":9,"d":{"id":"Z","n":"Mac","b":"Yorin","m":"","v":""},"at":1,"s":{"c":[],"m":[]}}"#
        #expect(throws: SyncFileError.newerFormat("Mac", 9)) {
            try MediaSyncFile.decode(Data(json.utf8))
        }
    }

    @Test func mediaPlaceholdersArePending() {
        #expect(SyncFolder.placeholderTarget(".AAA.json.gz.icloud", fileExtension: "json.gz") == "AAA.json.gz")
        #expect(SyncFolder.placeholderTarget(".AAA.json.icloud", fileExtension: "json.gz") == nil)
    }
}
