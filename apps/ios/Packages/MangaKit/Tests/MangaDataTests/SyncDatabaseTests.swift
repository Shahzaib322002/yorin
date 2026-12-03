import Foundation
import GRDB
import MangaCore
import Testing
@testable import MangaData

/// A device in these tests: its own database and a clock it sets by hand.
struct SyncTestDevice {
    let database: AppDatabase

    init() throws {
        database = try .inMemory()
    }

    /// Makes changes from now on look as if they happened at `time`.
    func at(_ time: Millis) async throws {
        try await database.writer.write { try $0.execute(sql: "UPDATE sync_flags SET clock = ?", arguments: [time]) }
    }

    @discardableResult
    func addManga(_ url: String = "/m/1", chapters: Int = 3, favorite: Bool = true) async throws -> Int64 {
        let manga = try await database.networkToLocalManga(SManga(url: url, title: "Manga \(url)"), source: 7)
        let id = try #require(manga.id)
        if chapters > 0 {
            try await database.syncChapters(
                (1 ... chapters).reversed().map { SChapter(url: "\(url)/c/\($0)", name: "Ch. \($0)") },
                manga: manga
            )
        }
        if favorite {
            try await database.setFavorite(mangaID: id, true)
        }
        return id
    }

    func mangaID(_ url: String = "/m/1") async throws -> Int64? {
        try await database.manga(url: url, source: 7)?.id
    }

    func chapter(_ url: String, manga: String = "/m/1") async throws -> ChapterRecord? {
        guard let id = try await mangaID(manga) else { return nil }
        return try await database.chapters(mangaID: id).first { $0.url == "\(manga)/c/\(url)" }
    }

    func chapterID(_ url: String, manga: String = "/m/1") async throws -> Int64 {
        let chapter = try #require(try await chapter(url, manga: manga))
        return try #require(chapter.id)
    }

    func stamp(_ entity: String, _ key: String, _ field: String) async throws -> Millis? {
        try await database.writer.read { db in
            try Millis.fetchOne(
                db,
                sql: "SELECT updated_at FROM sync_changes WHERE entity = ? AND key = ? AND field = ?",
                arguments: [entity, key, field]
            )
        }
    }

    /// Takes in the others' published state, as a sync does.
    @discardableResult
    func sync(with others: SyncTestDevice...) async throws -> SyncApplyReport {
        var snapshots: [SyncSnapshot] = []
        for other in others {
            try await snapshots.append(other.database.syncSnapshot())
        }
        return try await database.applySync(snapshots).report
    }
}

struct SyncDatabaseTests {
    let phone: SyncTestDevice
    let tablet: SyncTestDevice

    init() throws {
        phone = try SyncTestDevice()
        tablet = try SyncTestDevice()
    }

    // MARK: Change tracking

