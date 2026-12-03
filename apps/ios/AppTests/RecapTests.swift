import Foundation
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

struct RecapPeriodTests {
    private func calendar(_ zone: String = "Europe/Tallinn") -> Calendar {
        var calendar = RecapPeriod.calendar(timeZone: TimeZone(identifier: zone)!)
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    private func date(
        _ calendar: Calendar,
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int = 0,
        _ minute: Int = 0
    ) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func weeksStartOnMondayInLocalTime() throws {
        let calendar = calendar()
        // Sunday night belongs to the week that started the Monday before.
        let sunday = try #require(RecapPeriod(
            .week,
            containing: date(calendar, 2026, 11, 15, 23, 59),
            calendar: calendar
        ))
        #expect(sunday.start == date(calendar, 2026, 11, 9))
        #expect(sunday.end == date(calendar, 2026, 11, 16))
        #expect(sunday.key == "week-2026-W46")
        // Monday midnight starts the next one.
        let monday = try #require(RecapPeriod(.week, containing: date(calendar, 2026, 11, 16), calendar: calendar))
        #expect(monday.start == date(calendar, 2026, 11, 16))
        #expect(monday == sunday.next(calendar: calendar))
        #expect(monday.previous(calendar: calendar) == sunday)
        #expect(calendar.component(.weekday, from: monday.start) == 2)
    }

    @Test func aWeekAcrossNewYearKeepsItsISONumber() throws {
        let calendar = calendar()
        // 2026 has 53 ISO weeks; its last runs Mon 28 Dec 2026 to Sun 3 Jan 2027.
        let week = try #require(RecapPeriod(.week, containing: date(calendar, 2027, 1, 2, 12), calendar: calendar))
        #expect(week.key == "week-2026-W53")
        #expect(week.start == date(calendar, 2026, 12, 28))
        #expect(week.title(calendar: calendar, now: date(calendar, 2027, 1, 5)) == "Dec 28 – Jan 3")
    }

    @Test func monthEdges() throws {
        let calendar = calendar()
        let january = try #require(RecapPeriod(
            .month,
            containing: date(calendar, 2028, 1, 31, 23, 59),
            calendar: calendar
        ))
        #expect(january.key == "month-2028-01")
        #expect(!january.contains(date(calendar, 2028, 2, 1)))
        let february = try #require(january.next(calendar: calendar))
        #expect(february.key == "month-2028-02")
        #expect(february.start == date(calendar, 2028, 2, 1))
        // A leap year's February.
        #expect(february.days(calendar: calendar).count == 29)
        #expect(february.previous(calendar: calendar) == january)
        #expect(january.title(calendar: calendar, now: date(calendar, 2028, 3, 1)) == "January")
        #expect(january.title(calendar: calendar, now: date(calendar, 2029, 3, 1)) == "January 2028")
    }

    @Test func weeksAcrossDaylightSavingChangesHaveSevenLocalDays() throws {
        let calendar = calendar()
        // Clocks go back on Sunday 25 October 2026 in Tallinn: a 169 hour week.
        let autumn = try #require(RecapPeriod(.week, containing: date(calendar, 2026, 10, 25, 12), calendar: calendar))
        #expect(autumn.end.timeIntervalSince(autumn.start) == 169 * 3600)
        let days = autumn.days(calendar: calendar)
        #expect(days.count == 7)
        #expect(days.allSatisfy { calendar.component(.hour, from: $0) == 0 })
        #expect(days.last == date(calendar, 2026, 10, 25))
        // Late Sunday after the change is still that week.
        #expect(autumn.contains(date(calendar, 2026, 10, 25, 23, 30)))
        // And forward on Sunday 29 March 2026: 167 hours.
        let spring = try #require(RecapPeriod(.week, containing: date(calendar, 2026, 3, 29, 12), calendar: calendar))
        #expect(spring.end.timeIntervalSince(spring.start) == 167 * 3600)
        #expect(spring.days(calendar: calendar).count == 7)
        let october = try #require(RecapPeriod(.month, containing: date(calendar, 2026, 10, 10), calendar: calendar))
        #expect(october.days(calendar: calendar).count == 31)
    }

    @Test func theSameInstantFallsInDifferentWeeksByTimeZone() throws {
        let tallinn = calendar()
        // Monday 01:00 in Tallinn is still Sunday in New York.
        let instant = date(tallinn, 2026, 11, 16, 1)
        let local = try #require(RecapPeriod(.week, containing: instant, calendar: tallinn))
        let newYork = try #require(RecapPeriod(.week, containing: instant, calendar: calendar("America/New_York")))
        #expect(local.key == "week-2026-W47")
        #expect(newYork.key == "week-2026-W46")
    }

    @Test func relativeTitles() throws {
        let calendar = calendar()
        let now = date(calendar, 2026, 11, 12, 10)
        let thisWeek = try #require(RecapPeriod(.week, containing: now, calendar: calendar))
        #expect(thisWeek.relativeTitle(calendar: calendar, now: now) == "This week")
        #expect(thisWeek.previous(calendar: calendar)?.relativeTitle(calendar: calendar, now: now) == "Last week")
        #expect(thisWeek.title(calendar: calendar, now: now) == "Nov 9 – 15")
    }
}

