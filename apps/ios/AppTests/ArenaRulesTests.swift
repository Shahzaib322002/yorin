import Foundation
import Testing
@testable import Tachiyomi

/// XP, levels, seasons, tiers, quests and achievements (backend/README.md, "Gamification").
struct ArenaXPTests {
    @Test func readsXPIsTenPerChapterPlusCappedMinutes() {
        #expect(ArenaXP.reads(chapters: 0, seconds: 0) == 0)
        #expect(ArenaXP.reads(chapters: 3, seconds: 600) == 40)
        // Minutes are floored.
        #expect(ArenaXP.reads(chapters: 1, seconds: 119) == 11)
        // At most 30 minutes per chapter.
        #expect(ArenaXP.reads(chapters: 1, seconds: 7200) == 40)
        #expect(ArenaXP.reads(chapters: 2, seconds: 3600) == 80)
        // Time without chapters earns nothing.
        #expect(ArenaXP.reads(chapters: 0, seconds: 5000) == 0)
        #expect(ArenaXP.reads(chapters: -2, seconds: -60) == 0)
    }

    @Test func totalAddsChallengeWinsAndQuests() {
        #expect(ArenaXP.total(readsXP: 40, challengeWins: 2, quests: 3) == 40 + 500 + 150)
    }

    @Test func theMinutesCapIsPerDay() {
        let days = [
            DailyRow(userID: "a", day: "2026-11-12", chapters: 1, seconds: 7200),
            DailyRow(userID: "a", day: "2026-11-13", chapters: 5, seconds: 0),
        ]
        // 10 + 30 on the first day, 50 on the second; summed totals would allow 120 minutes.
        #expect(ArenaXP.reads(days: days) == 90)
        #expect(ArenaXP.reads(chapters: 6, seconds: 7200) == 180)
    }

    @Test func levelThresholds() {
        #expect(ArenaLevel.threshold(1) == 100)
        #expect(ArenaLevel.threshold(2) == 300)
        #expect(ArenaLevel.threshold(3) == 600)
        #expect(ArenaLevel.threshold(10) == 5500)
        let cases: [(Int, Int)] = [
            (0, 0), (99, 0), (100, 1), (299, 1), (300, 2), (599, 2), (600, 3), (5499, 9), (5500, 10),
            (127_499, 49), (127_500, 50), (5_000_000, 315),
        ]
        for (xp, level) in cases {
            #expect(ArenaLevel(xp: xp).level == level, "\(xp) XP")
        }
        let level = ArenaLevel(xp: 450)
        #expect(level.floor == 300)
        #expect(level.next == 600)
        #expect(level.toNext == 150)
        #expect(abs(level.progress - 0.5) < 0.0001)
    }

    @Test func levelNames() {
        let cases: [(Int, String)] = [
            (0, "Novice Reader"), (1, "Novice Reader"), (4, "Novice Reader"), (5, "Page Turner"), (9, "Page Turner"),
            (10, "Chapter Chaser"), (14, "Chapter Chaser"), (15, "Binge Apprentice"), (20, "Manga Knight"),
            (25, "Arc Conqueror"), (29, "Arc Conqueror"), (30, "Volume Lord"), (39, "Volume Lord"),
            (40, "Otaku Sage"), (49, "Otaku Sage"), (50, "Legendary Reader"), (120, "Legendary Reader"),
        ]
        for (level, name) in cases {
            #expect(ArenaLevel.name(level) == name, "level \(level)")
        }
    }

    @Test func tiersBySeasonXP() {
        let cases: [(Int, ArenaTier)] = [
            (0, .bronze), (499, .bronze), (500, .silver), (1499, .silver), (1500, .gold), (2999, .gold),
            (3000, .platinum), (4999, .platinum), (5000, .diamond), (7999, .diamond), (8000, .legend), (90000, .legend),
        ]
        for (xp, tier) in cases {
            #expect(ArenaTier.tier(forXP: xp) == tier, "\(xp) XP")
        }
        #expect(ArenaTier.progress(xp: 1000) == 0.5)
        #expect(ArenaTier.progress(xp: 9000) == 1)
        #expect(ArenaTier.gold.next == .platinum)
        #expect(ArenaTier.legend.next == nil)
        #expect(ArenaTier.diamond.hex == 0x6AA8FF)
    }
}

