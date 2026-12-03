import Foundation
import Testing
@testable import MangaData

/// The scanlators hidden per series in folder sync: the last change wins per series, the
/// value survives the file format, and it lands in `filtered_scanlators` on the other device.
struct SyncScanlatorTests {
    let key = SyncMangaKey(source: 7, url: "/m/1")

    func manga(_ scanlators: [String], at time: Millis) -> SyncManga {
        var manga = SyncManga(key: key)
        manga.title = "Title"
        manga.library = Stamped(SyncLibraryState(favorite: true, dateAdded: 100), at: 1)
        manga.excludedScanlators = Stamped(scanlators, at: time)
        return manga
    }

    func merged(_ entries: SyncManga...) -> SyncManga {
        SyncMerge.merge(entries.map { SyncSnapshot(manga: [$0]) }).snapshot.manga[0]
    }

    // MARK: Merge

    @Test func laterChangeWinsWhicheverOrder() {
        let older = manga(["Alpha"], at: 10)
        let newer = manga(["Beta", "Gamma"], at: 20)
        #expect(merged(older, newer).excludedScanlators == Stamped(["Beta", "Gamma"], at: 20))
        #expect(merged(newer, older).excludedScanlators == Stamped(["Beta", "Gamma"], at: 20))
    }

    @Test func clearingLaterBeatsAnOlderFilter() {
        let filtered = manga(["Alpha"], at: 10)
        let cleared = manga([], at: 30)
        #expect(merged(filtered, cleared).excludedScanlators.value.isEmpty)
    }

    @Test func neverChangedLosesToAnyChange() {
        let untouched = manga([], at: 0)
        let filtered = manga(["Alpha"], at: 5)
        #expect(merged(untouched, filtered).excludedScanlators.value == ["Alpha"])
    }

    @Test func tieIsTheSameOnEveryDevice() {
        let first = manga(["Alpha"], at: 10)
        let second = manga(["Beta"], at: 10)
        #expect(merged(first, second).excludedScanlators == merged(second, first).excludedScanlators)
    }

    @Test func otherFieldsMergeOnTheirOwn() {
        var first = manga(["Alpha"], at: 50)
        first.chapterFlags = Stamped(1, at: 10)
        var second = manga(["Beta"], at: 20)
        second.chapterFlags = Stamped(2, at: 40)
        let result = merged(first, second)
        #expect(result.excludedScanlators.value == ["Alpha"])
        #expect(result.chapterFlags.value == 2)
    }

    // MARK: File format

    @Test func roundTripsAndIsOmittedWhenUnset() throws {
        let filtered = manga(["Alpha", "Beta"], at: 42)
        let data = try JSONEncoder().encode(filtered)
        #expect(try JSONDecoder().decode(SyncManga.self, from: data).excludedScanlators == filtered.excludedScanlators)

        let plain = try JSONEncoder().encode(manga([], at: 0))
        let text = String(bytes: plain, encoding: .utf8) ?? ""
        #expect(!text.contains("\"xs\""))
        #expect(try JSONDecoder().decode(SyncManga.self, from: plain).excludedScanlators == Stamped([], at: 0))
    }

    // MARK: Database

    @Test func filterTravelsToTheOtherDevice() async throws {
        let phone = try SyncTestDevice()
        let tablet = try SyncTestDevice()
        let phoneID = try await phone.addManga()
        try await tablet.addManga()
        try await tablet.sync(with: phone)
        try await phone.sync(with: tablet)

        try await phone.at(1000)
        try await phone.database.setExcludedScanlators(["Beta", "Alpha"], mangaID: phoneID)
        #expect(try await phone.stamp("manga", "7\n/m/1", SyncSchema.scanlatorsField) == 1000)
        let published = try await phone.database.syncSnapshot().manga.first { $0.key == key }
        #expect(published?.excludedScanlators == Stamped(["Alpha", "Beta"], at: 1000))

        try await tablet.sync(with: phone)
        let tabletID = try #require(try await tablet.mangaID())
        #expect(try await tablet.database.manga(id: tabletID)?.excludedScanlators == ["Alpha", "Beta"])

        // A later change on the tablet wins back on the phone.
        try await tablet.at(2000)
        try await tablet.database.setExcludedScanlators([], mangaID: tabletID)
        try await phone.sync(with: tablet)
        #expect(try await phone.database.manga(id: phoneID)?.excludedScanlators.isEmpty == true)
    }
}
