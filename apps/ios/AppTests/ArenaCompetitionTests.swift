import Foundation
import Testing
@testable import Tachiyomi

struct ArenaChallengeTests {
    private let tz = "Europe/Belgrade"

    private func scores(_ pairs: [(String, Double)]) -> [ChallengeScore] {
        pairs.map { ChallengeScore(userID: $0.0, score: $0.1) }
    }

    @Test func winnerIsTheHighestScoreAboveZeroAndTiesShare() {
        #expect(ArenaChallenges.winners(scores([("a", 5), ("b", 3)])) == ["a"])
        #expect(ArenaChallenges.winners(scores([("a", 4.5), ("b", 4.5), ("c", 1)])) == ["a", "b"])
        #expect(ArenaChallenges.winners(scores([("a", 0), ("b", 0)])).isEmpty)
        #expect(ArenaChallenges.winners([]).isEmpty)
    }

    @Test func activeUpcomingAndEnded() {
        let now = LeagueFixtures.date(tz, 2026, 12, 3, 12)
        let weekly = ArenaFixtures.challenge(
            100,
            starts: LeagueFixtures.date(tz, 2026, 11, 30),
            ends: LeagueFixtures.date(tz, 2026, 12, 7)
        )
        let special = ArenaFixtures.challenge(
            900,
            starts: LeagueFixtures.date(tz, 2026, 12, 1),
            ends: LeagueFixtures.date(tz, 2027, 1, 1)
        )
        let next = ArenaFixtures.challenge(
            101,
            starts: LeagueFixtures.date(tz, 2026, 12, 7),
            ends: LeagueFixtures.date(tz, 2026, 12, 14)
        )
        let later = ArenaFixtures.challenge(
            102,
            starts: LeagueFixtures.date(tz, 2026, 12, 14),
            ends: LeagueFixtures.date(tz, 2026, 12, 21)
        )
        let old = ArenaFixtures.challenge(
            1,
            starts: LeagueFixtures.date(tz, 2026, 11, 11),
            ends: LeagueFixtures.date(tz, 2026, 11, 16)
        )
        let all = [later, old, special, next, weekly]
        #expect(ArenaChallenges.active(all, now: now).map(\.id) == [100, 900])
        #expect(ArenaChallenges.upcoming(all, now: now)?.id == 101)
        #expect(ArenaChallenges.ended(all, now: now).map(\.id) == [1])
        // Starts inclusive, ends exclusive.
        #expect(weekly.status(at: weekly.startsAt) == .active)
        #expect(weekly.status(at: weekly.endsAt) == .ended)
    }

    @Test func trophiesForEveryWinIncludingSharedOnes() {
        let now = LeagueFixtures.date(tz, 2026, 12, 3)
        let first = ArenaFixtures.challenge(1, ends: LeagueFixtures.date(tz, 2026, 11, 16))
        let second = ArenaFixtures.challenge(100, ends: LeagueFixtures.date(tz, 2026, 11, 23))
        let running = ArenaFixtures.challenge(101, ends: LeagueFixtures.date(tz, 2026, 12, 7))
        let results = [
            1: scores([("a", 9), ("b", 2)]),
            100: scores([("a", 3), ("b", 3)]),
            101: scores([("b", 50)]),
        ]
        let trophies = ArenaChallenges.trophies(challenges: [first, second, running], results: results, now: now)
        #expect(trophies["a"]?.map(\.id) == [100, 1])
        #expect(trophies["b"]?.map(\.id) == [100])
    }

