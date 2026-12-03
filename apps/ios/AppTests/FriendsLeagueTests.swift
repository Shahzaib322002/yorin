import Foundation
import MangaData
import Testing
@testable import Tachiyomi

/// Fixtures shared by the league tests.
enum LeagueFixtures {
    static func zone(_ name: String) -> TimeZone {
        TimeZone(identifier: name)!
    }

    static func date(
        _ zone: String,
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int = 0,
        _ minute: Int = 0
    ) -> Date {
        LeagueCalendar.calendar(self.zone(zone)).date(from: DateComponents(
            year: year, month: month, day: day, hour: hour, minute: minute
        ))!
    }

    static func entry(
        _ id: String,
        chapters: Int,
        seconds: Int = 0,
        series: Int = 0,
        genres: [String: Int] = [:]
    ) -> BoardEntry {
        BoardEntry(
            userID: id,
            displayName: id.capitalized,
            chapters: chapters,
            seconds: seconds,
            series: series,
            genres: genres
        )
    }
}

struct FriendsHashTests {
    @Test func keysAreTheFirst32HexCharactersOfSHA256() {
        #expect(FriendsHash.seriesKey(sourceID: 1, mangaURL: "/manga/a") == "80f68ee5e91633713878aea2a16fa352")
        #expect(FriendsHash.clientID(sourceID: 1, mangaURL: "/manga/a", chapterURL: "/chapter/1")
            == "086c33067f5f5487e526196cc6d0c70d")
        #expect(FriendsHash.seriesKey(sourceID: 2_499_283_573_021_220_255, mangaURL: "/manga/x")
            == "6c0ba8cbbee6a0aece22045705e55396")
    }

    @Test func configNeedsBothValuesAndAddsTheScheme() {
        #expect(FriendsConfig.from(info: [:]) == nil)
        #expect(FriendsConfig.from(info: [FriendsConfig.urlKey: "", FriendsConfig.keyKey: "k"]) == nil)
        #expect(FriendsConfig.from(info: [FriendsConfig.urlKey: "$(FRIENDS_SUPABASE_URL)", FriendsConfig.keyKey: "k"])
            == nil)
        let bare = FriendsConfig.from(info: [FriendsConfig.urlKey: "abc.supabase.co/", FriendsConfig.keyKey: "k"])
        #expect(bare?.baseURL.absoluteString == "https://abc.supabase.co")
        let full = FriendsConfig.from(info: [
            FriendsConfig.urlKey: "https://abc.supabase.co",
            FriendsConfig.keyKey: "k",
        ])
        #expect(full?.baseURL.absoluteString == "https://abc.supabase.co")
    }

    @Test func parsesPostgresTimestamps() {
        let expected = Date(timeIntervalSince1970: 1_794_478_800.123)
        for text in [
            "2026-11-12T10:20:00.123456+00:00", "2026-11-12 10:20:00.123+00", "2026-11-12T12:20:00.123+02:00",
            "2026-11-12T10:20:00.123Z",
        ] {
            let parsed = FriendsJSON.parseDate(text)
            #expect(parsed.map { abs($0.timeIntervalSince(expected)) < 0.001 } == true, "\(text)")
        }
        #expect(FriendsJSON.parseDate("2026-11-12T10:20:00+00:00") != nil)
    }

    @Test func validNamesAreOneTo24Characters() {
        #expect(FriendsProfile.validName("  Kai ") == "Kai")
        #expect(FriendsProfile.validName("   ") == nil)
        #expect(FriendsProfile.validName(String(repeating: "a", count: 24)) != nil)
        #expect(FriendsProfile.validName(String(repeating: "a", count: 25)) == nil)
    }
}

struct LeaguePeriodTests {
    private let tallinn = "Europe/Tallinn"

