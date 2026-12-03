import Foundation
import Testing
@testable import MangaData

/// The merge on its own: last writer wins per field, tombstones, read/unread races, category
/// renames and same-name categories, and that the result does not depend on order or on how
/// often it is applied.
struct SyncMergeTests {
    let key = SyncMangaKey(source: 7, url: "/m/1")

    func manga(favorite: Bool = true, at time: Millis = 1, _ change: (inout SyncManga) -> Void = { _ in
    }) -> SyncManga {
        var manga = SyncManga(key: key)
        manga.title = "Title"
        manga.library = Stamped(SyncLibraryState(favorite: favorite, dateAdded: 100), at: time)
        change(&manga)
        return manga
    }

    func chapter(_ url: String = "/c/1", read: Bool, at time: Millis) -> SyncChapter {
        var chapter = SyncChapter(url: url)
        chapter.read = Stamped(read, at: time)
        return chapter
    }

    func merged(_ snapshots: SyncSnapshot...) -> SyncSnapshot {
        SyncMerge.merge(snapshots).snapshot
    }

    @Test func laterChangeWinsPerField() {
        let first = manga { $0.viewerFlags = Stamped(1, at: 10); $0.chapterFlags = Stamped(5, at: 30) }
        let second = manga { $0.viewerFlags = Stamped(2, at: 20); $0.chapterFlags = Stamped(6, at: 25) }
        let result = merged(SyncSnapshot(manga: [first]), SyncSnapshot(manga: [second])).manga[0]
        #expect(result.viewerFlags == Stamped(2, at: 20))
        #expect(result.chapterFlags == Stamped(5, at: 30))
    }