    @Test func dynastyCountsWinsInARowByEndTime() {
        let now = LeagueFixtures.date(tz, 2027, 1, 10)
        let ends = [16, 23, 30].map { LeagueFixtures.date(tz, 2026, 11, $0) }
            + [LeagueFixtures.date(tz, 2026, 12, 1), LeagueFixtures.date(tz, 2026, 12, 7)]
        let challenges = ends.enumerated().map { ArenaFixtures.challenge($0.offset, ends: $0.element) }
        // a wins 0, loses 1, then wins 2, 3 (shared) and 4: a run of three.
        let results = [
            0: scores([("a", 5)]), 1: scores([("b", 5)]), 2: scores([("a", 5)]),
            3: scores([("a", 2), ("b", 2)]), 4: scores([("a", 1)]),
        ]
        #expect(ArenaChallenges
            .longestWinRun("a", challenges: challenges, results: results, joined: nil, now: now) == 3)
        #expect(ArenaChallenges
            .longestWinRun("b", challenges: challenges, results: results, joined: nil, now: now) == 1)
        // Only challenges that ended after joining count.
        let joined = LeagueFixtures.date(tz, 2026, 11, 29)
        #expect(ArenaChallenges
            .longestWinRun("a", challenges: challenges, results: results, joined: joined, now: now) == 3)
        #expect(ArenaChallenges
            .longestWinRun("b", challenges: challenges, results: results, joined: joined, now: now) == 1)
    }

    @Test func countdowns() {
        #expect(ArenaChallenges.countdown(2 * 86400 + 4 * 3600 + 59) == "2d 4h")
        #expect(ArenaChallenges.countdown(3 * 3600 + 12 * 60 + 5) == "3h 12m")
        #expect(ArenaChallenges.countdown(45 * 60) == "45m")
        #expect(ArenaChallenges.countdown(30) == "<1m")
        #expect(ArenaChallenges.countdown(-100) == "<1m")
    }

    @Test func scoresFormatPerMetric() {
        let minutes = ArenaFixtures.challenge(1, metric: .minutes, ends: Date())
        #expect(minutes.format(34.5) == "34.5 min")
        #expect(ArenaFixtures.challenge(1, ends: Date()).format(1) == "1 chapter")
        #expect(ArenaFixtures.challenge(1, metric: .streak, ends: Date()).format(4) == "4 days")
    }
}

struct ArenaRivalryTests {
    private func row(_ id: String, _ day: String, _ chapters: Int, _ seconds: Int = 0) -> DailyRow {
        DailyRow(userID: id, day: day, chapters: chapters, seconds: seconds)
    }

    @Test func rivalIsRightAboveOrBelowWhenFirst() {
        #expect(ArenaRivalry.rival(of: "a", ranking: ["a", "b"]) == "b")
        #expect(ArenaRivalry.rival(of: "b", ranking: ["a", "b"]) == "a")
        #expect(ArenaRivalry.rival(of: "c", ranking: ["a", "b", "c", "d"]) == "b")
        #expect(ArenaRivalry.rival(of: "a", ranking: ["a", "b", "c"]) == "b")
        #expect(ArenaRivalry.rival(of: "a", ranking: ["a"]) == nil)
    }

    @Test func tugOfWarShare() {
        #expect(ArenaRivalry.share(mine: 0, theirs: 0) == 0.5)
        #expect(ArenaRivalry.share(mine: 3, theirs: 1) == 0.75)
        #expect(ArenaRivalry.share(mine: 0, theirs: 4) == 0)
    }

    @Test func recordSkipsDaysNobodyRead() {
        let daily = [
            row("me", "2026-11-12", 4), row("r", "2026-11-12", 2),
            row("r", "2026-11-13", 1),
            row("me", "2026-11-15", 2, 100), row("r", "2026-11-15", 2, 100),
            row("me", "2026-11-16", 2, 300), row("r", "2026-11-16", 2, 100),
        ]
        let days = ["2026-11-12", "2026-11-13", "2026-11-14", "2026-11-15", "2026-11-16"]
        #expect(ArenaRivalry.record(me: "me", rival: "r", daily: daily, days: days) == DayRecord(
            won: 2,
            lost: 1,
            tied: 1
        ))
    }

    @Test func leadChangesOnRunningWeekTotals() {
        let days = ["2026-11-16", "2026-11-17", "2026-11-18", "2026-11-19", "2026-11-20"]
        let daily = [
            // Mon: me leads 3–1 (first leader, no change). Tue: r 1+4 = 5 vs 3 → change.
            row("me", "2026-11-16", 3), row("r", "2026-11-16", 1), row("r", "2026-11-17", 4),
            // Wed: me 5 vs 5, tie keeps r. Thu: me 6 vs 5 → change. Fri: nothing new.
            row("me", "2026-11-18", 2), row("me", "2026-11-19", 1),
        ]
        #expect(ArenaRivalry.leadChanges(me: "me", rival: "r", daily: daily, days: days) == 2)
        // Seconds break a chapter tie.
        let close = [row("me", "2026-11-16", 2, 50), row("r", "2026-11-16", 2, 10), row("r", "2026-11-17", 0, 100)]
        #expect(ArenaRivalry.leadChanges(me: "me", rival: "r", daily: close, days: days) == 1)
    }

    @Test func winStreakEndsYesterday() {
        let days = ["2026-11-12", "2026-11-13", "2026-11-14", "2026-11-15"]
        let daily = [
            row("me", "2026-11-12", 5),
            row("r", "2026-11-13", 2), row("r", "2026-11-14", 1), row("me", "2026-11-14", 0, 30),
            row("r", "2026-11-15", 3), row("me", "2026-11-15", 1),
        ]
        let streak = ArenaRivalry.winStreak(me: "me", rival: "r", daily: daily, days: days)
        #expect(streak.holder == "r")
        #expect(streak.days == 3)
        // A day nobody read (or a tie) as the last day: no streak.
        let quiet = ArenaRivalry.winStreak(me: "me", rival: "r", daily: daily, days: days + ["2026-11-16"])
        #expect(quiet.holder == nil)
        #expect(quiet.days == 0)
    }
}

