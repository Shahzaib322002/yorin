import Foundation
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

struct ReadingHabitsTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Tallinn")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(
            year: 2026,
            month: 11,
            day: day,
            hour: hour,
            minute: minute,
            second: second
        ))!
    }

    private func millis(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Millis {
        Millis(date(day, hour, minute).timeIntervalSince1970 * 1000)
    }

    // MARK: Today and the goal

    @Test func todayCountsFromLocalMidnight() {
        let times = [millis(13, 23, 59), millis(14, 0, 1), millis(14, 9), millis(14, 22)]
        let summary = HabitSummary(finishTimes: times, now: date(14, 23), goal: nil, calendar: calendar)
        #expect(summary.today == 3)
        #expect(summary.goal == nil)
        #expect(summary.remaining == nil)
    }

    @Test func goalStreakCountsDaysThatMetTheGoal() {
        // Two on the 11th (short), three on the 12th and 13th, one so far today.
        let times = [
            millis(11, 9),
            millis(11, 10),
            millis(12, 9),
            millis(12, 10),
            millis(12, 11),
            millis(13, 9),
            millis(13, 10),
            millis(13, 11),
            millis(14, 8),
        ]
        let summary = HabitSummary(finishTimes: times, now: date(14, 12), goal: 3, calendar: calendar)
        #expect(summary.today == 1)
        #expect(summary.goalStreak == 2)
        #expect(summary.remaining == 2)
        #expect(!summary.goalMet)
        let met = HabitSummary(
            finishTimes: times + [millis(14, 9), millis(14, 10)],
            now: date(14, 12),
            goal: 3,
            calendar: calendar
        )
        #expect(met.goalStreak == 3)
        #expect(met.goalMet)
        #expect(met.progress == 1)
    }

    @Test func goalStreakEndsAfterAMissedDay() {
        let times = [millis(12, 9), millis(12, 10)]
        let summary = HabitSummary(finishTimes: times, now: date(14, 12), goal: 2, calendar: calendar)
        #expect(summary.goalStreak == 0)
    }

    @Test func toastText() {
        #expect(HabitSummary.toastText(today: 7, goal: 10) == "Chapter 7 today · 3 left to goal")
        #expect(HabitSummary.toastText(today: 10, goal: 10) == "Chapter 10 today · Goal reached 🔥")
        #expect(HabitSummary.toastText(today: 12, goal: 10) == "Chapter 12 today")
        #expect(HabitSummary.toastText(today: 2, goal: nil) == "Chapter 2 today")
    }

    // MARK: Reading time

    @Test func clockCountsTimeBetweenPageTurns() {
        var clock = ReadingClock()
        clock.resume(at: date(14, 10))
        clock.activity(at: date(14, 10, 0, 30), calendar: calendar)
        clock.activity(at: date(14, 10, 1, 30), calendar: calendar)
        #expect(clock.takePending() == ["2026-11-14": 90000])
        #expect(clock.takePending().isEmpty)
    }

    @Test func clockCapsIdleStretches() {
        var clock = ReadingClock()
        clock.resume(at: date(14, 10))
        // Ten minutes on one page counts as two.
        clock.activity(at: date(14, 10, 10), calendar: calendar)
        #expect(clock.pending == ["2026-11-14": 120_000])
    }

    @Test func clockStopsWhilePaused() {
        var clock = ReadingClock()
        clock.resume(at: date(14, 10))
        clock.pause(at: date(14, 10, 0, 20), calendar: calendar)
        // Away for an hour: nothing counts until the reader is back.
        clock.activity(at: date(14, 11), calendar: calendar)
        clock.resume(at: date(14, 11, 5))
        clock.activity(at: date(14, 11, 5, 10), calendar: calendar)
        #expect(clock.pending == ["2026-11-14": 30000])
    }

    @Test func clockSplitsAtMidnight() {
        var clock = ReadingClock()
        clock.resume(at: date(13, 23, 59, 30))
        clock.activity(at: date(14, 0, 0, 30), calendar: calendar)
        #expect(clock.pending == ["2026-11-13": 30000, "2026-11-14": 30000])
    }

    // MARK: Catch-up

    private func series(lastRead: Millis, unread: Int, number: Double = 84) -> SeriesLastRead {
        var manga = MangaRecord(source: 1, manga: SManga(url: "/m", title: "Berserk"))
        manga.id = 7
        return SeriesLastRead(
            manga: manga,
            lastRead: lastRead,
            chapterID: 3,
            chapterName: "Chapter 84",
            chapterNumber: number,
            unread: unread
        )
    }

    @Test func catchUpAfterThirtyDaysWithUnreadChapters() {
        let now = date(14, 12)
        #expect(CatchUp.isDue(
            series(lastRead: millis(14, 12) - 30 * 86_400_000 - 3_600_000, unread: 23),
            now: now,
            calendar: calendar,
            hidden: [:]
        ))
        #expect(!CatchUp.isDue(
            series(lastRead: millis(14, 12) - 29 * 86_400_000, unread: 23),
            now: now,
            calendar: calendar,
            hidden: [:]
        ))
        #expect(!CatchUp.isDue(
            series(lastRead: millis(1, 12) - 60 * 86_400_000, unread: 0),
            now: now,
            calendar: calendar,
            hidden: [:]
        ))
    }

    @Test func hiddenCatchUpComesBackAfterAnotherRead() {
        let now = date(14, 12)
        let old = series(lastRead: millis(1, 12) - 40 * 86_400_000, unread: 5)
        #expect(!CatchUp.isDue(old, now: now, calendar: calendar, hidden: ["7": old.lastRead]))
        let later = series(lastRead: millis(1, 12) - 35 * 86_400_000, unread: 5)
        #expect(CatchUp.isDue(later, now: now, calendar: calendar, hidden: ["7": old.lastRead]))
    }

    @Test func catchUpText() {
        #expect(CatchUp.text(series(lastRead: 1, unread: 23)) == "You stopped at Ch. 84 · 23 new since")
        #expect(CatchUp.text(series(lastRead: 1, unread: 2, number: 84.5)) == "You stopped at Ch. 84.5 · 2 new since")
    }

    // MARK: Heatmap

    @Test func heatmapEndsOnTodayAndStartsWeeksOnTheFirstWeekday() {
        var monday = calendar
        monday.firstWeekday = 2
        // Saturday 14 November 2026.
        let weeks = HeatmapGrid.weeks(count: 2, today: date(14, 12), calendar: monday)
        #expect(weeks.count == 2)
        #expect(weeks[1].count == 6)
        #expect(weeks[1].first == monday.startOfDay(for: date(9, 12)))
        #expect(weeks[0].count == 7)
    }
}
