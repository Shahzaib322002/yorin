import Foundation
import Testing
@testable import Tachiyomi

/// v6 rules: overtake alerts, weekly recaps, series races, bets and their XP.
struct ArenaOvertakeTests {
    private func input(
        day: String = "2026-11-12",
        today: [String: Int],
        challenge: [String: Double] = [:],
        season: [String: Int] = [:]
    ) -> OvertakeInput {
        let owl = Challenge(
            id: 101, title: "Night Owl Week", emoji: "🦉", description: "", metric: .night, genre: nil,
            startsAt: Date(timeIntervalSince1970: 0), endsAt: Date(timeIntervalSince1970: 1)
        )
        return OvertakeInput(
            me: "me",
            names: ["me": "Milo", "riku": "Riku"],
            dayKey: day,
            todayChapters: today,
            challenges: challenge.isEmpty ? [] : [.init(challenge: owl, scores: challenge)],
            season: 1,
            seasonXP: season
        )
    }

    @Test func firstCheckOnlyRecords() {
        let (events, state) = ArenaOvertake.detect(input(today: ["me": 1, "riku": 5]), state: OvertakeState())
        #expect(events.isEmpty)
        #expect(state.primed)
        #expect(state.today["riku"] == true)
    }

    @Test func passingTodayIsOneEventUntilYouRetake() {
        var state = ArenaOvertake.detect(input(today: ["me": 7, "riku": 7]), state: OvertakeState()).1
        var (events, next) = ArenaOvertake.detect(input(today: ["me": 7, "riku": 8]), state: state)
        #expect(events.map(\.message) == ["Riku just passed you today — 8 vs 7 chapters 📚"])
        state = next
        // Still ahead: nothing new.
        (events, next) = ArenaOvertake.detect(input(today: ["me": 7, "riku": 9]), state: state)
        #expect(events.isEmpty)
        // You retake, they pass again: a second event.
        state = ArenaOvertake.detect(input(today: ["me": 10, "riku": 9]), state: next).1
        (events, _) = ArenaOvertake.detect(input(today: ["me": 10, "riku": 11]), state: state)
        #expect(events.count == 1)
    }

    @Test func aNewDayStartsWithNobodyAhead() {
        let state = ArenaOvertake.detect(input(today: ["me": 0, "riku": 9]), state: OvertakeState()).1
        // Same day, still ahead: nothing. Next day, already ahead at the first check: they passed you.
        #expect(ArenaOvertake.detect(input(today: ["me": 0, "riku": 9]), state: state).0.isEmpty)
        let (events, _) = ArenaOvertake.detect(input(day: "2026-11-13", today: ["me": 0, "riku": 2]), state: state)
        #expect(events.map(\.kind) == [.today])
    }

    @Test func challengesAndSeasonXP() {
        let state = ArenaOvertake.detect(
            input(today: [:], challenge: ["me": 12, "riku": 12], season: ["me": 1200, "riku": 1100]),
            state: OvertakeState()
        ).1
        let (events, _) = ArenaOvertake.detect(
            input(today: [:], challenge: ["me": 12, "riku": 14], season: ["me": 1200, "riku": 1240]),
            state: state
        )
        #expect(events.map(\.message) == [
            "Riku just passed you in Night Owl Week — 14 vs 12 🦉",
            "Riku just passed you in Season 1 — 1240 vs 1200 XP 👑",
        ])
        // Ties never count as passing.
        #expect(ArenaOvertake.detect(input(today: ["me": 3, "riku": 3]), state: state).0.isEmpty)
    }
}

struct ArenaBetTests {
    private let tz = "Europe/Belgrade"

    private var week: Challenge {
        ArenaFixtures.challenge(
            7,
            starts: LeagueFixtures.date(tz, 2026, 11, 16),
            ends: LeagueFixtures.date(tz, 2026, 11, 23)
        )
    }

    @Test func betsCloseAtHalfwayOnWeeklyChallengesOnly() {
        #expect(ArenaBets.isOpen(week, now: LeagueFixtures.date(tz, 2026, 11, 16)))
        #expect(ArenaBets.isOpen(week, now: LeagueFixtures.date(tz, 2026, 11, 19, 11, 59)))
        #expect(!ArenaBets.isOpen(week, now: LeagueFixtures.date(tz, 2026, 11, 19, 12)))
        #expect(!ArenaBets.isOpen(week, now: LeagueFixtures.date(tz, 2026, 11, 15)))
        let month = ArenaFixtures.challenge(
            900,
            starts: LeagueFixtures.date(tz, 2026, 12, 1),
            ends: LeagueFixtures.date(tz, 2027, 1, 1)
        )
        #expect(!ArenaBets.isOpen(month, now: LeagueFixtures.date(tz, 2026, 12, 2)))
        #expect(ArenaBets.stakes == [10, 20, 30, 40, 50, 60, 70, 80, 90, 100])
    }

