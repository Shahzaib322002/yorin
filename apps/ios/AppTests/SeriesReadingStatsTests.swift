import Foundation
import MangaData
import Testing
@testable import Tachiyomi

/// A series' reading stats: the pace in chapters a day and the "finish in N days" estimate.
struct SeriesReadingStatsTests {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Tallinn") ?? .gmt
        return calendar
    }

    func millis(day: Int, hour: Int = 20) -> Millis {
        let date = calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour)) ?? .now
        return Millis(date.timeIntervalSince1970 * 1000)
    }

    @Test func paceCountsEveryDayFromFirstToLatestRead() {
        // 10 chapters over the 1st to the 5th: 2 a day, 7 unread → 4 days.
        let finishes = (0 ..< 10).map { millis(day: 1 + $0 / 2, hour: 10 + $0) }
        let record = SeriesReadingRecord(
            timeRead: 2 * 3_600_000 + 5 * 60000,
            finishTimes: finishes,
            firstRead: millis(day: 1, hour: 9),
            lastRead: millis(day: 5, hour: 22)
        )
        let stats = SeriesReadingStats(record: record, unread: 7, calendar: calendar)
        #expect(stats.chaptersFinished == 10)
        #expect(stats.readingDays == 5)
        #expect(stats.chaptersPerDay == 2)
        #expect(stats.daysToFinish == 4)
        #expect(stats.paceText == "At your pace you'll finish in 4 days")
        #expect(stats.summary == "2h 5m read · 2 chapters a day")
    }

    @Test func aSingleDayIsOneDayNotZero() {
        let perDay = SeriesReadingStats.chaptersPerDay(
            finished: 3,
            from: Date(timeIntervalSince1970: 1000),
            to: Date(timeIntervalSince1970: 2000),
            calendar: calendar
        )
        #expect(perDay == 3)
    }

    @Test func noFinishesMeansNoPace() {
        let record = SeriesReadingRecord(timeRead: 60000, firstRead: millis(day: 2), lastRead: millis(day: 2))
        let stats = SeriesReadingStats(record: record, unread: 12, calendar: calendar)
        #expect(stats.chaptersPerDay == nil)
        #expect(stats.daysToFinish == nil)
        #expect(stats.paceText == "Finish a chapter to get an estimate")
        #expect(stats.summary == "1m read")
    }

    @Test func caughtUpNeedsNoPace() {
        #expect(SeriesReadingStats.daysToFinish(unread: 0, perDay: nil) == 0)
        #expect(SeriesReadingStats.daysToFinish(unread: 0, perDay: 3) == 0)
    }

    @Test func estimateRoundsUp() {
        #expect(SeriesReadingStats.daysToFinish(unread: 5, perDay: 2) == 3)
        #expect(SeriesReadingStats.daysToFinish(unread: 1, perDay: 0.25) == 4)
        #expect(SeriesReadingStats.daysToFinish(unread: 4, perDay: 0) == nil)
    }

    @Test func neverReadHasNothingToShow() {
        let stats = SeriesReadingStats(record: SeriesReadingRecord(), unread: 20, calendar: calendar)
        #expect(!stats.hasHistory)
    }

    @Test func texts() {
        #expect(SeriesReadingStats.durationText(30) == "Under a minute")
        #expect(SeriesReadingStats.durationText(45 * 60) == "45m")
        #expect(SeriesReadingStats.durationText(2 * 3600) == "2h")
        #expect(SeriesReadingStats.durationText(3 * 3600 + 20 * 60) == "3h 20m")
        #expect(SeriesReadingStats.rateText(2.5) == "2.5")
        #expect(SeriesReadingStats.rateText(1.0) == "1")
        #expect(SeriesReadingStats.rateText(0.333) == "0.3")
    }

    @Test func libraryLinkRoundTrips() {
        #expect(AppLink(rawValue: AppLink.library.rawValue) == .library)
        #expect(AppLink.library.destination.tab == .library)
        #expect(AppLink.library.destination.path.isEmpty)
    }
}
