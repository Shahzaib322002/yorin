import Foundation
import Testing
@testable import Tachiyomi

struct UpdateNotificationTests {
    private func series(_ id: Int64, _ title: String, numbers: [Double]) -> UpdatedSeries {
        UpdatedSeries(
            mangaID: id,
            title: title,
            chapters: numbers.enumerated().map { index, number in
                .init(id: id * 100 + Int64(index), name: "Ch. \(number)", number: number)
            }
        )
    }

    @Test func singleChapterBody() {
        #expect(UpdateNotificationText.body(series(1, "Solo Leveling", numbers: [201])) == "Chapter 201")
    }

    @Test func severalChaptersBodyNamesTheNewest() {
        let solo = series(1, "Solo Leveling", numbers: [201, 200, 199])
        #expect(UpdateNotificationText.body(solo) == "Chapter 201 · and 2 more")
    }

    @Test func chapterLabels() {
        #expect(UpdateNotificationText.chapterLabel(.init(id: 1, name: "x", number: 12.5)) == "Chapter 12.5")
        #expect(UpdateNotificationText.chapterLabel(.init(id: 1, name: "Extra: Beach", number: -1)) == "Extra: Beach")
    }

    @Test func tapOpensReaderForOneChapterElseManga() {
        #expect(UpdateNotificationText.link(series(1, "A", numbers: [5])) == .reader(mangaID: 1, chapterID: 100))
        #expect(UpdateNotificationText.link(series(1, "A", numbers: [6, 5])) == .manga(1))
    }

    @Test func fewSeriesGetTheirOwnNotifications() {
        let updated = (1 ... 5).map { series(Int64($0), "S\($0)", numbers: [1]) } + [series(9, "Empty", numbers: [])]
        let plan = UpdateNotificationText.plan(updated)
        #expect(plan.summary?.title == "5 new chapters")
        #expect(plan.series.map(\.mangaID) == [1, 2, 3, 4, 5])
    }

    @Test func manySeriesGetOnlyTheSummary() {
        let updated = (1 ... 6).map { series(Int64($0), "S\($0)", numbers: [2, 1]) }
        let plan = UpdateNotificationText.plan(updated)
        #expect(plan.summary?.title == "12 new chapters")
        #expect(plan.series.isEmpty)
    }

    @Test func nothingNewMeansNoNotification() {
        let plan = UpdateNotificationText.plan([series(1, "A", numbers: [])])
        #expect(plan.summary == nil)
        #expect(plan.series.isEmpty)
    }

    @Test func whatsNewSentence() {
        #expect(UpdateNotificationText.whatsNew([]) == "No new chapters waiting from the last library update.")
        #expect(UpdateNotificationText.whatsNew([series(1, "Solo Leveling", numbers: [201])])
            == "1 new chapter: Solo Leveling.")
        let three = [
            series(1, "A", numbers: [2, 1]),
            series(2, "B", numbers: [1]),
            series(3, "C", numbers: [1]),
        ]
        #expect(UpdateNotificationText.whatsNew(three) == "4 new chapters across 3 series: A, B and C.")
        let five = (1 ... 5).map { series(Int64($0), "S\($0)", numbers: [1]) }
        #expect(UpdateNotificationText.whatsNew(five) == "5 new chapters across 5 series: S1, S2, S3 and 2 more.")
    }

    @MainActor
    @Test func lastUpdateRoundTrips() throws {
        let defaults = try #require(UserDefaults(suiteName: "update-notification-tests"))
        defer { defaults.removePersistentDomain(forName: "update-notification-tests") }
        let updated = [series(1, "A", numbers: [3, 2])]
        UpdateNotifier.remember(updated + [series(2, "B", numbers: [])], defaults: defaults)
        #expect(UpdateNotifier.lastUpdate(defaults: defaults) == updated)
    }
}