struct ArenaSnapshotTests {
    private let tz = "Europe/Belgrade"

    private func league(_ created: Date) -> FriendsLeague {
        FriendsLeague(
            id: Arena.leagueID,
            name: "The Reading Arena",
            inviteCode: "ARENA1",
            timezone: tz,
            createdBy: nil,
            createdAt: created
        )
    }

    /// Kai and Ana joined on the 11th; it's the 13th (D2: after 22:00, 45 minutes, streak).
    private func inputs() -> ArenaInputs {
        let joined = LeagueFixtures.date(tz, 2026, 11, 11, 10)
        let now = LeagueFixtures.date(tz, 2026, 11, 13, 23, 30)
        let won = ArenaFixtures.challenge(1, ends: LeagueFixtures.date(tz, 2026, 11, 13, 12))
        var inputs = ArenaInputs(league: league(joined), me: "kai", now: now)
        inputs.members = [MemberRow(userID: "kai", joinedAt: joined), MemberRow(userID: "ana", joinedAt: joined)]
        inputs.challenges = [won]
        inputs.challengeResults = [1: [
            ChallengeScore(userID: "kai", score: 7),
            ChallengeScore(userID: "ana", score: 2),
        ]]
        inputs.today = [
            LeagueFixtures.entry("kai", chapters: 3, seconds: 2800, series: 2),
            LeagueFixtures.entry("ana", chapters: 5, seconds: 600, series: 1),
        ]
        inputs.week = inputs.today
        inputs.month = [
            LeagueFixtures.entry("kai", chapters: 10, seconds: 3000),
            LeagueFixtures.entry("ana", chapters: 12, seconds: 600),
        ]
        inputs.allTime = inputs.month
        inputs.todayHours = [
            HourRow(userID: "kai", hour: 22, chapters: 3),
            HourRow(userID: "ana", hour: 9, chapters: 5),
        ]
        inputs.daily = [
            DailyRow(userID: "kai", day: "2026-11-11", chapters: 3, seconds: 100),
            DailyRow(userID: "ana", day: "2026-11-11", chapters: 1, seconds: 0),
            DailyRow(userID: "kai", day: "2026-11-12", chapters: 4, seconds: 100),
            DailyRow(userID: "ana", day: "2026-11-12", chapters: 6, seconds: 0),
            DailyRow(userID: "kai", day: "2026-11-13", chapters: 3, seconds: 2800),
            DailyRow(userID: "ana", day: "2026-11-13", chapters: 5, seconds: 600),
        ]
        inputs.questLedger = ["2026-11-11": ["kai": [0, 5, 1]], "2026-11-12": ["ana": [7]]]
        return inputs
    }