    @Test func writePathsRecordWhenFieldsChanged() async throws {
        try await phone.at(1000)
        let id = try await phone.addManga()
        #expect(try await phone.stamp("manga", "7\n/m/1", "favorite") == 1000)

        try await phone.at(2000)
        let chapter = try #require(try await phone.chapter("1"))
        try await phone.database.setRead(chapterIDs: [#require(chapter.id)], true)
        #expect(try await phone.stamp("chapter", "7\n/m/1\n/m/1/c/1", "read") == 2000)
        #expect(try await phone.stamp("chapter", "7\n/m/1\n/m/1/c/1", "bookmark") == nil)

        try await phone.at(3000)
        let category = try await phone.database.createCategory(named: "Reading")
        try await phone.database.setCategories(mangaIDs: [id], categoryIDs: [#require(category.id)])
        #expect(try await phone.stamp("manga", "7\n/m/1", "categories") == 3000)
        let uuid = try #require(try await phone.database.syncSnapshot().categories.first?.id)
        try await phone.at(4000)
        try await phone.database.deleteCategory(id: #require(category.id))
        #expect(try await phone.stamp("category", uuid, "deleted") == 4000)

        try await phone.at(5000)
        try await phone.database.recordRead(chapterID: #require(chapter.id), timeRead: 10)
        try await phone.database.deleteHistory(mangaID: id)
        #expect(try await phone.stamp("chapter", "7\n/m/1\n/m/1/c/1", "historyCleared") == 5000)
    }

    @Test func trackerSavesOnlyStampWhatChanged() async throws {
        try await phone.at(1000)
        let id = try await phone.addManga()
        try await phone.database.saveTrack(TrackRecord(mangaID: id, syncID: 2, mediaID: 9, title: "T", status: 1))
        try await phone.at(2000)
        try await phone.database.saveTrack(TrackRecord(
            mangaID: id,
            syncID: 2,
            mediaID: 9,
            title: "T",
            lastChapterRead: 4,
            status: 1
        ))
        #expect(try await phone.stamp("track", "7\n/m/1\n2", "progress") == 2000)
        #expect(try await phone.stamp("track", "7\n/m/1\n2", "status") == 1000)
    }

    // MARK: Applying

    @Test func libraryAndReadingStateReachAnEmptyDevice() async throws {
        try await phone.at(1000)
        let id = try await phone.addManga()
        let category = try await phone.database.createCategory(named: "Reading")
        try await phone.database.setCategories(mangaIDs: [id], categoryIDs: [#require(category.id)])
        try await phone.database.setRead(
            chapterIDs: [phone.chapterID("1")],
            true
        )
        try await phone.database.setCustomInfo(mangaID: id, MangaInfoEdit(title: "My title"))
        try await phone.database.saveTrack(TrackRecord(mangaID: id, syncID: 2, mediaID: 9, title: "T", score: 8))

        try await tablet.at(5000)
        let report = try await tablet.sync(with: phone)
        #expect(report.mangaAdded == 1)
        let stub = try #require(try await tablet.database.manga(url: "/m/1", source: 7))
        #expect(stub.favorite)
        #expect(!stub.initialized, "Details are fetched from the source later")
        #expect(stub.title == "My title")
        #expect(try await tablet.database.categories().map(\.name) == ["Reading"])
        #expect(try await tablet.database.categoryIDs(mangaID: #require(stub.id)).count == 1)
        #expect(try await tablet.database.tracks(mangaID: #require(stub.id)).first?.score == 8)
        // Times are the phone's, not the tablet's clock.
        #expect(try await tablet.stamp("manga", "7\n/m/1", "favorite") == 1000)

        // The read chapter comes with its details, so its state lands now, as with a backup.
        #expect(try await tablet.chapter("1")?.read == true)
        #expect(try await tablet.chapter("1")?.name == "Ch. 1")
        #expect(try await tablet.chapter("2") == nil, "Untouched chapters come from the source")
        // A later refresh from the source fills in the rest without duplicating chapter 1.
        try await tablet.database.syncChapters(
            (1 ... 3).reversed().map { SChapter(url: "/m/1/c/\($0)", name: "Ch. \($0)") },
            manga: stub
        )
        try await tablet.sync(with: phone)
        let chapters = try await tablet.database.chapters(mangaID: #require(stub.id))
        #expect(chapters.count == 3)
        #expect(try await tablet.chapter("1")?.read == true)
        #expect(try await tablet.chapter("2")?.read == false)
    }

    /// Reading history (with time read) reaches a device that has never seen the chapters.
    @Test func historyReachesADeviceWithoutTheChapters() async throws {
        try await phone.at(1000)
        _ = try await phone.addManga()
        try await phone.database.recordRead(chapterID: phone.chapterID("2"), at: 900, timeRead: 120_000)

        try await tablet.at(5000)
        try await tablet.sync(with: phone)
        let stub = try #require(try await tablet.database.manga(url: "/m/1", source: 7))
        let history = try await tablet.database.writer.read { db -> [Millis] in
            guard let row = try Row.fetchOne(db, sql: """
            SELECT h.history_last_read, h.history_time_read FROM history h
            JOIN chapters c ON c._id = h.history_chapter_id WHERE c.manga_id = ?
            """, arguments: [stub.id]) else { return [] }
            return [row["history_last_read"], row["history_time_read"]]
        }
        #expect(history == [900, 120_000])
    }

    @Test func applyingTwiceChangesNothing() async throws {
        try await phone.at(1000)
        try await phone.addManga()
        try await phone.database.setRead(
            chapterIDs: [phone.chapterID("2")],
            true
        )
        try await tablet.addManga()
        try await tablet.at(2000)
        try await tablet.database.setBookmark(
            chapterIDs: [tablet.chapterID("3")],
            true
        )

        let first = try await tablet.sync(with: phone)
        #expect(first.chaptersChanged == 1)
        let snapshot = try await tablet.database.syncSnapshot()
        let second = try await tablet.sync(with: phone)
        #expect(second.total == 0)
        #expect(try await tablet.database.syncSnapshot() == snapshot)
    }

    @Test func removalsDoNotComeBackUntilReAdded() async throws {
        try await phone.at(1000)
        try await phone.addManga()
        try await tablet.sync(with: phone)

        try await tablet.at(2000)
        try await tablet.database.setFavorite(mangaID: #require(try await tablet.mangaID()), false)
        try await phone.sync(with: tablet)
        #expect(try await phone.database.manga(url: "/m/1", source: 7)?.favorite == false)
        // The phone's old "in library" does not bring it back on the tablet.
        try await tablet.sync(with: phone)
        #expect(try await tablet.database.manga(url: "/m/1", source: 7)?.favorite == false)

        try await phone.at(3000)
        try await phone.database.setFavorite(mangaID: #require(try await phone.mangaID()), true)
        try await tablet.sync(with: phone)
        #expect(try await tablet.database.manga(url: "/m/1", source: 7)?.favorite == true)
    }

    @Test func manualUnreadAfterReadWins() async throws {
        try await phone.addManga()
        try await tablet.addManga()
        try await phone.at(1000)
        try await phone.database.setRead(
            chapterIDs: [phone.chapterID("1")],
            true
        )
        try await tablet.sync(with: phone)
        #expect(try await tablet.chapter("1")?.read == true)

        try await tablet.at(2000)
        try await tablet.database.setRead(
            chapterIDs: [tablet.chapterID("1")],
            false
        )
        try await phone.sync(with: tablet)
        try await tablet.sync(with: phone)
        #expect(try await phone.chapter("1")?.read == false)
        #expect(try await tablet.chapter("1")?.read == false)
    }

    @Test func sameNameCategoriesMergeIntoOne() async throws {
        let phoneManga = try await phone.addManga()
        try await phone.at(1000)
        let phoneCategory = try await phone.database.createCategory(named: "Reading")
        try await phone.database.setCategories(mangaIDs: [phoneManga], categoryIDs: [#require(phoneCategory.id)])
        try await tablet.at(1500)
        try await tablet.database.createCategory(named: "Reading")

        try await tablet.sync(with: phone)
        try await phone.sync(with: tablet)
        let phoneIDs = try await phone.database.syncSnapshot().categories.filter { !$0.deleted.value }.map(\.id)
        let tabletIDs = try await tablet.database.syncSnapshot().categories.filter { !$0.deleted.value }.map(\.id)
        #expect(phoneIDs.count == 1)
        #expect(phoneIDs == tabletIDs)
        #expect(try await tablet.database.categories().count == 1)

        try await phone.at(3000)
        try await phone.database.renameCategory(id: #require(phoneCategory.id), to: "Current")
        try await tablet.sync(with: phone)
        #expect(try await tablet.database.categories().map(\.name) == ["Current"])
    }

    @Test func categorySortsSyncButManualOrdersStayPut() async throws {
        try await phone.at(1000)
        let category = try await phone.database.createCategory(named: "Reading")
        try await tablet.sync(with: phone)
        let tabletID = try #require(try await tablet.database.categories().first?.id)
        // A manual order holds this device's manga IDs: not published, not overwritten.
        try await tablet.at(1500)
        try await tablet.database.writer.write {
            try $0.execute(sql: "UPDATE categories SET manga_order = '5/3' WHERE _id = ?", arguments: [tabletID])
        }
        try await tablet.database.writer.write {
            try $0.execute(sql: "UPDATE categories SET manga_order = '3/5' WHERE _id = ?", arguments: [tabletID])
        }
        try await phone.sync(with: tablet)
        try await tablet.sync(with: phone)
        #expect(try await tablet.database.categories().first?.mangaOrder == "3/5")
        #expect(try await phone.database.categories().first?.mangaOrder == "")

        try await phone.at(2000)
        try await phone.database.setCategorySort(id: #require(category.id), code: "f")
        try await tablet.sync(with: phone)
        #expect(try await tablet.database.categories().first?.mangaOrder == "f")
        let uuid = try await tablet.database.syncSnapshot().categories.first?.id ?? ""
        #expect(try await tablet.stamp("category", uuid, "sort") == 2000)
    }

    @Test func threeDevicesConverge() async throws {
        let laptop = try SyncTestDevice()
        try await phone.at(1000)
        try await phone.addManga("/m/1")
        try await tablet.at(1100)
        try await tablet.addManga("/m/2")
        try await laptop.at(1200)
        try await laptop.addManga("/m/1")
        try await laptop.at(1300)
        try await laptop.database.setRead(
            chapterIDs: [laptop.chapterID("2")],
            true
        )

        for _ in 0 ..< 2 {
            try await phone.sync(with: tablet, laptop)
            try await tablet.sync(with: phone, laptop)
            try await laptop.sync(with: phone, tablet)
        }
        let snapshots = try await [phone, tablet, laptop].asyncMap { try await $0.database.syncSnapshot() }
        let libraries = snapshots.map { $0.manga.filter(\.library.value.favorite).map(\.key.url) }
        #expect(libraries.allSatisfy { $0 == ["/m/1", "/m/2"] })
        #expect(try await phone.chapter("2")?.read == true)
        let reads = snapshots
            .map { $0.manga.first { $0.key.url == "/m/1" }?.chapters.first { $0.url == "/m/1/c/2" }?.read }
        // The tablet got /m/1 from the others with the read chapter's details, so all three agree,
        // although it hasn't fetched the rest of the chapters from the source yet.
        #expect(reads.allSatisfy { $0?.value == true })
        #expect(try await tablet.database.manga(url: "/m/1", source: 7)?.initialized == false)
    }
}

extension Array {
    func asyncMap<T>(_ transform: (Element) async throws -> T) async rethrows -> [T] {
        var result: [T] = []
        for element in self {
            try await result.append(transform(element))
        }
        return result
    }
}
