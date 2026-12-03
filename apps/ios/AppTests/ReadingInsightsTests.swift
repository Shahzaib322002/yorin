import Foundation
import MangaData
import Testing
@testable import Tachiyomi

struct ReadingInsightsTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    /// Wednesday 2026-11-11 00:00 UTC.
    private let base: Millis = 1_794_355_200_000
    private let minute: Millis = 60000
    private let hour: Millis = 3_600_000

    private func entry(
        at offset: Millis,
        read: Millis = 0,
        manga: Int64 = 1,
        title: String = "A",
        genre: String? = nil
    ) -> ReadingSessionEntry {
        ReadingSessionEntry(lastRead: base + offset, timeRead: read, mangaID: manga, title: title, genre: genre)
    }

    // MARK: Binge detection

    @Test func chaptersWithShortGapsFormOneSession() {
        // 20:00–20:10, 20:15–20:25, 20:50–21:00 (25 min gap: same session), then 22:00 (gap 60 min).
        let entries = [
            entry(at: 20 * hour + 10 * minute, read: 10 * minute),
            entry(at: 20 * hour + 25 * minute, read: 10 * minute),
            entry(at: 21 * hour, read: 10 * minute),
            entry(at: 22 * hour + 5 * minute, read: 5 * minute),
        ]
        let sessions = ReadingInsights.sessions(entries)
        #expect(sessions.map(\.chapters) == [3, 1])
        #expect(sessions[0].duration == 60 * 60)
        let binge = ReadingInsights.longest(sessions)
        #expect(binge?.chapters == 3)
    }

    @Test func aGapOfThirtyMinutesOrMoreSplits() {
        let entries = [entry(at: 0, read: 0), entry(at: 30 * minute, read: 0)]
        #expect(ReadingInsights.sessions(entries).count == 2)
        let close = [entry(at: 0, read: 0), entry(at: 29 * minute, read: 0)]
        #expect(ReadingInsights.sessions(close).map(\.chapters) == [2])
    }

    @Test func averageSessionIgnoresUntimedOnes() {
        let insights = ReadingInsights(
            entries: [
                entry(at: 10 * hour, read: 20 * minute),
                entry(at: 15 * hour, read: 0),
                entry(at: 18 * hour, read: 40 * minute),
            ],
            now: ReadingInsights.date(base + 23 * hour),
            calendar: calendar
        )
        #expect(insights.sessionCount == 3)
        #expect(abs((insights.averageSession ?? 0) - 30 * 60) < 0.001)
    }

    // MARK: Buckets

    @Test func hourAndWeekdayBuckets() {
        let entries = [
            entry(at: 22 * hour), entry(at: 22 * hour + 40 * minute), entry(at: 7 * hour),
            // Thursday
            entry(at: 24 * hour + 22 * hour),
        ]
        let hours = ReadingInsights.hours(entries, calendar: calendar)
        #expect(hours.count == 24)
        #expect(hours[22].chapters == 3)
        #expect(hours[7].chapters == 1)
        let weekdays = ReadingInsights.weekdays(entries, calendar: calendar)
        // Monday first, as the calendar says.
        #expect(weekdays.map(\.value) == [2, 3, 4, 5, 6, 7, 1])
        #expect(weekdays.first { $0.value == 4 }?.chapters == 3)
        #expect(weekdays.first { $0.value == 5 }?.chapters == 1)
        let insights = ReadingInsights(entries: entries, now: ReadingInsights.date(base), calendar: calendar)
        #expect(insights.busiestHour?.value == 22)
        #expect(insights.busiestWeekday?.value == 4)
    }

    @Test func weeksCountBackwardsIncludingEmptyOnes() {
        let week: Millis = 7 * 24 * hour
        let entries = [entry(at: 0), entry(at: hour), entry(at: -week), entry(at: -20 * week)]
        let weeks = ReadingInsights.weeks(entries, now: ReadingInsights.date(base + hour), calendar: calendar)
        #expect(weeks.count == ReadingInsights.weeksShown)
        #expect(weeks.last?.chapters == 2)
        #expect(weeks[weeks.count - 2].chapters == 1)
        #expect(weeks.map(\.chapters).reduce(0, +) == 3)
        #expect(weeks.first.map { calendar.component(.weekday, from: $0.start) } == 2)
    }

    // MARK: Genres and series

    @Test func genresRankByTimeRead() {
        let entries = [
            entry(at: 0, read: 30 * minute, genre: "Action, Drama"),
            entry(at: hour, read: 5 * minute, manga: 2, genre: "Comedy, drama"),
            entry(at: 2 * hour, read: 5 * minute, manga: 2, genre: "Comedy"),
            entry(at: 3 * hour, read: 5 * minute, manga: 2, genre: "Comedy"),
        ]
        let (genres, byTime) = ReadingInsights.genres(entries)
        #expect(byTime)
        // Drama: 35 min (case ignored), Action: 30, Comedy: 15.
        #expect(genres.map(\.name) == ["Drama", "Action", "Comedy"])
        #expect(genres.first?.time == 35 * minute)
        #expect(genres.first?.chapters == 2)
    }

    @Test func genresFallBackToChapterCountWithoutReadingTime() {
        let entries = [
            entry(at: 0, genre: "Romance"),
            entry(at: hour, genre: "Horror, Romance"),
            entry(at: 2 * hour, genre: "Horror"),
            entry(at: 3 * hour, genre: "Romance"),
        ]
        let (genres, byTime) = ReadingInsights.genres(entries)
        #expect(!byTime)
        #expect(genres.map(\.name) == ["Romance", "Horror"])
        #expect(genres.map(\.chapters) == [3, 2])
    }

    @Test func mostReadSeriesByChapters() {
        let entries = [
            entry(at: 0, manga: 1, title: "One"), entry(at: 1, manga: 2, title: "Two"),
            entry(at: 2, manga: 2, title: "Two"), entry(at: 3, manga: 3, title: "Three"),
        ]
        let top = ReadingInsights.topSeries(entries)
        #expect(top.map(\.title) == ["Two", "One", "Three"])
    }

    @Test func emptyHistoryIsEmpty() {
        let insights = ReadingInsights(entries: [], now: Date(), calendar: calendar)
        #expect(insights.isEmpty)
        #expect(insights.longestBinge == nil && insights.averageSession == nil)
        #expect(insights.weeklyTrend == nil)
    }
}
