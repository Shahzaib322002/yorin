import Foundation
import GRDB
import Testing
@testable import MangaData

/// Novels in a `.tachibk` (7701–7703, `ShioriExtras` 6): the golden fixture and a round trip.
struct NovelBackupTests {
    private static var fixtureData: Data {
        get throws {
            try Data(contentsOf: MediaFixtureExportTests.directory.appendingPathComponent("novels_small.tachibk"))
        }
    }

    private static var expected: [String: Any] {
        get throws {
            let url = MediaFixtureExportTests.directory.appendingPathComponent("novels_expected.json")
            let root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
            return try #require(root?["novels_small"] as? [String: Any])
        }
    }

    @Test func decodesTheGoldenFixture() throws {
        let backup = try Backup.decode(Self.fixtureData)
        let expected = try Self.expected
        let novels = try #require(expected["novels"] as? [[String: Any]])
        #expect(backup.manga.count == 1)
        #expect(backup.novels.count == novels.count)
        for (entry, want) in zip(backup.novels, novels) {
            #expect(entry.title == want["title"] as? String)
            #expect(String(entry.source) == want["source"] as? String)
            #expect(entry.url == want["url"] as? String)
            #expect(entry.kind == want["kind"] as? Int)
            #expect(entry.categories == want["categories"] as? [Int])
            #expect(entry.author == want["author"] as? String)
            #expect(entry.description == want["description"] as? String)
            #expect(entry.coverURL == want["coverUrl"] as? String)
            let chapters = try #require(want["chapters"] as? [[String: Any]])
            #expect(entry.chapters.map(\.url) == chapters.compactMap { $0["url"] as? String })
            #expect(entry.chapters.map(\.read) == chapters.compactMap { $0["read"] as? Bool })
            #expect(entry.chapters.map(\.locator) == chapters.map { $0["locator"] as? String })
            #expect(entry.chapters.map(\.volume) == chapters.compactMap { $0["volume"] as? String })
            #expect(entry.chapters.map(\.progress) == chapters.compactMap { $0["progress"] as? Double })
            #expect(entry.chapters.map(\.lastRead) == chapters.compactMap { $0["lastRead"] as? Int64 })
            #expect(entry.tracks.count == (want["tracks"] as? [Any])?.count)
            #expect(entry.history.count == (want["history"] as? [Any])?.count)
            let external = try #require(want["externalIds"] as? [[String: String]])
            #expect(entry.externalIDs.map(\.provider) == external.compactMap { $0["provider"] })
        }
        let track = try #require(backup.novels[1].tracks.first)
        #expect(track.syncID == 1 && track.libraryID == 7 && track.remoteID == 20001 && track.score == 8)
        #expect(track.startedReadingDate == 1_700_000_000_000 && track.totalChapters == 5)
        #expect(backup.novelCategories.map(\.name) == ["Reading", "Light novels"])
        #expect(backup.novelCategories.map(\.flags) == [0, 4])
        #expect(try backup.novelSources
            .map { String($0.sourceID) } == #require(expected["novelSources"] as? [[String: String]])
            .compactMap { $0["id"] })
        let repos = try #require(backup.extras?.novelRepos)
        #expect(repos == [BackupNovelSourceRepo(url: "https://novels.example/index.json", name: "Example repo")])
        #expect(backup.extras?.mediaSourceRepos.isEmpty == true)
        #expect(backup.anime.isEmpty)
    }

    @Test func fixtureRestoresAndRoundTrips() async throws {
        let backup = try Backup.decode(Self.fixtureData)
        let database = try AppDatabase.inMemory()
        let result = try await database.restore(backup)
        #expect(result.errors.isEmpty)
        #expect(result.novelsRestored == 3 && result.novelChaptersAdded == 5)
        #expect(result.novelCategoriesCreated == 2 && result.novelReposAdded == 1)
        let library = try await database.novelLibrary()
        #expect(library.count == 3)
        let tower = try #require(library.first { $0.novel.title == "The Quiet Tower" })
        let chapters = try await database.novelChapters(novelID: tower.id)
        let third = try #require(chapters.last)
        #expect(third.locator == "{\"v\":1,\"b\":12,\"o\":340}" && third.progress == 0.25 && third.volume == 2)
        #expect(chapters.first?.volume == -1)
        let book = try #require(library.first { $0.novel.kind == .book })
        #expect(book.novel.fileSHA256 == String(book.novel.url.dropFirst("sha256:".count)))
        #expect(try await database.novelTracks(novelID: library.first { $0.novel.kind == .light }?.id ?? 0).count == 1)

        // Lean write: only chapters with state; the same restore again changes nothing.
        let written = try await database.createBackup(media: MediaBackupOptions(includeNovels: true))
        #expect(written.novels.count == 3)
        let decoded = try Backup.decode(written.encoded())
        #expect(decoded.novels == written.novels)
        #expect(decoded.novelCategories.map(\.name) == ["Reading", "Light novels"])
        #expect(decoded.extras?.novelRepos.map(\.url) == ["https://novels.example/index.json"])
        let again = try await database.restore(decoded)
        #expect(again.novelChaptersAdded == 0 && again.novelCategoriesCreated == 0 && again.novelReposAdded == 0)
        #expect(try await database.novelChapters(novelID: tower.id).count == 3)
    }

    @Test func leanAndFullChapterListsAndTheToggle() async throws {
        let database = try AppDatabase.inMemory()
        var novel = try await database.networkToLocalNovel(NovelRecord(sourceID: 9, url: "/n", title: "T"))
        novel.favorite = true
        novel.coverURL = "/var/mobile/cover.jpg"
        _ = try await database.save(novel)
        let id = try #require(novel.id)
        _ = try await database.syncNovelChapters(
            (1 ... 4).map { NovelChapterRecord(novelID: id, url: "/c/\($0)", name: "C\($0)", number: Double($0)) },
            novelID: id
        )
        let chapter = try #require(try await database.novelChapters(novelID: id).first)
        try await database.setNovelChaptersRead(chapterIDs: [#require(chapter.id)], true)

        let lean = try await database.createBackup()
        #expect(lean.novels.first?.chapters.count == 1)
        #expect(lean.novels.first?.coverURL == nil)
        let full = try await database.createBackup(media: MediaBackupOptions(fullChapterLists: true))
        #expect(full.novels.first?.chapters.count == 4)
        let off = try await database.createBackup(media: MediaBackupOptions(includeNovels: false))
        #expect(off.novels.isEmpty && off.novelCategories.isEmpty)

        // Streaming writes the same bytes as building the whole backup.
        for options in [MediaBackupOptions(), MediaBackupOptions(fullChapterLists: true)] {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("novels-\(UUID()).tachibk")
            defer { try? FileManager.default.removeItem(at: file) }
            try await database.writeBackup(to: file, media: options)
            let streamed = try Gzip.decompress(Data(contentsOf: file))
            let whole = try await database.createBackup(media: options).protobuf()
            #expect(streamed == whole)
        }

        let target = try AppDatabase.inMemory()
        let skipped = try await target.restore(full, includeNovels: false)
        #expect(skipped.novelsRestored == 0)
        #expect(try await target.novelLibrary().isEmpty)
    }

    @Test func volumeNamesRoundTrip() {
        #expect(AppDatabase.novelVolumeName(-1) == "")
        #expect(AppDatabase.novelVolumeName(2) == "2")
        #expect(AppDatabase.novelVolumeName(2.5) == "2.5")
        #expect(AppDatabase.novelVolumeNumber("Volume 2") == 2)
        #expect(AppDatabase.novelVolumeNumber("Vol. 2.5") == 2.5)
        #expect(AppDatabase.novelVolumeNumber("") == -1)
    }
}

/// The reader look as `novels.*` keys of the settings (docs/media-backup-format.md).
struct NovelSettingsBackupTests {
    @Test func settingsRoundTripAsNovelsKeys() throws {
        var values = NovelReaderSettings()
        values.theme = "custom"
        values.customBg = "#102030"
        values.font = "atkinson"
        values.fontSize = 22
        values.lineSpacing = 1.75
        values.align = "justify"
        values.marginH = 50
        values.mode = "scroll"
        values.ttsRate = 1.25
        let night = NovelReaderSettings().applying(["theme": .string("black")])
        let profiles = [NovelReaderProfile(name: "Night", settings: night)]
        let keys = NovelSettingsBackup.settings(values, profiles: profiles)
        let names = Set(keys.map(\.key))
        #expect(["novels.justify", "novels.margin", "novels.profiles"].allSatisfy(names.contains))
        #expect(names.count == NovelReaderSettings().values.count + 3)
        #expect(keys.first { $0.key == "novels.margin" }?.value == .string("l"))
        #expect(keys.first { $0.key == "novels.fontSize" }?.value == .int(22))
        #expect(NovelSettingsBackup.apply(keys, to: NovelReaderSettings())?.settings == values)
        // Through the wire: the extras message carries them in field 5.
        let read = try ShioriExtras(protobuf: ShioriExtras(settings: keys).protobuf())
        let restored = NovelSettingsBackup.apply(read.settings, to: NovelReaderSettings())
        #expect(restored?.settings == values)
        #expect(restored?.profiles == profiles)
    }

    @Test func otherKeysAreSkippedAndInvalidValuesKeepTheCurrentOne() {
        var base = NovelReaderSettings()
        base.fontSize = 20
        #expect(NovelSettingsBackup
            .apply([BackupSetting(key: "desktop.theme", value: .string("dark"))], to: base) == nil)
        let applied = NovelSettingsBackup.apply([
            BackupSetting(key: "novels.theme", value: .string("neon")),
            BackupSetting(key: "novels.fontSize", value: .int(99)),
            BackupSetting(key: "novels.lineSpacing", value: .double(1.62)),
            BackupSetting(key: "novels.justify", value: .string("yes")),
            BackupSetting(key: "novels.future", value: .string("x")),
        ], to: base)?.settings
        #expect(applied?.theme == "paper")
        #expect(applied?.fontSize == 40)
        #expect(applied?.lineSpacing == 1.6)
        #expect(applied?.align == "auto")
    }

    @Test func oldKeysAreReadAndNewKeysWin() {
        let old = NovelSettingsBackup.apply([
            BackupSetting(key: "novels.justify", value: .bool(true)),
            BackupSetting(key: "novels.margin", value: .string("l")),
        ], to: NovelReaderSettings())?.settings
        #expect(old?.align == "justify" && old?.marginH == 56 && old?.marginV == 24)
        let mixed = NovelSettingsBackup.apply([
            BackupSetting(key: "novels.margin", value: .string("l")),
            BackupSetting(key: "novels.marginH", value: .int(40)),
            BackupSetting(key: "novels.justify", value: .bool(true)),
            BackupSetting(key: "novels.align", value: .string("start")),
        ], to: NovelReaderSettings())?.settings
        #expect(mixed?.marginH == 40 && mixed?.align == "start")
    }
}