struct RecapAggregationTests {
    private var calendar: Calendar {
        var calendar = RecapPeriod.calendar(timeZone: TimeZone(identifier: "UTC")!)
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    private let minute: Millis = 60000

    private func millis(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 11) -> Millis {
        let date = calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
        return Millis(date.timeIntervalSince1970 * 1000)
    }

    private func entry(_ time: Millis, _ manga: Int64) -> ReadingSessionEntry {
        let titles: [Int64: String] = [1: "Alpha", 2: "Beta", 3: "Gamma"]
        let genres: [Int64: String] = [1: "Action, Comedy", 2: "Romance", 3: "Action"]
        return ReadingSessionEntry(
            lastRead: time,
            timeRead: 10 * minute,
            mangaID: manga,
            title: titles[manga]!,
            genre: genres[manga]
        )
    }

    private func info(_ id: Int64, _ title: String, status: Int, total: Int, read: Int) -> RecapSeriesInfo {
        var manga = MangaRecord(source: 1, manga: SManga(url: "/\(id)", title: title))
        manga.id = id
        manga.status = status
        return RecapSeriesInfo(manga: manga, totalChapters: total, readChapters: read)
    }

    /// Week 45 of 2026 (Mon 2 – Sun 8 November) and two chapters the week before.
    private var library: RecapLibrary {
        let entries = [
            entry(millis(27, 20, month: 10), 1),
            entry(millis(27, 21, month: 10), 1),
            entry(millis(2, 1), 1),
            entry(millis(2, 1, 20), 1),
            entry(millis(3, 0, 30), 2),
            entry(millis(3, 3), 2),
            entry(millis(4, 20), 2),
            entry(millis(6, 14), 3),
            entry(millis(6, 15), 3),
            entry(millis(6, 16), 3),
        ]
        let series: [Int64: RecapSeriesInfo] = [
            1: info(1, "Alpha", status: 1, total: 10, read: 10),
            2: info(2, "Beta", status: 2, total: 5, read: 5),
            3: info(3, "Gamma", status: 1, total: 50, read: 3),
        ]
        return RecapLibrary(entries: entries, series: series, calendar: calendar)
    }

    private var week: RecapPeriod {
        RecapPeriod(.week, containing: Date(timeIntervalSince1970: Double(millis(4, 12)) / 1000), calendar: calendar)!
    }

    private var later: Date {
        Date(timeIntervalSince1970: Double(millis(20, 12)) / 1000)
    }

    @Test func totalsAndComparison() {
        let recap = library.recap(for: week, now: later)
        #expect(recap.totals == RecapTotals(chapters: 8, time: 80 * minute, series: 3))
        #expect(recap.previous == RecapTotals(chapters: 2, time: 20 * minute, series: 1))
        #expect(recap.chaptersChange == 3)
        #expect(recap.seriesChange == 2)
        #expect(!recap.isInProgress)
        #expect(library.periods(.week).map(\.key) == ["week-2026-W45", "week-2026-W44"])
        #expect(library.periods(.month).map(\.key) == ["month-2026-11", "month-2026-10"])
    }

    @Test func seriesStartedAndFinished() {
        let recap = library.recap(for: week, now: later)
        #expect(recap.topSeries.map(\.title) == ["Beta", "Gamma", "Alpha"])
        // Alpha was first read the week before.
        #expect(recap.newSeries.map(\.title) == ["Beta", "Gamma"])
        #expect(recap.finished == [
            Recap.Finished(mangaID: 1, title: "Alpha", completed: false),
            Recap.Finished(mangaID: 2, title: "Beta", completed: true),
        ])
        #expect(recap.manga[3]?.title == "Gamma")
        #expect(recap.genres.first?.name == "Action")
    }

    @Test func daysStreaksAndTimeOfDay() throws {
        let recap = library.recap(for: week, now: later)
        #expect(recap.days.map(\.chapters) == [2, 2, 1, 0, 3, 0, 0])
        #expect(recap.longestStreak == 3)
        let busiest = try #require(recap.busiestDay)
        #expect(calendar.component(.day, from: busiest.date) == 6)
        #expect(recap.afterMidnight == 4)
        #expect(recap.slots.map(\.chapters) == [0, 3, 1, 4])
        #expect(recap.busiestSlot?.part == .night)
    }

    @Test func headlinesForTheWeek() {
        let recap = library.recap(for: week, now: later)
        #expect(recap.headlines.map(\.text) == [
            "Night owl: 50% after midnight",
            "Caught up on 2 series",
            "Up 300% on last week",
        ])
    }

    @Test func anUnfinishedPeriodIsInProgress() {
        let midweek = Date(timeIntervalSince1970: Double(millis(4, 12)) / 1000)
        #expect(library.recap(for: week, now: midweek).isInProgress)
    }

    @Test func longestStreakCountsConsecutiveDays() {
        let days = [1, 0, 2, 3, 1, 0, 4].enumerated().map {
            Recap.Day(date: Date(timeIntervalSince1970: Double($0.offset) * 86400), chapters: $0.element, time: 0)
        }
        #expect(Recap.longestStreak(days) == 3)
        #expect(Recap.longestStreak([]) == 0)
    }
}

