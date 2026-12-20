import Testing
@testable import NovelCore

struct NovelContinuousTests {
    private let order: [Int64] = [10, 11, 12, 13]

    @Test func appendsTheChapterAfterTheLastLoaded() {
        #expect(NovelContinuous.nextToAppend(chapterIDs: order, loaded: [11]) == 2)
        #expect(NovelContinuous.nextToAppend(chapterIDs: order, loaded: [11, 12]) == 3)
    }

    @Test func stopsAtTheEndOfTheBook() {
        #expect(NovelContinuous.nextToAppend(chapterIDs: order, loaded: [12, 13]) == nil)
        #expect(NovelContinuous.nextToAppend(chapterIDs: order, loaded: []) == nil)
        #expect(NovelContinuous.nextToAppend(chapterIDs: order, loaded: [99]) == nil)
    }

    @Test func prependsTheChapterBeforeTheFirstLoaded() {
        #expect(NovelContinuous.previousToPrepend(chapterIDs: order, loaded: [12, 13]) == 1)
        #expect(NovelContinuous.previousToPrepend(chapterIDs: order, loaded: [10, 11]) == nil)
        #expect(NovelContinuous.previousToPrepend(chapterIDs: order, loaded: []) == nil)
    }

    @Test func crossingDownFinishesEveryChapterPassed() {
        #expect(NovelContinuous.crossing(from: 11, to: 12, order: order)
            == NovelContinuous.Crossing(finished: [11], backwards: false))
        // A fast scroll skipped a short chapter.
        #expect(NovelContinuous.crossing(from: 10, to: 12, order: order)
            == NovelContinuous.Crossing(finished: [10, 11], backwards: false))
    }

    @Test func crossingUpFinishesNothing() {
        #expect(NovelContinuous.crossing(from: 12, to: 11, order: order)
            == NovelContinuous.Crossing(finished: [], backwards: true))
    }

    @Test func noCrossingWithinOneChapterOrForUnknownOnes() {
        #expect(NovelContinuous.crossing(from: 11, to: 11, order: order) == nil)
        #expect(NovelContinuous.crossing(from: 11, to: 99, order: order) == nil)
    }

    @Test func dividerDetailFromWords() {
        #expect(NovelContinuous.dividerDetail(words: 2070, wordsPerMinute: 230) == "about 9 min")
        #expect(NovelContinuous.dividerDetail(words: 40, wordsPerMinute: 230) == "under 1 min")
        #expect(NovelContinuous.dividerDetail(words: 0, wordsPerMinute: 230).isEmpty)
    }

    @Test func autoScrollSpeedSteps() {
        #expect(NovelAutoScroll.clamped(0) == 1)
        #expect(NovelAutoScroll.clamped(99) == 10)
        #expect(NovelAutoScroll.startStep(saved: 0) == 3)
        #expect(NovelAutoScroll.startStep(saved: 6) == 6)
        #expect(NovelAutoScroll.wordsPerMinute(step: 3) == 219)
        #expect(NovelAutoScroll.label(step: 3) == "Speed 3 \u{B7} about 219 words a minute")
    }
}
