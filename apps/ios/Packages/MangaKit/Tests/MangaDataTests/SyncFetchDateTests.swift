import Foundation
import GRDB
import MangaCore
import Testing
@testable import MangaData

/// Recents' updates history travels with sync: a chapter's fetch time when it arrived as an
/// update (after the manga was added to the library).
struct SyncFetchDateTests {
    let phone: SyncTestDevice
    let tablet: SyncTestDevice

    init() throws {
        phone = try SyncTestDevice()
        tablet = try SyncTestDevice()
    }

    /// The manga added at 1000 with every chapter fetched along with it, then `updates`
    /// (chapter number to fetch time) arriving later as new chapters.
    func backdate(_ device: SyncTestDevice, updates: [Int: Millis] = [:]) async throws {
        try await device.database.writer.write { db in
            try db.execute(sql: "UPDATE mangas SET date_added = 1000")
            try db.execute(sql: "UPDATE chapters SET date_fetch = 1000")
            for (number, time) in updates {
                try db.execute(
                    sql: "UPDATE chapters SET date_fetch = ? WHERE url = ?",
                    arguments: [time, "/m/1/c/\(number)"]
                )
            }
        }
    }

    func readAll(_ device: SyncTestDevice, _ numbers: [Int]) async throws {
        for number in numbers {
            try await device.database.recordRead(chapterID: device.chapterID("\(number)"), at: Millis(2000 + number))
        }
    }

    @Test func chaptersCreatedBySyncKeepTheirUpdateFetchTime() async throws {
        try await phone.at(1000)
        try await phone.addManga()
        try await backdate(phone, updates: [3: 4000])
        try await readAll(phone, [1, 3])
        let published = try await phone.database.syncSnapshot().manga[0].chapters
        // Only real updates carry a fetch time.
        #expect(published.map(\.info?.dateFetch) == [nil, 4000])

        try await tablet.at(5000)
        try await tablet.sync(with: phone)
        let updates = try await tablet.database.recentUpdates()
        #expect(updates.map(\.chapter.url) == ["/m/1/c/3"])
        #expect(updates.first?.chapter.dateFetch == 4000)
        // Came with the manga: fetched "when added", not an update.
        #expect(try await tablet.chapter("1")?.dateFetch == 1000)
    }

    @Test func existingChaptersAdoptAnotherDevicesUpdateFetchTime() async throws {
        try await phone.at(1000)
        try await phone.addManga()
        try await tablet.at(1000)
        try await tablet.addManga()
        try await backdate(phone, updates: [2: 4000, 3: 4500])
        // The tablet has chapter 3 as a real update of its own, later than the phone's.
        try await backdate(tablet, updates: [3: 6000])
        try await readAll(phone, [1, 2, 3])

        try await tablet.at(7000)
        try await tablet.sync(with: phone)
        #expect(try await tablet.chapter("1")?.dateFetch == 1000)
        #expect(try await tablet.chapter("2")?.dateFetch == 4000)
        #expect(try await tablet.chapter("3")?.dateFetch == 6000)
        #expect(try await tablet.database.recentUpdates().map(\.chapter.url) == ["/m/1/c/3", "/m/1/c/2"])

        // And back: the phone has chapter 3 as an update already, so keeps its own time.
        try await phone.sync(with: tablet)
        #expect(try await phone.chapter("3")?.dateFetch == 4500)
        // Applying again changes nothing.
        #expect(try await tablet.sync(with: phone).total == 0)
    }

    @Test func mergeKeepsTheLatestUpdateFetchTime() {
        func chapter(_ fetched: Millis?) -> SyncChapter {
            var chapter = SyncChapter(url: "/c/1")
            chapter.info = SyncChapterInfo(
                name: "1",
                number: 1,
                scanlator: nil,
                dateUpload: 0,
                sourceOrder: 0,
                dateFetch: fetched
            )
            return chapter
        }
        #expect(SyncMerge.mergeChapters([chapter(nil), chapter(300)]).first?.info?.dateFetch == 300)
        #expect(SyncMerge.mergeChapters([chapter(500), chapter(300)]).first?.info?.dateFetch == 500)
        #expect(SyncMerge.mergeChapters([chapter(300), chapter(nil)]).first?.info?.dateFetch == 300)
        var noInfo = SyncChapter(url: "/c/1")
        noInfo.read = Stamped(true, at: 1)
        #expect(SyncMerge.mergeChapters([noInfo, chapter(300)]).first?.info?.dateFetch == 300)
    }

    /// Files from older builds have no "f"; older builds reading new files skip it.
    @Test func olderFilesWithoutFetchTimesStillWork() async throws {
        let old = Data(#"{"n":"Ch. 1","c":1,"d":0,"o":0}"#.utf8)
        let decoded = try JSONDecoder().decode(SyncChapterInfo.self, from: old)
        #expect(decoded.dateFetch == nil)
        let plain = try String(bytes: JSONEncoder().encode(decoded), encoding: .utf8) ?? ""
        #expect(!plain.contains("\"f\""))

        var info = decoded
        info.dateFetch = 4000
        let new = try JSONEncoder().encode(info)
        #expect((String(bytes: new, encoding: .utf8) ?? "").contains("\"f\":4000"))
        #expect(try JSONDecoder().decode(OldBuildInfo.self, from: new).name == "Ch. 1")

        // A snapshot without fetch times creates chapters as fetched when the manga was added.
        try await phone.at(1000)
        try await phone.addManga()
        try await backdate(phone, updates: [3: 4000])
        try await readAll(phone, [3])
        var snapshot = try await phone.database.syncSnapshot()
        snapshot.manga[0].chapters = snapshot.manga[0].chapters.map { chapter in
            var chapter = chapter
            chapter.info?.dateFetch = nil
            return chapter
        }
        let oldFile = try JSONDecoder().decode(SyncSnapshot.self, from: JSONEncoder().encode(snapshot))
        try await tablet.at(5000)
        _ = try await tablet.database.applySync([oldFile])
        #expect(try await tablet.chapter("3")?.dateFetch == 1000)
        #expect(try await tablet.database.recentUpdates().isEmpty)
    }
}

/// `SyncChapterInfo` as older builds decode it.
struct OldBuildInfo: Decodable {
    let name: String
    let order: Int

    enum CodingKeys: String, CodingKey {
        case name = "n", order = "o"
    }
}
