import Foundation
import Testing
@testable import MangaData

/// What an older build decodes of a chapter: its own keys only.
private struct OldChapter: Decodable {
    var url: String
    var lastPageRead: Stamped<Int>

    enum CodingKeys: String, CodingKey {
        case url = "u", lastPageRead = "p"
    }
}

/// The device behind each chapter's reading position, which sync carries so another device can
/// offer "continue from page 23 · iPhone".
struct SyncPositionTests {
    let phone: SyncTestDevice
    let tablet: SyncTestDevice
    let phoneDevice = SyncPositionDevice(id: "P", name: "iPhone")
    let tabletDevice = SyncPositionDevice(id: "T", name: "iPad")

    init() throws {
        phone = try SyncTestDevice()
        tablet = try SyncTestDevice()
    }

    // MARK: Encoding

    @Test func positionDeviceRoundTripsAndOlderBuildsIgnoreIt() throws {
        var chapter = SyncChapter(url: "/c/1")
        chapter.lastPageRead = Stamped(22, at: 10)
        chapter.lastPageDevice = phoneDevice
        let data = try JSONEncoder().encode(chapter)
        #expect(String(bytes: data, encoding: .utf8)?.contains(#""pd":{"#) == true)
        #expect(try JSONDecoder().decode(SyncChapter.self, from: data) == chapter)
        let old = try JSONDecoder().decode(OldChapter.self, from: data)
        #expect(old.url == "/c/1")
        #expect(old.lastPageRead == Stamped(22, at: 10))
    }

    @Test func filesWithoutTheKeyOrWithAMalformedOneDecode() throws {
        let plain = try JSONDecoder().decode(SyncChapter.self, from: Data(#"{"u": "/c/1", "p": [3, 5]}"#.utf8))
        #expect(plain.lastPageDevice == nil)
        #expect(plain.lastPageRead == Stamped(3, at: 5))
        let odd = #"{"u": "/c/1", "p": [3, 5], "pd": 7}"#
        let decoded = try JSONDecoder().decode(SyncChapter.self, from: Data(odd.utf8))
        #expect(decoded.lastPageDevice == nil)
        #expect(decoded.lastPageRead.value == 3)
    }

    // MARK: Merging

    @Test func theNewerPositionBringsItsDevice() {
        var older = SyncChapter(url: "/c/1")
        older.lastPageRead = Stamped(4, at: 100)
        older.lastPageDevice = phoneDevice
        var newer = SyncChapter(url: "/c/1")
        newer.lastPageRead = Stamped(9, at: 200)
        newer.lastPageDevice = tabletDevice
        for order in [[older, newer], [newer, older]] {
            let merged = SyncMerge.mergeChapters(order)
            #expect(merged.first?.lastPageRead.value == 9)
            #expect(merged.first?.lastPageDevice == tabletDevice)
        }
    }

    @Test func aRelayedPositionKeepsTheKnownDevice() {
        var original = SyncChapter(url: "/c/1")
        original.lastPageRead = Stamped(4, at: 100)
        original.lastPageDevice = phoneDevice
        // An older build passing the same position on, without the device.
        var relayed = SyncChapter(url: "/c/1")
        relayed.lastPageRead = Stamped(4, at: 100)
        for order in [[original, relayed], [relayed, original]] {
            #expect(SyncMerge.mergeChapters(order).first?.lastPageDevice == phoneDevice)
        }
    }

    // MARK: Database

    @Test func positionsSetHereAreLabelledWithThisDevice() async throws {
        try await phone.addManga()
        try await phone.at(1000)
        try await phone.database.setProgress(
            chapterID: phone.chapterID("1"),
            lastPageRead: 22,
            pagesLeft: 8,
            read: false
        )
        let chapter = try await phone.database.syncSnapshot(device: phoneDevice).manga[0].chapters
            .first { $0.url == "/m/1/c/1" }
        #expect(chapter?.lastPageDevice == phoneDevice)
        #expect(chapter?.lastPageRead == Stamped(22, at: 1000))
        // Shown locally as this device's own position: no other device to name.
        let mangaID = try #require(try await phone.mangaID())
        let position = try #require(try await phone.database.latestReadingPosition(mangaID: mangaID))
        #expect(position.page == 22)
        #expect(position.device == nil)
        #expect(position.updatedAt == 1000)
    }

    @Test func anotherDevicesPositionIsRememberedAndPassedOn() async throws {
        try await phone.addManga()
        try await tablet.addManga()
        try await phone.at(1000)
        try await phone.database.setProgress(
            chapterID: phone.chapterID("2"),
            lastPageRead: 22,
            pagesLeft: 8,
            read: false
        )
        let snapshot = try await phone.database.syncSnapshot(device: phoneDevice)
        _ = try await tablet.database.applySync([snapshot], device: tabletDevice)

        let tabletManga = try #require(try await tablet.mangaID())
        let position = try #require(try await tablet.database.latestReadingPosition(mangaID: tabletManga))
        #expect(position.device == phoneDevice)
        #expect(position.page == 22)
        #expect(position.updatedAt == 1000)
        #expect(try await position.chapterID == (tablet.chapterID("2")))
        // The tablet republishes the phone's position as the phone's.
        let republished = try await tablet.database.syncSnapshot(device: tabletDevice).manga[0].chapters
            .first { $0.url == "/m/1/c/2" }
        #expect(republished?.lastPageDevice == phoneDevice)

        // Reading on the tablet makes the position its own again.
        try await tablet.at(2000)
        try await tablet.database.setProgress(
            chapterID: tablet.chapterID("2"),
            lastPageRead: 25,
            pagesLeft: 5,
            read: false
        )
        let local = try #require(try await tablet.database.latestReadingPosition(mangaID: tabletManga))
        #expect(local.device == nil)
        #expect(local.page == 25)
        let back = try await tablet.database.syncSnapshot(device: tabletDevice)
        _ = try await phone.database.applySync([back], device: phoneDevice)
        let phoneManga = try #require(try await phone.mangaID())
        let onPhone = try #require(try await phone.database.latestReadingPosition(mangaID: phoneManga))
        #expect(onPhone.device == tabletDevice)
        #expect(onPhone.page == 25)
    }

    @Test func positionsFromOlderBuildsHaveNoDevice() async throws {
        try await phone.addManga()
        try await tablet.addManga()
        try await phone.at(1000)
        try await phone.database.setProgress(
            chapterID: phone.chapterID("1"),
            lastPageRead: 3,
            pagesLeft: 8,
            read: false
        )
        // An older build publishes no device.
        let snapshot = try await phone.database.syncSnapshot()
        _ = try await tablet.database.applySync([snapshot], device: tabletDevice)
        let mangaID = try #require(try await tablet.mangaID())
        let position = try #require(try await tablet.database.latestReadingPosition(mangaID: mangaID))
        #expect(position.page == 3)
        #expect(position.device == nil)
    }
}