struct RecapHeadlineTests {
    private var calendar: Calendar {
        var calendar = RecapPeriod.calendar(timeZone: TimeZone(identifier: "UTC")!)
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    /// The week of Monday 9 November 2026.
    private var week: RecapPeriod {
        RecapPeriod(
            .week,
            containing: calendar.date(from: DateComponents(year: 2026, month: 11, day: 11))!,
            calendar: calendar
        )!
    }

    private var now: Date {
        week.end.addingTimeInterval(3600)
    }

    private func recap(chapters: Int, previous: Int = 0) -> Recap {
        var recap = Recap(period: week)
        recap.totals = RecapTotals(chapters: chapters, time: 0, series: 1)
        recap.previous = RecapTotals(chapters: previous, time: 0, series: 1)
        return recap
    }

    private func earlier(_ chapters: [Int: Int]) -> [(period: RecapPeriod, totals: RecapTotals)] {
        chapters.keys.sorted().compactMap { back in
            calendar.date(byAdding: .weekOfYear, value: -back, to: week.start)
                .flatMap { RecapPeriod(.week, containing: $0, calendar: calendar) }
                .map { ($0, RecapTotals(chapters: chapters[back]!, time: 0, series: 1)) }
        }
    }

    @Test func biggestSinceNamesTheMonthOfTheLastBiggerPeriod() {
        // Six weeks back is the week of 28 September.
        let earlier = earlier([1: 5, 2: 6, 3: 4, 6: 25])
        let headline = RecapHeadlines.record(recap(chapters: 20), earlier: earlier, calendar: calendar, now: now)
        #expect(headline?.text == "Your biggest week since September")
    }

    @Test func biggestYetWhenNothingBeatsIt() {
        let earlier = earlier([1: 5, 2: 6, 3: 4])
        #expect(RecapHeadlines.record(recap(chapters: 20), earlier: earlier, calendar: calendar, now: now)?.text
            == "Your biggest week yet")
    }

