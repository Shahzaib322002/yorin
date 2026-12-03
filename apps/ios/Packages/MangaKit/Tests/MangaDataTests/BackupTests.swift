import Foundation
import MangaCore
import Testing
@testable import MangaData

struct ProtobufTests {
    /// Bytes as kotlinx.serialization's ProtoBuf writes a BackupChapter: url (1), name (2),
    /// read (4) = true, chapterNumber (9) = 12.5 as fixed32, and an unknown field 13 (memo).
    @Test func decodesKotlinxWireFormat() throws {
        var bytes: [UInt8] = [0x0A, 0x04] + Array("/c/1".utf8)
        bytes += [0x12, 0x05] + Array("Ch. 1".utf8)
        bytes += [0x20, 0x01]
        bytes += [0x4D] + withUnsafeBytes(of: Float(12.5).bitPattern.littleEndian, Array.init)
        bytes += [0x6A, 0x02] + Array("{}".utf8)
        let chapter = try BackupChapter(protobuf: Data(bytes))
        #expect(chapter.url == "/c/1")
        #expect(chapter.name == "Ch. 1")
        #expect(chapter.read)
        #expect(chapter.chapterNumber == 12.5)
    }

    @Test func readsPackedAndUnpackedRepeatedInts() throws {
        // categories (17) packed: [2, 300]; then one unpacked: 5.
        let packed: [UInt8] = [0x8A, 0x01, 0x03, 0x02, 0xAC, 0x02]
        let unpacked: [UInt8] = [0x88, 0x01, 0x05]
        let header: [UInt8] = [0x08, 0x02, 0x12, 0x02] + Array("/m".utf8)
        let manga = try BackupManga(protobuf: Data(header + packed + unpacked))
        #expect(manga.source == 2)
        #expect(manga.categories == [2, 300, 5])
    }

    @Test func readsTheOldHistoryField() throws {
        // brokenHistory (102) uses fields 0/1/2; field 0 is encoded with key 0x02.
        let history: [UInt8] = [0x02, 0x04] + Array("/c/9".utf8) + [0x08, 0x64]
        let manga: [UInt8] = [0x08, 0x02, 0x12, 0x02] + Array("/m".utf8) + [0xB2, 0x06, UInt8(history.count)] + history
        let decoded = try BackupManga(protobuf: Data(manga))
        #expect(decoded.history == [BackupHistory(url: "/c/9", lastRead: 100)])
    }

    @Test func gzipRoundTrip() throws {
        let text = Data(String(repeating: "tachiyomi ", count: 5000).utf8)
        let compressed = try Gzip.compress(text)
        #expect(Gzip.isGzip(compressed))
        #expect(compressed.count < text.count)
        #expect(try Gzip.decompress(compressed) == text)
    }

    @Test func rejectsWhatIsNotABackup() {
        #expect(throws: BackupError.self) { try Backup.decode(Data([0x1F, 0x8B, 0x00, 0x01])) }
    }

    @Test func fileNameMatchesJ2K() {
        let name = Backup.fileName(date: Date(timeIntervalSince1970: 0))
        #expect(name.hasPrefix("tachiyomi_19"))
        #expect(name.hasSuffix(".tachibk"))
    }
}

