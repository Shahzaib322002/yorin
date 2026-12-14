import Testing
@testable import MangaData

struct NovelTrackRulesTests {
    private func track(
        status: NovelTrackRules.Status = .planToRead,
        read: Double = 0,
        total: Int = 0
    ) -> NovelTrackRecord {
        var track = NovelTrackRecord(novelID: 1, trackerID: 2, remoteID: 9, title: "T")
        track.status = status.rawValue
        track.lastChapterRead = read
        track.totalChapters = total
        return track
    }

    @Test func onlyWholeChaptersOfAtLeastOneAreSent() {
        #expect(NovelTrackRules.trackerChapter(48) == 48)
        #expect(NovelTrackRules.trackerChapter(12.5) == 12)
        #expect(NovelTrackRules.trackerChapter(0) == nil)
        #expect(NovelTrackRules.trackerChapter(-1) == nil)
        #expect(NovelTrackRules.trackerChapter(.nan) == nil)
    }

    @Test func localProgressIsTheHighestReadChapter() {
        var one = NovelChapterRecord(novelID: 1, url: "/1", name: "1", number: 1)
        one.read = true
        var five = NovelChapterRecord(novelID: 1, url: "/5", name: "5", number: 5)
        five.read = true
        let unread = NovelChapterRecord(novelID: 1, url: "/9", name: "9", number: 9)
        #expect(NovelTrackRules.localProgress([one, five, unread]) == 5)
        #expect(NovelTrackRules.localProgress([unread]) == 0)
    }

    @Test func readingMovesForwardOnlyAndStartsTheEntry() throws {
        let next = try #require(NovelTrackRules.onChapterRead(track(), chapter: 3, now: 1000))
        #expect(next.lastChapterRead == 3 && next.status == 1 && next.startDate == 1000)
        #expect(NovelTrackRules.onChapterRead(next, chapter: 3, now: 2000) == nil)
        #expect(NovelTrackRules.onChapterRead(next, chapter: 2, now: 2000) == nil)
        #expect(NovelTrackRules.onChapterRead(track(status: .completed), chapter: 9, now: 1) == nil)
        #expect(NovelTrackRules.onChapterRead(track(), chapter: 0, now: 1) == nil)
    }

    @Test func theLastChapterCompletes() throws {
        let done = try #require(NovelTrackRules.onChapterRead(
            track(status: .reading, read: 4, total: 5),
            chapter: 5,
            now: 77
        ))
        #expect(done.status == 2 && done.finishDate == 77)
        let rereading = try #require(NovelTrackRules.onChapterRead(
            track(status: .rereading, read: 4, total: 5), chapter: 5, now: 77
        ))
        #expect(rereading.status == 2 && rereading.finishDate == 0 && rereading.startDate == 0)
    }

    @Test func pickingAStatusFillsWhatItImplies() {
        let completed = NovelTrackRules.withStatus(track(read: 2, total: 40), .completed, now: 9)
        #expect(completed.lastChapterRead == 40 && completed.finishDate == 9 && completed.startDate == 9)
        let reading = NovelTrackRules.withStatus(track(), .reading, now: 9)
        #expect(reading.startDate == 9 && reading.finishDate == 0)
        #expect(NovelTrackRules.withStatus(track(read: 7), .rereading, now: 9).lastChapterRead == 0)
        #expect(NovelTrackRules.withStatus(track(read: 7), .onHold, now: 9).lastChapterRead == 7)
    }

    @Test func aChapterCountSetByHandCanGoBack() {
        let forward = NovelTrackRules.withProgress(track(), chapter: 4, now: 5)
        #expect(forward.lastChapterRead == 4 && forward.status == 1)
        let back = NovelTrackRules.withProgress(forward, chapter: 2, now: 6)
        #expect(back.lastChapterRead == 2 && back.status == 1)
        #expect(NovelTrackRules.withProgress(track(), chapter: -3, now: 1).lastChapterRead == 0)
    }

    @Test func aFreshTrackIsPlannedOrReading() {
        let planned = NovelTrackRules.fresh(
            novelID: 1, trackerID: 2, remoteID: 3, title: "T", total: 30, url: "u", localProgress: 0, now: 1
        )
        #expect(planned.status == 5 && planned.totalChapters == 30 && planned.remoteURL == "u")
        let reading = NovelTrackRules.fresh(
            novelID: 1, trackerID: 2, remoteID: 3, title: "T", total: 30, url: "u", localProgress: 6, now: 1
        )
        #expect(reading.status == 1 && reading.lastChapterRead == 6 && reading.startDate == 1)
    }

    @Test func booksListHardcoverFirstAndOtherNovelsLast() {
        let ids = [2, 1, 7702]
        #expect(NovelTrackRules.trackerOrder(ids, kind: .book) == [7702, 2, 1])
        #expect(NovelTrackRules.trackerOrder(ids, kind: .light) == [2, 1, 7702])
        #expect(NovelTrackRules.trackerOrder([7702, 2], kind: .web) == [2, 7702])
    }
}