    @Test func todayWeekAndMonthInTheLeagueZone() {
        // Wednesday 11 November 2026, 20:00 in Tallinn.
        let now = LeagueFixtures.date(tallinn, 2026, 11, 11, 20)
        let zone = LeagueFixtures.zone(tallinn)
        let today = LeagueCalendar.interval(.today, now: now, zone: zone)
        #expect(today.start == LeagueFixtures.date(tallinn, 2026, 11, 11))
        #expect(today.end == LeagueFixtures.date(tallinn, 2026, 11, 12))
        let week = LeagueCalendar.interval(.week, now: now, zone: zone)
        #expect(week.start == LeagueFixtures.date(tallinn, 2026, 11, 9))
        #expect(week.end == LeagueFixtures.date(tallinn, 2026, 11, 16))
        let month = LeagueCalendar.interval(.month, now: now, zone: zone)
        #expect(month.start == LeagueFixtures.date(tallinn, 2026, 11, 1))
        #expect(month.end == LeagueFixtures.date(tallinn, 2026, 12, 1))
        let all = LeagueCalendar.interval(.allTime, now: now, zone: zone)
        #expect(all.start == Date(timeIntervalSince1970: 946_684_800))
        #expect(all.end == now.addingTimeInterval(86400))
    }

    @Test func sundayBelongsToTheWeekStartingMonday() {
        let zone = LeagueFixtures.zone("America/New_York")
        let sunday = LeagueFixtures.date("America/New_York", 2026, 11, 15, 23, 30)
        let week = LeagueCalendar.interval(.week, now: sunday, zone: zone)
        #expect(week.start == LeagueFixtures.date("America/New_York", 2026, 11, 9))
        let monday = LeagueFixtures.date("America/New_York", 2026, 11, 16, 0, 5)
        #expect(LeagueCalendar.interval(.week, now: monday, zone: zone).start
            == LeagueFixtures.date("America/New_York", 2026, 11, 16))
    }

    @Test func daylightSavingChangesDayAndWeekLength() {
        // Clocks go back at 04:00 on Sunday 25 October 2026 in Tallinn.
        let zone = LeagueFixtures.zone(tallinn)
        let now = LeagueFixtures.date(tallinn, 2026, 10, 25, 12)
        let day = LeagueCalendar.interval(.today, now: now, zone: zone)
        #expect(day.duration == 25 * 3600)
        let week = LeagueCalendar.interval(.week, now: now, zone: zone)
        #expect(week.start == LeagueFixtures.date(tallinn, 2026, 10, 19))
        #expect(week.duration == 7 * 86400 + 3600)
        // Spring forward: 29 March 2026 has 23 hours.
        let spring = LeagueCalendar.interval(.today, now: LeagueFixtures.date(tallinn, 2026, 3, 29, 12), zone: zone)
        #expect(spring.duration == 23 * 3600)
    }

    @Test func dayKeysFollowTheZone() {
        let instant = LeagueFixtures.date("UTC", 2026, 11, 11, 23, 30)
        #expect(LeagueCalendar.dayKey(instant, zone: LeagueFixtures.zone("UTC")) == "2026-11-11")
        #expect(LeagueCalendar.dayKey(instant, zone: LeagueFixtures.zone(tallinn)) == "2026-11-12")
        #expect(LeagueCalendar.date(dayKey: "2026-11-12", zone: LeagueFixtures.zone(tallinn))
            == LeagueFixtures.date(tallinn, 2026, 11, 12))
    }

    @Test func completedPeriodsStartWithTheCreationPeriod() {
        let zone = LeagueFixtures.zone(tallinn)
        let created = LeagueFixtures.date(tallinn, 2026, 11, 9, 15)
        let now = LeagueFixtures.date(tallinn, 2026, 11, 11, 20)
        let days = LeagueCalendar.completed(.day, since: created, now: now, zone: zone)
        #expect(days.map { LeagueCalendar.dayKey($0.start, zone: zone) } == ["2026-11-09", "2026-11-10"])
        #expect(LeagueCalendar.completed(.week, since: created, now: now, zone: zone).isEmpty)
        let later = LeagueFixtures.date(tallinn, 2026, 11, 23, 1)
        #expect(LeagueCalendar.completed(.week, since: created, now: later, zone: zone).count == 2)
    }
}

