import Foundation
import MangaCore
import MangaData
import Testing
@testable import MangaSync

/// The engine against a real folder: two installs (as Tachiyomi and Shiori on one phone, or two
/// devices on iCloud Drive) each writing their own file and reading the other's.
struct SyncEngineTests {
    let folder: SyncFolder
    let tachiyomi: SyncEngine
    let shiori: SyncEngine

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        folder = SyncFolder(root: root)
        tachiyomi = try SyncEngine(
            database: .inMemory(),
            folder: folder,
            device: SyncDevice(installID: "AAA", name: "Phone", brand: "Tachiyomi")
        )
        shiori = try SyncEngine(
            database: .inMemory(),
            folder: folder,
            device: SyncDevice(installID: "BBB", name: "Phone", brand: "Shiori")
        )
    }

    private func addToLibrary(_ engine: SyncEngine, url: String) async throws {
        let manga = try await engine.database.networkToLocalManga(SManga(url: url, title: url), source: 3)
        try await engine.database.setFavorite(mangaID: #require(manga.id), true)
    }

    @Test func installsExchangeTheirLibraries() async throws {
        try await addToLibrary(tachiyomi, url: "/a")
        try await addToLibrary(shiori, url: "/b")

        let first = try await tachiyomi.run()
        #expect(first.wroteFile)
        #expect(first.peers.isEmpty)
        let second = try await shiori.run()
        #expect(second.report.mangaAdded == 1)
        #expect(second.peers.map(\.device.brand) == ["Tachiyomi"])
        let third = try await tachiyomi.run()
        #expect(third.report.mangaAdded == 1)

        for engine in [tachiyomi, shiori] {
            let library = try await engine.database.library().map(\.manga.url).sorted()
            #expect(library == ["/a", "/b"])
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.devicesDirectory.path).sorted()
        #expect(files == ["AAA.json", "BBB.json"])
    }

    @Test func unchangedStateIsNotRewritten() async throws {
        try await addToLibrary(tachiyomi, url: "/a")
        let now = Date()
        #expect(try await tachiyomi.run(now: now).wroteFile)
        #expect(try await !tachiyomi.run(now: now.addingTimeInterval(60)).wroteFile)
        // After the heartbeat interval it is written again, so others see the device is alive.
        #expect(try await tachiyomi.run(now: now.addingTimeInterval(7 * 3600)).wroteFile)
    }

    @Test func pendingDownloadsAndUnreadableFilesAreReportedNotFatal() async throws {
        try FileManager.default.createDirectory(at: folder.devicesDirectory, withIntermediateDirectories: true)
        // An iCloud placeholder for a file not downloaded yet.
        try Data().write(to: folder.devicesDirectory.appendingPathComponent(".CCC.json.icloud"))
        try Data("not json".utf8).write(to: folder.devicesDirectory.appendingPathComponent("DDD.json"))
        let newer = """
        {"fv": 9, "mr": 9, "d": {"id": "EEE", "n": "Future", "b": "Shiori", "m": "", "v": ""}, "at": 1, "s": {}}
        """
        try Data(newer.utf8).write(to: folder.devicesDirectory.appendingPathComponent("EEE.json"))

        let result = try await tachiyomi.run()
        #expect(result.pending == ["CCC.json"])
        #expect(result.problems.count == 2)
        #expect(result.problems.contains { $0.contains("newer sync format") })
        #expect(result.wroteFile)
    }

    @Test func gzippedFilesAreRead() async throws {
        try await addToLibrary(shiori, url: "/z")
        let snapshot = try await shiori.database.syncSnapshot()
        let file = SyncFile(device: shiori.device, writtenAt: 1, snapshot: snapshot)
        try folder.write(Gzip.compress(file.encoded()), installID: "BBB")
        let result = try await tachiyomi.run()
        #expect(result.report.mangaAdded == 1)
    }

    @Test func forgettingADeviceRemovesOnlyItsFile() async throws {
        try await addToLibrary(shiori, url: "/b")
        _ = try await shiori.run()
        _ = try await tachiyomi.run()
        try folder.remove(installID: "BBB")
        let result = try await tachiyomi.run()
        #expect(result.peers.isEmpty)
        #expect(try await tachiyomi.database.library().count == 1)
    }

    @Test func placeholderNames() {
        #expect(SyncFolder.placeholderTarget(".AAA.json.icloud") == "AAA.json")
        #expect(SyncFolder.placeholderTarget("AAA.json") == nil)
        #expect(SyncFolder.placeholderTarget(".other.txt.icloud") == nil)
    }
}
