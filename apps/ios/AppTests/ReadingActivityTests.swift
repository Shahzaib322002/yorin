import Foundation
import MangaData
import Testing
@testable import Tachiyomi

struct ReadingActivityTests {
    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    /// A moment in `zone`, as millis.
    private func at(_ zone: String, _ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Millis {
        let date = calendar(zone).date(from: DateComponents(
            year: year, month: month, day: day, hour: hour, minute: minute
        ))!
        return Millis(date.timeIntervalSince1970 * 1000)
    }

    private func date(_ millis: Millis) -> Date {
        Date(timeIntervalSince1970: Double(millis) / 1000)
    }

    @Test func weeklyTotalsCountTheLastSevenDays() {
        let zone = "Europe/Tallinn"
        let now = date(at(zone, 2026, 11, 11, 20))
        let entries = [
            ReadingLogEntry(lastRead: at(zone, 2026, 11, 11, 9), timeRead: 600_000),
            ReadingLogEntry(lastRead: at(zone, 2026, 11, 11, 8), timeRead: 300_000),
            ReadingLogEntry(lastRead: at(zone, 2026, 11, 5, 0, 30), timeRead: 60000), // six days back
            ReadingLogEntry(lastRead: at(zone, 2026, 11, 4, 23, 30), timeRead: 999_000), // seven days back
        ]
        let activity = ReadingActivity(entries: entries, now: now, calendar: calendar(zone))
        #expect(activity.chapters == 3)
        #expect(activity.timeRead == 960_000)
        #expect(activity.days.count == 7)
        #expect(activity.days.map(\.chapters) == [1, 0, 0, 0, 0, 0, 2])
        #expect(activity.maxPerDay == 2)
        #expect(activity.readToday)
        #expect(activity.hasHistory)
    }

    @Test func streakCountsConsecutiveDaysEndingToday() {
        let zone = "UTC"
        let now = date(at(zone, 2026, 11, 11, 12))
        let entries = [11, 10, 9, 7].map { ReadingLogEntry(lastRead: at(zone, 2026, 11, $0, 10), timeRead: 0) }
        #expect(ReadingActivity(entries: entries, now: now, calendar: calendar(zone)).streak == 3)
    }

    @Test func streakSurvivesUntilTheDayEndsAndBreaksAfterAGap() {
        let zone = "UTC"
        let entries = [10, 9].map { ReadingLogEntry(lastRead: at(zone, 2026, 11, $0, 22), timeRead: 0) }
        let today = ReadingActivity(entries: entries, now: date(at(zone, 2026, 11, 11, 8)), calendar: calendar(zone))
        #expect(today.streak == 2)
        #expect(!today.readToday)
        let later = ReadingActivity(entries: entries, now: date(at(zone, 2026, 11, 12, 8)), calendar: calendar(zone))
        #expect(later.streak == 0)
        #expect(ReadingActivity(entries: [], now: .now, calendar: calendar(zone)).streak == 0)
    }

    @Test func daysFollowTheCalendarsTimeZone() {
        // 23:30 UTC on the 10th is already the 11th in Tokyo and still the 10th in New York.
        let read = at("UTC", 2026, 11, 10, 23, 30)
        let earlier = at("UTC", 2026, 11, 10, 3)
        let entries = [ReadingLogEntry(lastRead: read, timeRead: 0), ReadingLogEntry(lastRead: earlier, timeRead: 0)]
        let now = date(at("UTC", 2026, 11, 11, 4))
        // Tokyo: the 10th (12:00) and the 11th (08:30) are two days; now is the 11th, 13:00.
        let tokyo = ReadingActivity(entries: entries, now: now, calendar: calendar("Asia/Tokyo"))
        #expect(tokyo.streak == 2)
        #expect(tokyo.readToday)
        // New York: the 9th (22:00) and the 10th (18:30); now is the 10th, 23:00.
        let newYork = ReadingActivity(entries: entries, now: now, calendar: calendar("America/New_York"))
        #expect(newYork.streak == 2)
        #expect(newYork.readToday)
        #expect(newYork.days.last?.chapters == 1)
        // UTC: both on the 10th; now is the 11th, so yesterday keeps a one-day streak.
        let utc = ReadingActivity(entries: entries, now: now, calendar: calendar("UTC"))
        #expect(utc.streak == 1)
        #expect(!utc.readToday)
        #expect(utc.days.suffix(2).map(\.chapters) == [2, 0])
    }

    @Test func streakCrossesDaylightSavingChanges() {
        // Clocks go back in Tallinn on 25 October 2026; that day has 25 hours.
        let zone = "Europe/Tallinn"
        let entries = [24, 25, 26].map { ReadingLogEntry(lastRead: at(zone, 2026, 10, $0, 23, 30), timeRead: 0) }
        let now = date(at(zone, 2026, 10, 26, 23, 45))
        #expect(ReadingActivity(entries: entries, now: now, calendar: calendar(zone)).streak == 3)
    }
}
