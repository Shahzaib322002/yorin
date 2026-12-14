import Testing
@testable import NovelCore

struct NovelReadingTests {
    @Test func countsWordsOutsideTags() {
        #expect(NovelReadingMath.wordCount(html: "<p>One two <b>three</b></p>\n<p>four</p>") == 4)
        #expect(NovelReadingMath.wordCount(html: "") == 0)
    }

    @Test func usesMeasuredSpeedOnlyAfterTenMinutes() {
        #expect(NovelReadingMath.wordsPerMinute(wordsRead: 5000, readMs: 5 * 60000) == 230)
        #expect(NovelReadingMath.wordsPerMinute(wordsRead: 4000, readMs: 10 * 60000) == 400)
        #expect(NovelReadingMath.wordsPerMinute(wordsRead: 100_000, readMs: 10 * 60000) == 600)
    }

    @Test func timeLabels() {
        #expect(NovelReadingMath.timeLeftLabel(minutes: 6) == "6 min left")
        #expect(NovelReadingMath.timeLeftLabel(minutes: 80) == "1 h 20 min left")
        #expect(NovelReadingMath.timeLeftLabel(minutes: 180) == "about 3 h left")
        #expect(NovelReadingMath.timeLeftLabel(minutes: 0) == "")
        #expect(NovelReadingMath.chapterStatus(progression: 0.4, chapterWords: 2300, wordsPerMinute: 230)
            == "40% · 6 min left in chapter")
        #expect(NovelReadingMath.bookStatus(progress: 0.15, minutesLeft: 180) == "15% · about 3 h left")
    }

    @Test func noZeroPercent() {
        #expect(NovelReadingMath.percentLabel(0) == nil)
        #expect(NovelReadingMath.percentLabel(0.004) == nil)
        #expect(NovelReadingMath.percentLabel(0.005) == "1%")
        #expect(NovelReadingMath.percentLabel(1.2) == "100%")
        #expect(NovelReadingMath.bookStatus(progress: 0.001, minutesLeft: 180) == "about 3 h left")
        #expect(NovelReadingMath.bookStatus(progress: 0, minutesLeft: 0) == "Just started")
    }

    @Test func readsVolumeAndNumber() {
        #expect(NovelChapterNaming.volume(in: "Vol. 3 Ch. 12") == 3)
        #expect(NovelChapterNaming.chapterNumber(in: "Volume 2 - Chapter 7.5") == 7.5)
        #expect(NovelChapterNaming.volume(in: "Prologue") == nil)
    }

    @Test func groupsByVolumeInListOrder() {
        let groups = NovelChapterGrouping.groups([1.0, 1, 2, -1, 2], volume: { $0 })
        #expect(groups.map(\.title) == ["Volume 1", "Volume 2", "Chapters"])
        #expect(groups.map(\.items.count) == [2, 2, 1])
        #expect(NovelChapterGrouping.groups([-1.0, -1], volume: { $0 }).count == 1)
    }
}