    @Test func settlementWinShareLoseAndRunning() {
        let after = LeagueFixtures.date(tz, 2026, 11, 24)
        let bet = Bet(userID: "me", challengeID: 7, stake: 50, createdAt: week.startsAt)
        func result(_ scores: [(String, Double)], now: Date? = nil) -> Int? {
            ArenaBets.result(
                bet,
                challenge: week,
                scores: scores.map { ChallengeScore(userID: $0.0, score: $0.1) },
                now: now ?? after
            )
        }
        #expect(result([("me", 9), ("riku", 3)]) == 50)
        #expect(result([("me", 9), ("riku", 9)]) == 50)
        #expect(result([("me", 2), ("riku", 3)]) == -50)
        #expect(result([("me", 0), ("riku", 0)]) == -50)
        #expect(result([("me", 9)], now: LeagueFixtures.date(tz, 2026, 11, 20)) == nil)
        #expect(ArenaBets
            .line(bet, challenge: week, me: "me", name: "Milo") == "You bet 50 XP you'd win Challenge 7 🎲")
        #expect(ArenaBets.resultLine(-50) == "🎲 Bet lost: −50 XP")
    }

    @Test func seasonXPIncludesBetsAndNeverDropsBelowZero() {
        let zone = LeagueFixtures.zone(tz)
        let season = ArenaSeason.containing(LeagueFixtures.date(tz, 2026, 11, 20), zone: zone)
        let xp = ArenaSnapshot.seasonXP(
            season,
            daily: [
                DailyRow(userID: "me", day: "2026-11-17", chapters: 1, seconds: 0),
                DailyRow(userID: "riku", day: "2026-11-17", chapters: 10, seconds: 0),
            ],
            zone: zone,
            challenges: [week],
            results: [7: [ChallengeScore(userID: "me", score: 1), ChallengeScore(userID: "riku", score: 10)]],
            bets: [
                Bet(userID: "me", challengeID: 7, stake: 100, createdAt: week.startsAt),
                Bet(userID: "riku", challengeID: 7, stake: 30, createdAt: week.startsAt),
            ],
            now: LeagueFixtures.date(tz, 2026, 12, 2)
        )
        #expect(xp["me"] == 0)
        #expect(xp["riku"] == 100 + 250 + 30)
    }
}

struct ArenaSnapshotBetTests {
    private let tz = "Europe/Belgrade"

    @Test func lifetimeAndSeasonXPAddSettledBets() throws {
        let joined = LeagueFixtures.date(tz, 2026, 11, 11, 10)
        let now = LeagueFixtures.date(tz, 2026, 11, 13, 23, 30)
        let challenge = ArenaFixtures.challenge(1, ends: LeagueFixtures.date(tz, 2026, 11, 13, 12))
        let league = FriendsLeague(
            id: Arena.leagueID, name: "Arena", inviteCode: "A", timezone: tz, createdBy: nil, createdAt: joined
        )
        var inputs = ArenaInputs(league: league, me: "kai", now: now)
        inputs.members = [MemberRow(userID: "kai", joinedAt: joined), MemberRow(userID: "ana", joinedAt: joined)]
        inputs.challenges = [challenge]
        inputs.challengeResults = [1: [
            ChallengeScore(userID: "kai", score: 7),
            ChallengeScore(userID: "ana", score: 2),
        ]]
        inputs.allTime = [LeagueFixtures.entry("kai", chapters: 3), LeagueFixtures.entry("ana", chapters: 2)]
        inputs.daily = [
            DailyRow(userID: "kai", day: "2026-11-12", chapters: 3, seconds: 0),
            DailyRow(userID: "ana", day: "2026-11-12", chapters: 2, seconds: 0),
        ]
        inputs.bets = [
            Bet(userID: "kai", challengeID: 1, stake: 40, createdAt: joined),
            Bet(userID: "ana", challengeID: 1, stake: 100, createdAt: joined),
        ]
        let arena = ArenaSnapshot.make(inputs)
        let kai = try #require(arena.player("kai"))
        let ana = try #require(arena.player("ana"))
        #expect(kai.seasonXP == 30 + 250 + 40)
        #expect(kai.level.xp == 30 + 250 + 40)
        // 20 − 100 → shown as 0.
        #expect(ana.seasonXP == 0)
        #expect(ana.level.xp == 0)
        #expect(arena.settledBets(for: "kai").map(\.xp) == [40])
        #expect(arena.xpTimeline(for: "ana").allSatisfy { $0.xp >= 0 })
    }
}

