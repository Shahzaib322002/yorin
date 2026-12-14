import Foundation
import Testing
@testable import MangaData

struct NovelContinueTests {
    private func chapters(_ count: Int) -> [NovelChapterRecord] {
        (0 ..< count).map { index in
            var chapter = NovelChapterRecord(
                novelID: 1, url: "/c\(index)", name: "Chapter \(index)", number: Double(index)
            )
            chapter.id = Int64(index + 1)
            return chapter
        }
    }

    @Test func continueRules() {
        var list = chapters(5)
        #expect(NovelContinue.chapter(in: list)?.id == 1)
        #expect(!NovelContinue.hasStarted(list))
        list[1].read = true
        list[1].lastRead = 10
        list[3].read = true
        list[3].lastRead = 20
        #expect(NovelContinue.chapter(in: list)?.id == 5)
        list[4].lastRead = 30
        #expect(NovelContinue.chapter(in: list)?.id == 5)
        list[4].read = true
        #expect(NovelContinue.chapter(in: list)?.id == 5)
        #expect(NovelContinue.hasStarted(list))
        #expect(NovelContinue.chapter(in: []) == nil)
    }

    /// What every row of a 3,000-chapter list used to cost, against once per update.
    @Test func threeThousandChaptersStayFast() {
        var list = chapters(3000)
        for index in 0 ..< 1500 {
            list[index].read = true
            list[index].lastRead = Int64(index + 1)
        }
        let clock = ContinuousClock()
        let once = clock.measure {
            let current = NovelContinue.chapter(in: list)
            let byID = NovelContinue.byID(list)
            var hits = 0
            for chapter in list where byID[chapter.id ?? 0] != nil && current != nil {
                hits += 1
            }
            #expect(hits == 3000)
        }
        print("NovelContinue 3000 rows, once per update: \(once)")
        #expect(once < .milliseconds(100))
    }
}