struct ArenaSeasonTests {
    private let belgrade = "Europe/Belgrade"

    @Test func seasonsAreMonthsFromNovember2026() {
        let zone = LeagueFixtures.zone(belgrade)
        let november = ArenaSeason.containing(LeagueFixtures.date(belgrade, 2026, 11, 11, 12), zone: zone)
        #expect(november.number == 1)
        #expect(november.name == "Season 1 — November 2026")
        #expect(november.interval.start == LeagueFixtures.date(belgrade, 2026, 11, 1))
        #expect(november.interval.end == LeagueFixtures.date(belgrade, 2026, 12, 1))
        #expect(ArenaSeason.containing(LeagueFixtures.date(belgrade, 2026, 12, 5), zone: zone).number == 2)
        #expect(ArenaSeason.containing(LeagueFixtures.date(belgrade, 2027, 1, 1), zone: zone).name
            == "Season 3 — January 2027")
        #expect(ArenaSeason.containing(LeagueFixtures.date(belgrade, 2027, 11, 30), zone: zone).number == 13)
    }

    @Test func seasonFollowsTheArenaZone() {
        // 23:30 UTC on 30 November is already 1 December in Belgrade.
        let instant = LeagueFixtures.date("UTC", 2026, 11, 30, 23, 30)
        #expect(ArenaSeason.containing(instant, zone: LeagueFixtures.zone(belgrade)).number == 2)
        #expect(ArenaSeason.containing(instant, zone: LeagueFixtures.zone("UTC")).number == 1)
    }

    @Test func challengeWinsCountInTheMonthTheirEndFallsIn() {
        let zone = LeagueFixtures.zone(belgrade)
        let november = ArenaSeason.containing(LeagueFixtures.date(belgrade, 2026, 11, 20), zone: zone)
        #expect(november.owns(challengeEnd: LeagueFixtures.date(belgrade, 2026, 11, 16)))
        #expect(november.owns(challengeEnd: LeagueFixtures.date(belgrade, 2026, 11, 1)))
        // Ending at midnight on 1 December: December's.
        #expect(!november.owns(challengeEnd: LeagueFixtures.date(belgrade, 2026, 12, 1)))
    }

    @Test func pastSeasonsAreTheFinishedMonths() {
        let zone = LeagueFixtures.zone(belgrade)
        #expect(ArenaSeason.past(before: LeagueFixtures.date(belgrade, 2026, 11, 30), zone: zone).isEmpty)
        let past = ArenaSeason.past(before: LeagueFixtures.date(belgrade, 2027, 2, 3), zone: zone)
        #expect(past.map(\.number) == [1, 2, 3])
    }

    @Test func seasonXPIsMonthReadsPlusWinsWithoutQuests() {
        let zone = LeagueFixtures.zone(belgrade)
        let november = ArenaSeason.containing(LeagueFixtures.date(belgrade, 2026, 11, 20), zone: zone)
        let daily = [
            DailyRow(userID: "a", day: "2026-11-02", chapters: 1, seconds: 7200),
            DailyRow(userID: "a", day: "2026-11-03", chapters: 9, seconds: 0),
            DailyRow(userID: "a", day: "2026-12-01", chapters: 50, seconds: 0),
            DailyRow(userID: "b", day: "2026-11-05", chapters: 4, seconds: 0),
        ]
        let challenges = [
            ArenaFixtures.challenge(1, ends: LeagueFixtures.date(belgrade, 2026, 11, 16)),
            ArenaFixtures.challenge(2, ends: LeagueFixtures.date(belgrade, 2026, 12, 1)),
        ]
        let results = [
            1: [ChallengeScore(userID: "a", score: 3), ChallengeScore(userID: "b", score: 3)],
            2: [ChallengeScore(userID: "b", score: 9)],
        ]
        let xp = ArenaSnapshot.seasonXP(november, daily: daily, zone: zone, challenges: challenges, results: results)
        #expect(xp == ["a": 40 + 90 + 250, "b": 40 + 250])
    }
}

struct ArenaQuestTests {
    private let zone = LeagueFixtures.zone("Europe/Belgrade")