struct ArenaRecapTests {
    private let tz = "Europe/Belgrade"

    @Test func grandOpeningRecap() throws {
        let zone = LeagueFixtures.zone(tz)
        let opening = Challenge(
            id: 1, title: "Grand Opening", emoji: "🎉", description: "", metric: .chapters, genre: nil,
            startsAt: LeagueFixtures.date(tz, 2026, 11, 11, 10),
            endsAt: LeagueFixtures.date(tz, 2026, 11, 16)
        )
        var kaiWeek = LeagueFixtures.entry("kai", chapters: 20, seconds: 3000, genres: ["Action": 5, "Romance": 2])
        kaiWeek.topSeries = [TopSeries(key: "k1", title: "Solo Leveling", cover: nil, chapters: 12, seconds: 900)]
        let boards = RecapBoards(
            week: [kaiWeek, LeagueFixtures.entry("ana", chapters: 20, seconds: 2000)],
            before: [LeagueFixtures.entry("ana", chapters: 3, genres: ["Action": 3])]
        )
        let context = ArenaRecaps.Context(
            me: "kai",
            rival: "ana",
            zone: zone,
            now: LeagueFixtures.date(tz, 2026, 11, 17),
            daily: [
                DailyRow(userID: "kai", day: "2026-11-11", chapters: 8, seconds: 1000),
                DailyRow(userID: "ana", day: "2026-11-12", chapters: 20, seconds: 2000),
                DailyRow(userID: "kai", day: "2026-11-13", chapters: 12, seconds: 2000),
                DailyRow(userID: "kai", day: "2026-11-16", chapters: 50, seconds: 0),
            ],
            results: [1: [ChallengeScore(userID: "kai", score: 20), ChallengeScore(userID: "ana", score: 20)]],
            bets: [Bet(userID: "kai", challengeID: 1, stake: 50, createdAt: opening.startsAt)]
        )
        let recap = ArenaRecaps.make(opening, boards: boards, context: context)
        #expect(recap.title == "Week 46 recap")
        #expect(recap.dateRange == "11–15 Nov")
        // Same chapters, Kai read longer.
        #expect(recap.winner == "kai")
        #expect(recap.headline == "You won the week 🏆")
        #expect(recap.challengeWinners == ["kai", "ana"])
        let kai = try #require(recap.player("kai"))
        // Days 96 + 153 (the 16th is after the week), a shared win, a won bet.
        #expect(kai.xp == 249 + 250 + 50)
        #expect(kai.minutes == 50)
        #expect(kai.bet == 50)
        #expect(kai.topSeries?.title == "Solo Leveling")
        let best = try #require(kai.bestDay)
        #expect(WeekRecap.bestDayText(best, zone: zone) == "Fri · 12 chapters")
        #expect(try #require(recap.player("ana")).xp == 233 + 250)
        #expect(recap.genreChanges.map(recap.text) == ["Action: you took it", "Romance: you took it"])
        #expect(recap.leadChanges == 2)
    }

    @Test func onlyWeeklyEndedChallengesAreWeeks() {
        let now = LeagueFixtures.date(tz, 2026, 12, 20)
        let weekly = ArenaFixtures.challenge(100, ends: LeagueFixtures.date(tz, 2026, 11, 23))
        let running = ArenaFixtures.challenge(105, ends: LeagueFixtures.date(tz, 2026, 12, 21))
        let special = ArenaFixtures.challenge(
            900,
            starts: LeagueFixtures.date(tz, 2026, 12, 1),
            ends: LeagueFixtures.date(tz, 2026, 12, 15)
        )
        #expect(ArenaRecaps.weeks([weekly, running, special], now: now).map(\.id) == [100])
    }
}

struct ArenaRaceTests {
    private func row(_ user: String, _ key: String, _ number: Double?, hoursAgo: Double) -> RaceRow {
        RaceRow(
            seriesKey: key,
            userID: user,
            seriesTitle: key == "a" ? "Solo Leveling" : "Berserk",
            coverURL: nil,
            chapterNumber: number,
            chapterName: nil,
            lastReadAt: Date(timeIntervalSince1970: 1_800_000_000 - hoursAgo * 3600),
            chapters: 1
        )
    }