    @Test func removalBeatsAnOlderAddAndAReAddBeatsTheRemoval() {
        let added = manga(favorite: true, at: 10)
        let removed = manga(favorite: false, at: 20)
        #expect(merged(SyncSnapshot(manga: [added]), SyncSnapshot(manga: [removed])).manga[0].library.value
            .favorite == false)
        let reAdded = manga(favorite: true, at: 30)
        let result = merged(
            SyncSnapshot(manga: [added]),
            SyncSnapshot(manga: [removed]),
            SyncSnapshot(manga: [reAdded])
        )
        #expect(result.manga[0].library.value.favorite)
        #expect(result.manga[0].library.updatedAt == 30)
    }

    @Test func readAndUnreadRaces() {
        let readEarly = manga { $0.chapters = [chapter(read: true, at: 10)] }
        let unreadLater = manga { $0.chapters = [chapter(read: false, at: 20)] }
        let readLatest = manga { $0.chapters = [chapter(read: true, at: 30)] }
        let unreadSameTime = manga { $0.chapters = [chapter(read: false, at: 30)] }

        // An explicit unread after the read wins.
        #expect(merged(SyncSnapshot(manga: [readEarly]), SyncSnapshot(manga: [unreadLater])).manga[0]
            .chapters[0].read.value == false)
        // Read again later wins over the unread.
        #expect(merged(SyncSnapshot(manga: [unreadLater]), SyncSnapshot(manga: [readLatest])).manga[0]
            .chapters[0].read.value == true)
        // At the same instant, read wins, whichever order the files come in.
        #expect(merged(SyncSnapshot(manga: [readLatest]), SyncSnapshot(manga: [unreadSameTime])).manga[0]
            .chapters[0].read.value == true)
        #expect(merged(SyncSnapshot(manga: [unreadSameTime]), SyncSnapshot(manga: [readLatest])).manga[0]
            .chapters[0].read.value == true)
    }

    @Test func historyTakesTheLatestReadAndRespectsClearing() {
        var first = SyncChapter(url: "/c/1")
        first.lastRead = 100
        first.timeRead = 5000
        var second = SyncChapter(url: "/c/1")
        second.lastRead = 200
        second.timeRead = 3000
        let both = SyncMerge.mergeChapters([first, second])[0]
        #expect(both.lastRead == 200)
        #expect(both.timeRead == 5000)
        #expect(both.hasHistory)

        var cleared = SyncChapter(url: "/c/1")
        cleared.historyCleared = 250
        #expect(!SyncMerge.mergeChapters([first, second, cleared])[0].hasHistory)
        var readAgain = SyncChapter(url: "/c/1")
        readAgain.lastRead = 300
        #expect(SyncMerge.mergeChapters([first, cleared, readAgain])[0].hasHistory)
    }

    @Test func categoryRenameAndDeletion() {
        let original = SyncCategory(id: "a", name: Stamped("Reading", at: 5), order: Stamped(0, at: 5))
        let renamed = SyncCategory(id: "a", name: Stamped("Current", at: 20), order: Stamped(0, at: 5))
        let reordered = SyncCategory(id: "a", name: Stamped("Reading", at: 5), order: Stamped(3, at: 15))
        let result = merged(
            SyncSnapshot(categories: [original]),
            SyncSnapshot(categories: [renamed]),
            SyncSnapshot(categories: [reordered])
        ).categories
        #expect(result.count == 1)
        #expect(result[0].name.value == "Current")
        #expect(result[0].order.value == 3)

        // A deletion stays a deletion even if another device renamed it afterwards.
        let deleted = SyncCategory(id: "a", name: Stamped(""), deleted: Stamped(true, at: 10))
        let after = merged(SyncSnapshot(categories: [renamed]), SyncSnapshot(categories: [deleted])).categories
        #expect(after[0].deleted.value)
    }

    @Test func sameNameCategoriesBecomeOne() {
        let mine = SyncCategory(id: "b", name: Stamped("Reading", at: 1))
        let theirs = SyncCategory(id: "a", name: Stamped("reading ", at: 2))
        let other = SyncCategory(id: "c", name: Stamped("Done", at: 1))
        let inMine = manga { $0.categories = Stamped(["b", "c"], at: 4) }
        let result = SyncMerge.merge([
            SyncSnapshot(categories: [mine, other], manga: [inMine]),
            SyncSnapshot(categories: [theirs]),
        ])
        #expect(result.categoryAliases == ["b": "a"])
        #expect(result.snapshot.categories.map(\.id) == ["a", "c"])
        #expect(result.snapshot.manga[0].categories.value == ["a", "c"])
    }

    @Test func trackFieldsMergeSeparatelyAndRemovalsStick() {
        let link = SyncTrackLink(mediaID: 42, title: "On AniList")
        let statusChange = SyncTrack(syncID: 2, link: Stamped(link, at: 1), status: Stamped(1, at: 10))
        let scoreChange = SyncTrack(syncID: 2, link: Stamped(link, at: 1), score: Stamped(9, at: 12))
        let first = manga { $0.tracks = [statusChange] }
        let second = manga { $0.tracks = [scoreChange] }
        let track = merged(SyncSnapshot(manga: [first]), SyncSnapshot(manga: [second])).manga[0].tracks[0]
        #expect(track.status.value == 1)
        #expect(track.score.value == 9)

        let removed = manga {
            $0.tracks = [SyncTrack(syncID: 2, link: Stamped(link), deleted: Stamped(true, at: 15))]
        }
        #expect(merged(SyncSnapshot(manga: [first]), SyncSnapshot(manga: [removed])).manga[0].tracks[0].deleted.value)
    }

    @Test func mergeIsIdempotentAndOrderIndependentAcrossThreeDevices() {
        let inA = manga(at: 5) {
            $0.categories = Stamped(["a"], at: 5)
            $0.chapters = [chapter("/c/1", read: true, at: 6), chapter("/c/2", read: true, at: 8)]
        }
        let deviceA = SyncSnapshot(categories: [SyncCategory(id: "a", name: Stamped("Reading", at: 3))], manga: [inA])
        let inB = manga(at: 5) {
            $0.chapters = [chapter("/c/2", read: false, at: 12)]
            $0.customInfo = Stamped(SyncCustomInfo(title: "Mine"), at: 11)
        }
        let renamed = SyncCategory(id: "a", name: Stamped("Now reading", at: 9))
        let deviceB = SyncSnapshot(categories: [renamed], manga: [inB])
        let deviceC = SyncSnapshot(
            manga: [manga(favorite: false, at: 4) { $0.viewerFlags = Stamped(3, at: 2) }]
        )
        let orders = [
            [deviceA, deviceB, deviceC], [deviceA, deviceC, deviceB], [deviceB, deviceA, deviceC],
            [deviceB, deviceC, deviceA], [deviceC, deviceA, deviceB], [deviceC, deviceB, deviceA],
        ]
        let results = Set(orders.map { SyncMerge.merge($0) })
        #expect(results.count == 1)
        let result = SyncMerge.merge([deviceA, deviceB, deviceC])
        #expect(SyncMerge.merge([result.snapshot]) == result)
        #expect(SyncMerge.merge([result.snapshot, deviceA, deviceB, deviceC]).snapshot == result.snapshot)

        let entry = result.snapshot.manga[0]
        #expect(entry.library.value.favorite)
        #expect(entry.chapters.map(\.read.value) == [true, false])
        #expect(entry.customInfo.value?.title == "Mine")
        #expect(entry.viewerFlags.value == 3)
        #expect(result.snapshot.categories[0].name.value == "Now reading")
    }

    @Test func compactEncodingRoundTrips() throws {
        var entry = manga { $0.chapters = [SyncChapter(url: "/c/untouched"), chapter(read: true, at: 9)] }
        entry.customInfo = Stamped(SyncCustomInfo(title: "Edited", status: 2), at: 3)
        let snapshot = SyncSnapshot(categories: [SyncCategory(id: "x", name: Stamped("A", at: 1))], manga: [entry])
        let data = try JSONEncoder().encode(snapshot)
        let json = try #require(String(bytes: data, encoding: .utf8))
        #expect(!json.contains("\"b\""), "Defaults are left out: \(json)")
        #expect(try JSONDecoder().decode(SyncSnapshot.self, from: data) == snapshot)
    }
}