    @Test func questsForTheFirstDays() {
        let expected: [[ArenaQuest]] = [
            [.read3, .streak, .minutes20],
            [.read5, .twoSeries, .newSeries],
            [.afterTen, .minutes45, .streak],
            [.minutes20, .outRead, .twoSeries],
            [.newSeries, .beforeNine, .minutes45],
        ]
        for (day, quests) in expected.enumerated() {
            #expect(ArenaQuests.quests(dayIndex: day) == quests, "day \(day)")
        }
        // Every day has three different quests; before the epoch too.
        for day in -20 ... 60 {
            #expect(Set(ArenaQuests.quests(dayIndex: day)).count == 3, "day \(day)")
        }
        #expect(ArenaQuests.quests(dayIndex: 10) == ArenaQuests.quests(dayIndex: 0))
    }

    @Test func dayIndexCountsArenaDaysSince11November() {
        #expect(ArenaQuests.dayIndex(dayKey: "2026-11-11", zone: zone) == 0)
        #expect(ArenaQuests.dayIndex(dayKey: "2026-11-15", zone: zone) == 4)
        #expect(ArenaQuests.dayIndex(dayKey: "2026-11-10", zone: zone) == -1)
        #expect(ArenaQuests.dayIndex(dayKey: "2027-03-30", zone: zone) == 139)
        // 23:30 UTC on the 11th is the 12th in Belgrade.
        #expect(ArenaQuests.dayIndex(LeagueFixtures.date("UTC", 2026, 11, 11, 23, 30), zone: zone) == 1)
    }

    @Test func questProgress() {
        let stats = QuestDayStats(
            chapters: 4,
            seconds: 1250,
            series: 1,
            hours: [7: 1, 21: 3],
            newSeries: false,
            othersBest: 4
        )
        let values = Dictionary(uniqueKeysWithValues: ArenaQuest.allCases.map {
            ($0, ArenaQuests.progress($0, stats).done)
        })
        #expect(values == [
            .read3: true, .minutes20: true, .twoSeries: false, .beforeNine: true, .afterTen: false,
            .streak: true, .outRead: false, .read5: false, .newSeries: false, .minutes45: false,
        ])
        #expect(ArenaQuests.progress(.read5, stats).label == "4/5")
        #expect(ArenaQuests.progress(.minutes45, stats).label == "20/45 min")
        #expect(ArenaQuests.progress(.read3, stats).fraction == 1)
    }

    @Test func hourQuestsUseTheirWindows() {
        func done(_ quest: ArenaQuest, _ hour: Int) -> Bool {
            ArenaQuests.progress(quest, QuestDayStats(chapters: 1, hours: [hour: 1])).done
        }
        #expect(done(.beforeNine, 0))
        #expect(done(.beforeNine, 8))
        #expect(!done(.beforeNine, 9))
        #expect(done(.afterTen, 22))
        #expect(done(.afterTen, 23))
        #expect(!done(.afterTen, 21))
    }

    @Test func outReadNeedsStrictlyMoreAndAChapter() {
        #expect(ArenaQuests.progress(.outRead, QuestDayStats(chapters: 3, othersBest: 2)).done)
        #expect(!ArenaQuests.progress(.outRead, QuestDayStats(chapters: 3, othersBest: 3)).done)
        // Alone in the Arena: any chapter does it, none doesn't.
        #expect(ArenaQuests.progress(.outRead, QuestDayStats(chapters: 1)).done)
        #expect(!ArenaQuests.progress(.outRead, QuestDayStats()).done)
    }

    @Test func fullStatsFromDayBoardsHoursAndWeekSeries() {
        let stats = ArenaQuests.fullStats(
            members: ["a", "b"],
            dayBoard: [
                LeagueFixtures.entry("a", chapters: 5, seconds: 3000, series: 2),
                LeagueFixtures.entry("b", chapters: 2, seconds: 100, series: 1),
            ],
            dayHours: [HourRow(userID: "a", hour: 23, chapters: 5), HourRow(userID: "b", hour: 6, chapters: 2)],
            weekBefore: [
                LeagueFixtures.entry("a", chapters: 9, series: 3),
                LeagueFixtures.entry("b", chapters: 4, series: 2),
            ],
            weekThrough: [
                LeagueFixtures.entry("a", chapters: 14, series: 4),
                LeagueFixtures.entry("b", chapters: 6, series: 2),
            ]
        )
        #expect(stats["a"]?.newSeries == true)
        #expect(stats["b"]?.newSeries == false)
        #expect(stats["a"]?.othersBest == 2)
        #expect(stats["b"]?.othersBest == 5)
        let quests = ArenaQuests.quests(dayIndex: 2) // after 22:00, 45 minutes, streak
        #expect(ArenaQuests.completed(quests, stats["a"] ?? QuestDayStats()) == [.afterTen, .minutes45, .streak])
        #expect(ArenaQuests.completed(quests, stats["b"] ?? QuestDayStats()) == [.streak])
    }

    @Test func dailyStatsDecideTheDailyRowQuests() {
        let daily = [
            DailyRow(userID: "a", day: "2026-11-14", chapters: 3, seconds: 1300),
            DailyRow(userID: "b", day: "2026-11-14", chapters: 1, seconds: 60),
            DailyRow(userID: "b", day: "2026-11-13", chapters: 9, seconds: 60),
        ]
        let stats = ArenaQuests.dailyStats(day: "2026-11-14", members: ["a", "b"], daily: daily)
        let quests = ArenaQuests.quests(dayIndex: 3) // 20 minutes, out-read, 2 series
        #expect(ArenaQuests.completed(quests, stats["a"] ?? QuestDayStats()) == [.minutes20, .outRead])
        #expect(ArenaQuests.completed(quests, stats["b"] ?? QuestDayStats()).isEmpty)
        #expect(ArenaQuest.allCases.filter(\.fromDailyRows) == [
            .read3,
            .minutes20,
            .streak,
            .outRead,
            .read5,
            .minutes45,
        ])
    }
}