    @Test func racesAreMineSortedByActivity() {
        let races = ArenaRaces.build([
            row("me", "a", 43, hoursAgo: 5),
            row("riku", "a", 40, hoursAgo: 1),
            row("me", "b", 10, hoursAgo: 3),
            row("riku", "b", 11.5, hoursAgo: 4),
            row("riku", "c", 3, hoursAgo: 0),
            row("ana", "c", 3, hoursAgo: 0),
            row("me", "d", nil, hoursAgo: 0),
            row("riku", "d", 5, hoursAgo: 0),
        ], me: "me")
        #expect(races.map(\.seriesKey) == ["a", "b"])
        #expect(races[0].headline(rivalName: "Riku") == "🏁 You're 3 chapters ahead in Solo Leveling")
        #expect(races[1].headline(rivalName: "Riku") == "🏁 Riku is 1.5 chapters ahead in Berserk")
        #expect(races[1].badge(rivalName: "Riku") == "Riku +1.5")
        let tied = ArenaRaces.build([row("me", "a", 40, hoursAgo: 1), row("riku", "a", 40, hoursAgo: 2)], me: "me")
        #expect(tied.first?.headline(rivalName: "Riku") == "🏁 Neck and neck in Solo Leveling at Ch. 40")
        let one = ArenaRaces.build([row("me", "a", 41, hoursAgo: 1), row("riku", "a", 42, hoursAgo: 2)], me: "me")
        #expect(one.first?.headline(rivalName: "Riku") == "🏁 Riku is 1 chapter ahead in Solo Leveling")
    }
}

struct ArenaSocialRuleTests {
    private let ref = ReadRef(owner: "riku", clientID: "c1")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func reaction(_ who: String, _ emoji: String, at offset: TimeInterval = 0) -> FeedReaction {
        FeedReaction(
            ownerID: "me", clientID: "c1", reactorID: who, emoji: emoji, createdAt: now.addingTimeInterval(offset),
            read: EmbeddedRead(seriesTitle: "One Piece", chapterNumber: 40, chapterName: nil)
        )
    }

    @Test func tappingTheSameEmojiRemovesItAndAnotherReplacesIt() {
        let start = [FeedReaction(ownerID: "riku", clientID: "c1", reactorID: "me", emoji: "🔥", createdAt: now)]
        let (removed, removing) = ArenaSocialStore.toggled(start, emoji: "🔥", me: "me", ref: ref, now: now)
        #expect(removing)
        #expect(removed.isEmpty)
        let (replaced, _) = ArenaSocialStore.toggled(start, emoji: "😂", me: "me", ref: ref, now: now)
        #expect(replaced.map(\.emoji) == ["😂"])
        #expect(ArenaSocialStore.counts(replaced + start).map(\.number) == [1, 1, 0, 0, 0])
    }

    @Test func alertTextsAndCursor() {
        let comment = FeedComment(
            id: "x", ownerID: "me", clientID: "c1", authorID: "riku", body: "so good",
            createdAt: now.addingTimeInterval(5), read: EmbeddedRead(seriesTitle: "One Piece", chapterNumber: 40)
        )
        let names = ["riku": "Riku"]
        #expect(SocialAlerts.messages(reactions: [reaction("riku", "🔥")], comments: [comment], names: names) == [
            "Riku reacted 🔥 to One Piece Ch. 40",
            "Riku commented on One Piece Ch. 40: “so good”",
        ])
        let many = (0 ..< 4).map { reaction("riku", "😂", at: Double($0)) }
        #expect(SocialAlerts.messages(reactions: many, comments: [], names: names)
            == ["Riku reacted to One Piece Ch. 40"])
        #expect(FeedComment.validBody("  hi  ") == "hi")
        #expect(FeedComment.validBody("   ") == nil)
        #expect(FeedComment.validBody(String(repeating: "a", count: 201)) == nil)
    }

    @Test func backgroundRefreshAddsTheArenaHour() {
        #expect(LibraryUpdater.refreshInterval(updateHours: 12, backupHours: 0, arenaHours: 1) == 1)
        #expect(LibraryUpdater.refreshInterval(updateHours: 0, backupHours: 0, arenaHours: nil) == nil)
        #expect(LibraryUpdater.refreshInterval(updateHours: 6, backupHours: 24) == 6)
    }
}