    @Test func noRecordWhenARecentPeriodWasBiggerOrHistoryIsShort() {
        #expect(RecapHeadlines.record(
            recap(chapters: 20),
            earlier: earlier([1: 5, 2: 30, 3: 4]),
            calendar: calendar,
            now: now
        ) == nil)
        #expect(RecapHeadlines.record(
            recap(chapters: 20),
            earlier: earlier([1: 5, 2: 6]),
            calendar: calendar,
            now: now
        ) == nil)
        #expect(RecapHeadlines.record(
            recap(chapters: 3),
            earlier: earlier([1: 1, 2: 1, 3: 1]),
            calendar: calendar,
            now: now
        ) == nil)
    }

    @Test func habitsNeedEnoughReading() {
        var owl = recap(chapters: 10)
        owl.afterMidnight = 6
        #expect(RecapHeadlines.nightOwl(owl)?.text == "Night owl: 60% after midnight")
        owl.afterMidnight = 3
        #expect(RecapHeadlines.nightOwl(owl) == nil)
        var few = recap(chapters: 2)
        few.afterMidnight = 2
        #expect(RecapHeadlines.nightOwl(few) == nil)
        var bird = recap(chapters: 10)
        bird.beforeNine = 5
        #expect(RecapHeadlines.earlyBird(bird)?.text == "Early bird: 50% before 9 AM")
    }

    @Test func streaksAndHooked() {
        var everyDay = recap(chapters: 14)
        everyDay.longestStreak = 7
        #expect(RecapHeadlines.streak(everyDay)?.text == "Seven for seven: you read every day")
        everyDay.longestStreak = 4
        #expect(RecapHeadlines.streak(everyDay)?.text == "4 days in a row")
        everyDay.longestStreak = 3
        #expect(RecapHeadlines.streak(everyDay) == nil)
        var hooked = recap(chapters: 20)
        hooked.topSeries = [ReadingInsights.Series(mangaID: 1, title: "Alpha", chapters: 12, time: 0)]
        #expect(RecapHeadlines.hooked(hooked)?.text == "Hooked on Alpha: 12 chapters")
        hooked.topSeries = [ReadingInsights.Series(mangaID: 1, title: "Alpha", chapters: 9, time: 0)]
        #expect(RecapHeadlines.hooked(hooked) == nil)
    }

    @Test func aQuieterPeriodOnlyOnceItHasEnded() {
        var quiet = recap(chapters: 5, previous: 20)
        #expect(RecapHeadlines.change(quiet)?.text == "A quieter week: 75% fewer chapters")
        quiet.isInProgress = true
        #expect(RecapHeadlines.change(quiet) == nil)
        #expect(RecapHeadlines.change(recap(chapters: 9, previous: 6))?.text == "Up 50% on last week")
        #expect(RecapHeadlines.change(recap(chapters: 7, previous: 6)) == nil)
    }

    @Test func atMostThreeAndASummaryWhenNothingStandsOut() {
        var busy = recap(chapters: 20, previous: 5)
        busy.afterMidnight = 10
        busy.beforeNine = 8
        busy.longestStreak = 7
        let headlines = RecapHeadlines.make(for: busy, earlier: [], calendar: calendar, now: now)
        #expect(headlines.map(\.kind) == [.nightOwl, .earlyBird, .streak])
        let plain = RecapHeadlines.make(for: recap(chapters: 1), earlier: [], calendar: calendar, now: now)
        #expect(plain.map(\.text) == ["1 chapter across 1 series"])
        #expect(RecapHeadlines.make(for: recap(chapters: 0), earlier: [], calendar: calendar, now: now).isEmpty)
    }
}

struct RecapReminderTests {
    private var calendar: Calendar {
        var calendar = RecapPeriod.calendar(timeZone: TimeZone(identifier: "UTC")!)
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    private func date(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    @Test func lastWeekOnceItHasEnded() {
        let now = date(11, 11)
        let ready = RecapReminder.ready(readDates: [date(11, 5)], now: now, calendar: calendar, seen: [])
        #expect(ready?.key == "week-2026-W45")
        #expect(RecapReminder
            .ready(readDates: [date(11, 5)], now: now, calendar: calendar, seen: ["week-2026-W45"]) == nil)
        // Nothing read last week: no card, even with reading this week.
        #expect(RecapReminder.ready(readDates: [date(11, 10)], now: now, calendar: calendar, seen: []) == nil)
    }

    @Test func lastMonthFirstInTheWeekAfterItEnds() {
        let now = date(11, 3)
        let dates = [date(10, 15), date(10, 28)]
        #expect(RecapReminder.ready(readDates: dates, now: now, calendar: calendar, seen: [])?.key == "month-2026-10")
        // Once the month is seen, last week (26 Oct – 1 Nov).
        #expect(RecapReminder.ready(readDates: dates, now: now, calendar: calendar, seen: ["month-2026-10"])?.key
            == "week-2026-W44")
        // More than a week after the month ended, only weeks.
        #expect(RecapReminder.ready(readDates: dates, now: date(11, 9), calendar: calendar, seen: []) == nil)
    }

    @Test func seenPeriodsAreRemembered() throws {
        let defaults = try #require(UserDefaults(suiteName: "RecapReminderTests"))
        defaults.removePersistentDomain(forName: "RecapReminderTests")
        let week = try #require(RecapPeriod(.week, containing: date(11, 5), calendar: calendar))
        RecapReminder.markSeen(week, defaults: defaults)
        RecapReminder.markSeen(week, defaults: defaults)
        #expect(RecapReminder.seen(defaults: defaults) == ["week-2026-W45"])
        defaults.removePersistentDomain(forName: "RecapReminderTests")
    }
}

struct RecapBadgeTests {
    @Test func anUnfinishedPeriodOnlyShowsRises() throws {
        let calendar = try RecapPeriod.calendar(timeZone: #require(TimeZone(identifier: "UTC")))
        let start = Date(timeIntervalSince1970: 1_794_355_200)
        let period = try #require(RecapPeriod(.week, containing: start, calendar: calendar))
        var recap = Recap(period: period)
        #expect(recap.badge(-0.3) == -0.3)
        recap.isInProgress = true
        #expect(recap.badge(-0.3) == nil)
        #expect(recap.badge(0.4) == 0.4)
        #expect(recap.badge(nil) == nil)
    }
}