struct BackupRestoreTests {
    func populated() async throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        let reading = try await database.createCategory(named: "Reading")
        let manga = try await database.networkToLocalManga(
            SManga(url: "/m/1", title: "Berserk", author: "Miura", genre: "Action, Drama", status: .onHiatus),
            source: 42
        )
        let mangaID = try #require(manga.id)
        try await database.setFavorite(mangaID: mangaID, true, categories: [#require(reading.id)])
        try await database.syncChapters(
            [
                SChapter(url: "/c/2", name: "Ch.2", dateUpload: 2000),
                SChapter(url: "/c/1", name: "Ch.1", dateUpload: 1000),
            ],
            manga: #require(try await database.manga(id: mangaID))
        )
        let chapters = try await database.chapters(mangaID: mangaID)
        let first = try #require(chapters.first { $0.url == "/c/1" }?.id)
        try await database.setRead(chapterIDs: [first], true)
        try await database.setBookmark(chapterIDs: [first], true)
        try await database.recordRead(chapterID: first, at: 5000, timeRead: 60000)
        try await database.rememberSource(id: 42, name: "Mangahere", lang: "en")
        try await database.writer.write { db in
            var track = TrackRecord(
                mangaID: mangaID, syncID: 2, mediaID: 123_456, title: "Berserk", lastChapterRead: 1, totalChapters: 0,
                status: 1, score: 9.5, trackingURL: "https://anilist.co/manga/123456", startDate: 0, finishDate: 0,
                isPrivate: false
            )
            try track.insert(db)
        }
        return database
    }

    @Test func createEncodeDecodeRestoreRoundTrip() async throws {
        let original = try await populated()
        let backup = try await original.createBackup()
        let data = try backup.encoded()
        let decoded = try Backup.decode(data)
        #expect(decoded == backup)

        let fresh = try AppDatabase.inMemory()
        let result = try await fresh.restore(decoded)
        #expect(result.mangaRestored == 1)
        #expect(result.chaptersAdded == 2)
        #expect(result.categoriesCreated == 1)
        #expect(result.sources == [42: "Mangahere"])

        let library = try await fresh.library()
        let entry = try #require(library.first)
        #expect(entry.manga.title == "Berserk")
        #expect(entry.manga.status == MangaStatus.onHiatus.rawValue)
        #expect(entry.unread == 1)
        #expect(entry.bookmarks == 1)
        #expect(try await fresh.categories().map(\.name) == ["Reading"])
        #expect(entry.categoryIDs.count == 1)
        let history = try await fresh.recentHistory()
        #expect(history.first?.history.lastRead == 5000)
        #expect(history.first?.history.timeRead == 60000)
        let tracks = try await fresh.writer.read { try TrackRecord.fetchAll($0) }
        #expect(tracks.map(\.mediaID) == [123_456])
        #expect(try await fresh.sourceName(id: 42) == "Mangahere")
    }

    @Test func restoreMergesIntoAnExistingLibrary() async throws {
        let database = try await populated()
        var backup = try await database.createBackup()
        // The backup says chapter 2 is read too, and adds a chapter the library lacks.
        backup.manga[0].chapters = backup.manga[0].chapters.map { chapter in
            var copy = chapter
            copy.read = true
            return copy
        }
        backup.manga[0].chapters.append(BackupChapter(url: "/c/3", name: "Ch.3"))
        let result = try await database.restore(backup)
        #expect(result.categoriesCreated == 0)
        #expect(result.chaptersAdded == 1)
        let entry = try #require(try await database.library().first)
        #expect(entry.totalChapters == 3)
        #expect(entry.read == 2)
        #expect(entry.categoryIDs.count == 1)
    }

    /// Chapters this device has only as "came with the manga" take the backup's fetch time, so
    /// the backup's updates history shows in Recents; real local fetch times are kept.
    @Test func restoreAdoptsFetchTimesForChaptersNeverSeenAsUpdates() async throws {
        let database = try AppDatabase.inMemory()
        let manga = try await database.networkToLocalManga(SManga(url: "/m/1", title: "Berserk"), source: 42)
        let mangaID = try #require(manga.id)
        try await database.setFavorite(mangaID: mangaID, true)
        try await database.syncChapters(
            (1 ... 4).reversed().map { SChapter(url: "/c/\($0)", name: "Ch.\($0)") },
            manga: #require(try await database.manga(id: mangaID))
        )
        // As sync or a first refresh leaves them: fetched when the manga was added (1000);
        // chapter 4 arrived later as a real update here.
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE mangas SET date_added = 1000")
            try db.execute(sql: "UPDATE chapters SET date_fetch = 1000")
            try db.execute(sql: "UPDATE chapters SET date_fetch = 9000 WHERE url = '/c/4'")
        }
        #expect(try await database.recentUpdates().map(\.chapter.url) == ["/c/4"])

        var entry = BackupManga(source: 42, url: "/m/1")
        entry.title = "Berserk"
        entry.favorite = true
        entry.dateAdded = 1000
        entry.chapters = [(1, 5000), (2, 0), (3, 6000), (4, 7000)].map { (number: Int, fetched: Int64) in
            var chapter = BackupChapter(url: "/c/\(number)", name: "Ch.\(number)")
            chapter.dateFetch = fetched
            return chapter
        }
        let result = try await database.restore(Backup(manga: [entry]))
        #expect(result.chaptersAdded == 0)

        let fetched = try await Dictionary(uniqueKeysWithValues: database.chapters(mangaID: mangaID).map {
            ($0.url, $0.dateFetch)
        })
        // Adopted from the backup; no time in the backup leaves the local one; a real local
        // fetch time is kept.
        #expect(fetched == ["/c/1": 5000, "/c/2": 1000, "/c/3": 6000, "/c/4": 9000])
        #expect(try await database.recentUpdates().map(\.chapter.url) == ["/c/4", "/c/3", "/c/1"])
    }
}
