import Foundation
import MangaData
import Testing
@testable import MangaSync

/// Novel sync through a real folder: each install writes `novels/<installID>.json.gz` and reads the others'.
struct NovelSyncEngineTests {
    let folder: SyncFolder
    let phone: SyncEngine
    let tablet: SyncEngine

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("novel-sync-\(UUID().uuidString)")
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

    private func addNovel(_ engine: SyncEngine, url: String) async throws -> Int64 {
        let novel = try await engine.database.networkToLocalNovel(NovelRecord(sourceID: 4, url: url, title: url))
        let id = try #require(novel.id)
        _ = try await engine.database.syncNovelChapters(
            [NovelChapterRecord(novelID: id, url: "\(url)/1", name: "Chapter 1", number: 1)],
            novelID: id
        )
        try await engine.database.setNovelFavorite(novelID: id, true)
        return id
    }

    @Test func installsExchangeNovelsThroughTheirOwnFiles() async throws {
        let id = try await addNovel(phone, url: "/novel")
        let chapter = try #require(try await phone.database.novelChapters(novelID: id).first?.id)
        try await phone.database.saveNovelProgress(
            chapterID: chapter,
            NovelProgress(locator: "{\"v\":1,\"b\":3,\"o\":10}", progress: 0.4)
        )

        let first = try await phone.run()
        #expect(first.wroteNovelsFile)
        let second = try await tablet.run()
        #expect(second.novelReport.novelsAdded == 1)
        #expect(second.wroteNovelsFile)

        let tabletID = try #require(try await tablet.database.novel(sourceID: 4, url: "/novel")?.id)
        let chapters = try await tablet.database.novelChapters(novelID: tabletID)
        #expect(chapters.first?.locator == "{\"v\":1,\"b\":3,\"o\":10}" && chapters.first?.progress == 0.4)
        let position = try #require(try await tablet.database.latestNovelPosition(novelID: tabletID))
        #expect(position.device?.name == "iPhone")

        let files = try FileManager.default.contentsOfDirectory(atPath: folder.novelsDirectory.path).sorted()
        #expect(files == ["AAA.json.gz", "BBB.json.gz"])
        // The manga and media files do not carry novels.
        let raw = try String(contentsOf: folder.fileURL(installID: "AAA"), encoding: .utf8)
        #expect(!raw.contains("/novel"))
        #expect(!FileManager.default.fileExists(atPath: folder.mediaDirectory.path))
    }

    @Test func aDeviceWithoutNovelsWritesNoNovelsFile() async throws {
        let result = try await phone.run()
        #expect(!result.wroteNovelsFile)
        #expect(!FileManager.default.fileExists(atPath: folder.novelsDirectory.path))
    }

    @Test func unchangedNovelsAreNotRewritten() async throws {
        _ = try await addNovel(phone, url: "/novel")
        let now = Date()
        #expect(try await phone.run(now: now).wroteNovelsFile)
        #expect(try await !phone.run(now: now.addingTimeInterval(60)).wroteNovelsFile)
    }

    @Test func theLaterLocatorWinsOnBothDevices() async throws {
        let phoneID = try await addNovel(phone, url: "/novel")
        let first = try #require(try await phone.database.novelChapters(novelID: phoneID).first?.id)
        try await phone.database.saveNovelProgress(
            chapterID: first,
            NovelProgress(locator: "0", progress: 0.1),
            at: 500
        )
        _ = try await phone.run()
        _ = try await tablet.run()
        let tabletID = try #require(try await tablet.database.novel(sourceID: 4, url: "/novel")?.id)
        let phoneChapter = try #require(try await phone.database.novelChapters(novelID: phoneID).first?.id)
        let tabletChapter = try #require(try await tablet.database.novelChapters(novelID: tabletID).first?.id)
        try await phone.database.saveNovelProgress(
            chapterID: phoneChapter,
            NovelProgress(locator: "A", progress: 0.2),
            at: 1000
        )
        try await tablet.database.saveNovelProgress(
            chapterID: tabletChapter,
            NovelProgress(locator: "B", progress: 0.7),
            at: 2000
        )
        for _ in 0 ..< 2 {
            _ = try await phone.run()
            _ = try await tablet.run()
        }
        #expect(try await phone.database.novelChapter(id: phoneChapter)?.locator == "B")
        #expect(try await tablet.database.novelChapter(id: tabletChapter)?.locator == "B")
    }

    @Test func novelFileRoundTrips() throws {
        var entry = NovelSyncEntry(key: NovelSyncKey(source: 1, url: "/n"))
        entry.title = "Book"
        entry.kind = 2
        var chapter = NovelSyncChapter(url: "/n/1")
        chapter.info = NovelSyncChapterInfo(name: "One", number: 1, volume: "2")
        chapter.locator = Stamped(NovelSyncLocator(locator: "{}", progress: 0.5), at: 9)
        chapter.locatorDevice = SyncPositionDevice(id: "X", name: "iPad")
        entry.chapters = [chapter]
        let file = NovelSyncFile(
            device: SyncDevice(installID: "X", name: "iPad", brand: "Yorin"),
            writtenAt: 42,
            snapshot: NovelSyncSnapshot(novels: [entry])
        )
        let back = try NovelSyncFile.decode(file.encoded())
        #expect(back.snapshot == file.snapshot && back.writtenAt == 42)
    }
}