struct LeagueMedalTests {
    private func scores(_ pairs: [(String, Int, Int)]) -> [String: LeagueScore] {
        Dictionary(uniqueKeysWithValues: pairs.map { ($0.0, LeagueScore(chapters: $0.1, seconds: $0.2)) })
    }

    @Test func twoPlayersGetGoldAndSilver() {
        #expect(LeagueMath.medals(scores([("a", 5, 0), ("b", 3, 0)])) == ["a": .gold, "b": .silver])
    }

    @Test func zeroForEveryoneAwardsNothing() {
        #expect(LeagueMath.medals(scores([("a", 0, 0), ("b", 0, 0), ("c", 0, 0)])).isEmpty)
    }

    @Test func tiesSharePlacesAndTimeBreaksChapterTies() {
        #expect(LeagueMath.medals(scores([("a", 4, 100), ("b", 4, 100)])) == ["a": .gold, "b": .gold])
        #expect(LeagueMath.medals(scores([("a", 4, 100), ("b", 4, 200)])) == ["b": .gold, "a": .silver])
        // 1, 1, 3: two golds and a bronze, no silver.
        #expect(LeagueMath.medals(scores([("a", 4, 0), ("b", 4, 0), ("c", 1, 0)]))
            == ["a": .gold, "b": .gold, "c": .bronze])
    }

    @Test func bronzeNeedsThreeMembers() {
        #expect(LeagueMath.medals(scores([("a", 5, 0), ("b", 3, 0), ("c", 1, 0)]))
            == ["a": .gold, "b": .silver, "c": .bronze])
        #expect(LeagueMath.medals(scores([("a", 5, 0), ("b", 3, 0), ("c", 1, 0), ("d", 0, 0)]))["d"] == nil)
    }

    @Test func cabinetCountsCompletedDaysWeeksAndMonths() {
        let tz = "Europe/Tallinn"
        let zone = LeagueFixtures.zone(tz)
        let created = LeagueFixtures.date(tz, 2026, 10, 26, 10) // a Monday
        let now = LeagueFixtures.date(tz, 2026, 11, 3, 12) // the next Tuesday
        let daily = [
            DailyRow(userID: "a", day: "2026-10-26", chapters: 3, seconds: 0),
            DailyRow(userID: "b", day: "2026-10-26", chapters: 1, seconds: 0),
            DailyRow(userID: "b", day: "2026-10-27", chapters: 2, seconds: 0),
            // Before the league: counts toward nothing on its own day.
            DailyRow(userID: "b", day: "2026-10-20", chapters: 9, seconds: 0),
            // Today: not complete yet.
            DailyRow(userID: "b", day: "2026-11-03", chapters: 9, seconds: 0),
        ]
        let cabinet = LeagueMath.cabinet(members: ["a", "b"], daily: daily, created: created, now: now, zone: zone)
        #expect(cabinet["a"]?[.day] == MedalCounts(gold: 1, silver: 1, bronze: 0))
        #expect(cabinet["b"]?[.day] == MedalCounts(gold: 1, silver: 1, bronze: 0))
        // Week of 26 Oct: a 3, b 3 → tie, both gold.
        #expect(cabinet["a"]?[.week] == MedalCounts(gold: 1))
        #expect(cabinet["b"]?[.week] == MedalCounts(gold: 1))
        // October is complete: b read 1 + 2 + 9 (20 Oct is in October, which the league saw end).
        #expect(cabinet["b"]?[.month] == MedalCounts(gold: 1))
        #expect(cabinet["a"]?[.month] == MedalCounts(silver: 1))
    }

    @Test func rankingUsesChaptersThenTimeThenName() {
        let board = [
            LeagueFixtures.entry("zed", chapters: 3, seconds: 10),
            LeagueFixtures.entry("amy", chapters: 3, seconds: 10),
            LeagueFixtures.entry("bob", chapters: 3, seconds: 50),
            LeagueFixtures.entry("cat", chapters: 7),
        ]
        #expect(LeagueMath.ranked(board).map(\.userID) == ["cat", "bob", "amy", "zed"])
    }

    @Test func standingSaysLeadingOrBehind() {
        let board = [LeagueFixtures.entry("me", chapters: 7), LeagueFixtures.entry("ana", chapters: 3)]
        #expect(LeagueMath.standing(of: "me", in: board)?.headline == "Leading by 4 chapters")
        #expect(LeagueMath.standing(of: "ana", in: board)?.headline == "Behind by 4 chapters")
        let tied = [LeagueFixtures.entry("me", chapters: 3), LeagueFixtures.entry("ana", chapters: 3)]
        #expect(LeagueMath.standing(of: "me", in: tied)?.headline == "Tied for first")
        #expect(LeagueMath.standing(of: "me", in: [LeagueFixtures.entry("me", chapters: 3)]) == nil)
    }

    @Test func dayWinsCompareEachDay() {
        let daily = [
            DailyRow(userID: "me", day: "2026-11-01", chapters: 4, seconds: 0),
            DailyRow(userID: "ana", day: "2026-11-01", chapters: 2, seconds: 0),
            DailyRow(userID: "ana", day: "2026-11-02", chapters: 1, seconds: 0),
            DailyRow(userID: "me", day: "2026-11-03", chapters: 2, seconds: 0),
            DailyRow(userID: "ana", day: "2026-11-03", chapters: 2, seconds: 0),
        ]
        let wins = LeagueMath.dayWins(me: "me", rival: "ana", daily: daily)
        #expect(wins.mine == 1)
        #expect(wins.theirs == 1)
    }
}