struct ArenaAchievementTests {
    @Test func eachAchievementUnlocksAtItsTarget() {
        let cases: [(ArenaAchievement, WritableKeyPath<AchievementStats, Int>, Int)] = [
            (.firstChapter, \.chapters, 1), (.bookworm, \.chapters, 100), (.libraryCard, \.chapters, 500),
            (.archivist, \.chapters, 1000), (.weekWarrior, \.longestStreak, 7), (.unstoppable, \.longestStreak, 30),
            (.nightOwl, \.nightChapters, 50), (.earlyBird, \.earlyChapters, 50), (.genreHopper, \.genres, 10),
            (.collector, \.series, 25), (.champion, \.challengeWins, 1), (.dynasty, \.longestWinRun, 3),
            (.perfectionist, \.perfectDays, 7),
        ]
        for (achievement, path, target) in cases {
            var stats = AchievementStats()
            stats[keyPath: path] = target - 1
            #expect(!stats.progress(achievement).unlocked, "\(achievement)")
            stats[keyPath: path] = target
            #expect(stats.progress(achievement).unlocked, "\(achievement)")
        }
        // Marathoner: 10 hours in total.
        #expect(!AchievementStats(seconds: 35999).progress(.marathoner).unlocked)
        #expect(AchievementStats(seconds: 36000).progress(.marathoner).unlocked)
        #expect(AchievementStats(chapters: 37).progress(.bookworm).fraction == 0.37)
        #expect(AchievementStats().all.count == ArenaAchievement.allCases.count)
    }

    @Test func longestStreakEver() {
        let zone = LeagueFixtures.zone("Europe/Belgrade")
        let days: Set = ["2026-10-30", "2026-10-31", "2026-11-01", "2026-11-02", "2026-11-05", "2026-11-06"]
        #expect(LeagueMath.longestStreak(days: days, zone: zone) == 4)
        #expect(LeagueMath.longestStreak(days: [], zone: zone) == 0)
        #expect(LeagueMath.longestStreak(days: ["2026-11-05"], zone: zone) == 1)
    }
}

/// Fixtures for the Arena tests.
enum ArenaFixtures {
    static func challenge(
        _ id: Int,
        metric: Challenge.Metric = .chapters,
        starts: Date? = nil,
        ends: Date
    ) -> Challenge {
        Challenge(
            id: id,
            title: "Challenge \(id)",
            emoji: "🏁",
            description: "",
            metric: metric,
            genre: nil,
            startsAt: starts ?? ends.addingTimeInterval(-7 * 86400),
            endsAt: ends
        )
    }
}