    @Test func playersLevelsTiersAndQuests() throws {
        let arena = ArenaSnapshot.make(inputs())
        let kai = try #require(arena.player("kai"))
        let ana = try #require(arena.player("ana"))
        // Kai today: after 22:00 ✓, 45 minutes (46) ✓, streak ✓ → a perfect day.
        #expect(arena.quests.map(\.done) == [true, true, true])
        #expect(arena.perfectToday)
        #expect(kai.questsDone == 6)
        #expect(kai.perfectDays == 2)
        // Reads per day 31 + 41 + 76, a challenge win 250, six quests 300.
        #expect(kai.level.xp == 148 + 250 + 300)
        #expect(kai.level.level == 3)
        // Season XP has no quests.
        #expect(kai.seasonXP == 398)
        #expect(kai.tier == .bronze)
        // Ana: reads 130, one quest on the 12th, streak today.
        #expect(ana.questsDone == 2)
        #expect(ana.level.xp == 130 + 100)
        #expect(arena.ranking == ["kai", "ana"])
        #expect(arena.todayPlaces == ["ana": 1, "kai": 2])
        #expect(arena.past.first?.leaders == ["kai"])
        #expect(arena.achievements.first { $0.achievement == .champion }?.unlocked == true)
    }

    @Test func rivalryFromTheSnapshot() throws {
        let arena = ArenaSnapshot.make(inputs())
        let rivalry = try #require(arena.rivalry)
        #expect(rivalry.rival == "ana")
        #expect(rivalry.leader == "ana")
        #expect(rivalry.share == 3.0 / 8.0)
        // Finished days: the 11th (won) and the 12th (lost).
        #expect(rivalry.won == 1)
        #expect(rivalry.lost == 1)
        #expect(rivalry.streakHolder == "ana")
        #expect(rivalry.streakDays == 1)
        // Week from Monday the 9th: kai led from the 11th, ana took over on the 13th.
        #expect(rivalry.leadChanges == 1)
        #expect(arena.tugHeadline == "Ana is ahead by 2 — catch up!")
    }

    @Test func ownCompletionsStayDoneToday() {
        var inputs = inputs()
        inputs.todayHours = []
        #expect(ArenaSnapshot.make(inputs).quests.first?.done == false)
        inputs.ownToday = [ArenaQuest.afterTen.rawValue]
        #expect(ArenaSnapshot.make(inputs).quests.first?.done == true)
    }

    @Test func celebrationsFireOncePerEventAfterPriming() {
        let arena = ArenaSnapshot.make(inputs())
        let (first, primed) = ArenaCelebrations.detect(arena, seen: ArenaLedger.Seen())
        #expect(first.isEmpty)
        #expect(primed.primed)
        #expect(primed.level == 3)
        #expect(primed.wins == [1])
        // Seen at level 2 with no quests or wins: level up, a challenge won, three quests, perfect day.
        var older = primed
        older.level = 2
        older.wins = []
        older.quests = []
        older.perfectDay = nil
        let (found, next) = ArenaCelebrations.detect(arena, seen: older)
        let kinds = found.map(\.kind)
        #expect(kinds.contains(.levelUp(3)))
        #expect(kinds.contains(.challengeWon(1)))
        #expect(kinds.count {
            if case .quest = $0 {
                true
            } else {
                false
            }
        } == 3)
        #expect(kinds.contains(.perfectDay))
        #expect(!kinds.contains(.tookLead))
        // The same state again: nothing new.
        #expect(ArenaCelebrations.detect(arena, seen: next).0.isEmpty)
    }

    @Test func takingTheLeadCelebratesOnce() {
        var inputs = inputs()
        inputs.today[0].chapters = 9
        let arena = ArenaSnapshot.make(inputs)
        var seen = ArenaLedger.Seen()
        seen.primed = true
        let (found, next) = ArenaCelebrations.detect(arena, seen: seen)
        #expect(found.map(\.kind).contains(.tookLead))
        #expect(!ArenaCelebrations.detect(arena, seen: next).0.map(\.kind).contains(.tookLead))
    }

    @Test func seasonBoardRanksByXP() {
        let arena = ArenaSnapshot.make(inputs())
        let season = LeagueSnapshot.make(arena: arena, period: .season)
        #expect(season.board.map(\.userID) == ["kai", "ana"])
        #expect(season.places == ["kai": 1, "ana": 2])
        #expect(season.scoreText(season.board[0]) == "398 XP")
        let month = LeagueSnapshot.make(arena: arena, period: .month)
        #expect(month.board.map(\.userID) == ["ana", "kai"])
    }
}