struct LeagueStreakTests {
    private let tz = "Europe/Tallinn"

    @Test func streakEndsTodayOrYesterday() {
        let zone = LeagueFixtures.zone(tz)
        let now = LeagueFixtures.date(tz, 2026, 11, 11, 9)
        #expect(LeagueMath.streak(days: ["2026-11-11", "2026-11-10", "2026-11-09", "2026-11-07"], now: now, zone: zone)
            == 3)
        #expect(LeagueMath.streak(days: ["2026-11-10", "2026-11-09"], now: now, zone: zone) == 2)
        #expect(LeagueMath.streak(days: ["2026-11-09", "2026-11-08"], now: now, zone: zone) == 0)
        #expect(LeagueMath.streak(days: [], now: now, zone: zone) == 0)
    }

    @Test func streakCrossesDaylightSavingAndMonths() {
        let zone = LeagueFixtures.zone(tz)
        let now = LeagueFixtures.date(tz, 2026, 11, 1, 22)
        let days: Set = ["2026-11-01", "2026-10-31", "2026-10-30", "2026-10-26", "2026-10-25", "2026-10-24"]
        #expect(LeagueMath.streak(days: days, now: now, zone: zone) == 3)
        let dst = LeagueFixtures.date(tz, 2026, 10, 26, 1)
        #expect(LeagueMath.streak(days: days, now: dst, zone: zone) == 3)
    }

    @Test func streaksIgnoreEmptyDays() {
        let now = LeagueFixtures.date(tz, 2026, 11, 11, 9)
        let streaks = LeagueMath.streaks(
            members: ["a", "b"],
            daily: [
                DailyRow(userID: "a", day: "2026-11-11", chapters: 0, seconds: 10),
                DailyRow(userID: "b", day: "2026-11-11", chapters: 1, seconds: 0),
            ],
            now: now,
            zone: LeagueFixtures.zone(tz)
        )
        #expect(streaks == ["a": 0, "b": 1])
    }
}