struct GenreWarsTests {
    @Test func territoriesAreOwnedContestedOrUnclaimed() {
        let board = [
            LeagueFixtures.entry("a", chapters: 20, genres: ["Action": 9, "Romance": 3, "Comedy": 2]),
            LeagueFixtures.entry("b", chapters: 15, genres: ["Action": 4, "Romance": 5, "Comedy": 2]),
        ]
        let genres = ["Action", "Romance", "Comedy", "Horror"]
        let territories = GenreWars.territories(board, genres: genres)
        #expect(territories.map(\.genre) == genres)
        #expect(territories.map(\.status) == [.owned("a"), .owned("b"), .contested, .unclaimed])
        #expect(territories.map(\.owner) == ["a", "b", nil, nil])
        #expect(territories[0].total == 13)
        #expect(territories[0].counts.map(\.player) == ["a", "b"])
        #expect(GenreWars.owned(territories) == ["a": 1, "b": 1])
        // A running genre challenge puts its genre first.
        let live = GenreWars.territories(board, genres: genres, live: ["comedy"])
        #expect(live.map(\.genre) == ["Comedy", "Action", "Romance", "Horror"])
        #expect(live.first?.live == true)
        #expect(GenreWars.territories(board, genres: genres, limit: 2).count == 2)
        #expect(GenreWars.genres(of: "b", board: board, limit: 2).map(\.genre) == ["Romance", "Action"])
        #expect(GenreWars.genres(of: "zed", board: board).isEmpty)
        #expect(GenreWars.shared("a", "b", board: board).map(\.genre) == ["Action", "Romance", "Comedy"])
    }

    @Test func playerStatsFromTheSnapshot() throws {
        let tz = "Europe/Belgrade"
        let joined = LeagueFixtures.date(tz, 2026, 11, 11, 10)
        var inputs = ArenaInputs(
            league: FriendsLeague(
                id: Arena.leagueID, name: "Arena", inviteCode: "ARENA1", timezone: tz, createdBy: nil, createdAt: joined
            ),
            me: "a",
            now: LeagueFixtures.date(tz, 2026, 11, 14, 12)
        )
        inputs.members = [MemberRow(userID: "a", joinedAt: joined), MemberRow(userID: "b", joinedAt: joined)]
        inputs.allTime = [
            LeagueFixtures.entry("a", chapters: 12, seconds: 3600, series: 4, genres: ["Action": 7]),
            LeagueFixtures.entry("b", chapters: 2),
        ]
        inputs.month = inputs.allTime
        inputs.week = [LeagueFixtures.entry("a", chapters: 5, seconds: 1200)]
        inputs.allHours = [HourRow(userID: "a", hour: 23, chapters: 8), HourRow(userID: "a", hour: 7, chapters: 4)]
        inputs.daily = [
            DailyRow(userID: "a", day: "2026-11-11", chapters: 3, seconds: 0),
            DailyRow(userID: "a", day: "2026-11-12", chapters: 9, seconds: 0),
            DailyRow(userID: "b", day: "2026-11-12", chapters: 2, seconds: 0),
        ]
        let arena = ArenaSnapshot.make(inputs)
        let stats = arena.stats(for: "a")
        #expect(stats.chapters == 12)
        #expect(stats.allSeconds == 3600)
        #expect(stats.weekSeconds == 1200)
        #expect(stats.minutesPerChapter == 5)
        #expect(stats.longestStreak == 2)
        #expect(stats.currentStreak == 0)
        #expect(stats.bestDay == 9)
        #expect(stats.favouriteHour == 23)
        #expect(stats.genres == [GenreCount(genre: "Action", chapters: 7)])
        // Records both ways: a won the 11th and 12th; the 13th nobody read.
        let record = try #require(arena.records(for: "a").first)
        #expect(record.rival == "b")
        #expect(record.record == DayRecord(won: 2, lost: 0, tied: 0))
        #expect(arena.records(for: "b").first?.record == DayRecord(won: 0, lost: 2, tied: 0))
        // Another player's achievements, worked out the same way as yours.
        #expect(arena.achievements(for: "b").first { $0.achievement == .firstChapter }?.unlocked == true)
        #expect(arena.achievements(for: "b").first { $0.achievement == .bookworm }?.value == 2)
        // XP over time ends at lifetime XP: 30 + 90 on the 11th and 12th, flat after.
        let timeline = arena.xpTimeline(for: "a")
        #expect(timeline.map(\.xp) == [30, 120, 120, 120])
        #expect(timeline.last?.xp == arena.player("a")?.level.xp)
    }
}
