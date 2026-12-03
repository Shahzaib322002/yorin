import Foundation

/// Everything one Arena load fetched.
struct ArenaInputs: Sendable {
    var league: FriendsLeague
    var me: String
    var now: Date
    var members: [MemberRow] = []
    var challenges: [Challenge] = []
    /// Boards of active and finished challenges.
    var challengeResults: [Int: [ChallengeScore]] = [:]
    var today: [BoardEntry] = []
    /// This week through today.
    var week: [BoardEntry] = []
    /// This week up to today's start (for "a series you haven't read this week").
    var weekBeforeToday: [BoardEntry]?
    var month: [BoardEntry] = []
    var allTime: [BoardEntry] = []
    var daily: [DailyRow] = []
    var todayHours: [HourRow] = []
    var monthHours: [HourRow] = []
    var allHours: [HourRow] = []
    var feed: [FeedRow] = []
    /// Finished seasons' XP per player (bets included, clamped at 0).
    var pastSeasons: [Int: [String: Int]] = [:]
    /// Finished days' completed quests.
    var questLedger: [String: [String: [Int]]] = [:]
    /// Quests this device already saw completed today (they stay completed).
    var ownToday: [Int] = []
    /// v6: everyone's bets, series races and finished weeks' boards (empty on older servers).
    var bets: [Bet] = []
    var races: [RaceRow] = []
    var recapBoards: [Int: RecapBoards] = [:]
}

/// One player as the Arena shows them.
struct ArenaPlayer: Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var avatarURL: String?
    var title: String?
    var joinedAt: Date?
    var level: ArenaLevel
    var seasonXP: Int
    var today: LeagueScore
    var streak: Int
    /// Challenges won, most recent first.
    var trophies: [Challenge]
    var questsDone: Int
    var perfectDays: Int

    var tier: ArenaTier {
        ArenaTier.tier(forXP: seasonXP)
    }
}

/// A challenge with everyone's score, best first.
struct ChallengeStanding: Equatable, Sendable, Identifiable {
    var challenge: Challenge
    var scores: [ChallengeScore]
    /// Winners when finished, leaders while running (nobody until someone scores).
    var leaders: Set<String>

    var id: Int {
        challenge.id
    }
}

/// A finished season for one player.
struct PastSeason: Equatable, Sendable, Identifiable {
    var season: ArenaSeason
    var xp: Int
    var place: Int

    var id: Int {
        season.number
    }

    var tier: ArenaTier {
        ArenaTier.tier(forXP: xp)
    }
}

/// The Arena worked out once per load: players, levels, tiers, rivalry, challenges, quests.
struct ArenaSnapshot: Equatable, Sendable {
    var inputs: ArenaInputsEquatable
    var me: String
    var now: Date
    var season: ArenaSeason
    var todayKey: String
    var players: [String: ArenaPlayer]
    /// Best first: season XP, then name.
    var ranking: [String]
    var todayPlaces: [String: Int]
    var rivalry: Rivalry?
    var active: [ChallengeStanding]
    var upcoming: Challenge?
    var past: [ChallengeStanding]
    var quests: [QuestProgress]
    var achievements: [AchievementProgress]
    var pastSeasons: [PastSeason]
    /// v6: finished weeks (most recent first) and your series races.
    var recaps: [WeekRecap] = []
    var races: [SeriesRace] = []

    var league: FriendsLeague {
        inputs.value.league
    }

    var zone: TimeZone {
        league.timeZone
    }

    func player(_ id: String) -> ArenaPlayer? {
        players[id]
    }

    var mine: ArenaPlayer? {
        players[me]
    }

    var rival: ArenaPlayer? {
        rivalry.flatMap { players[$0.rival] }
    }

    /// Today's place, for the toolbar badge.
    var todayPlace: Int? {
        players.count > 1 ? todayPlaces[me] : nil
    }

    var perfectToday: Bool {
        !quests.isEmpty && quests.allSatisfy(\.done)
    }
}

/// Wraps the inputs so the snapshot stays `Equatable` without comparing every row.
struct ArenaInputsEquatable: Equatable, Sendable {
    let value: ArenaInputs
    let stamp: Date

    static func == (lhs: ArenaInputsEquatable, rhs: ArenaInputsEquatable) -> Bool {
        lhs.stamp == rhs.stamp
    }
}

extension ArenaSnapshot {
    static func make(_ inputs: ArenaInputs) -> ArenaSnapshot {
        let zone = inputs.league.timeZone
        let now = inputs.now
        let todayKey = LeagueCalendar.dayKey(now, zone: zone)
        let season = ArenaSeason.containing(now, zone: zone)
        let joined = Dictionary(inputs.members.map { ($0.userID, $0.joinedAt) }, uniquingKeysWith: min)
        let ids = Array(Set(inputs.allTime.map(\.userID) + inputs.members.map(\.userID)
                + inputs.today.map(\.userID))).sorted()

        // Today's quests, live, for everyone.
        let todaysQuests = ArenaQuests.quests(on: todayKey, zone: zone)
        let todayStats = ArenaQuests.fullStats(
            members: ids, dayBoard: inputs.today, dayHours: inputs.todayHours,
            weekBefore: inputs.weekBeforeToday ?? [], weekThrough: inputs.week
        )

        let players = players(inputs, ids: ids, context: PlayerContext(
            inputs,
            ids: ids,
            joined: joined,
            quests: (todaysQuests, todayStats),
            season: season,
            todayKey: todayKey
        ))
        let ranking = ranking(ids, players: players)
        let standings = challengeStandings(inputs)
        let rivalry = rivalry(inputs, players: players, ranking: ranking, joined: joined)
        return ArenaSnapshot(
            inputs: ArenaInputsEquatable(value: inputs, stamp: now),
            me: inputs.me,
            now: now,
            season: season,
            todayKey: todayKey,
            players: players,
            ranking: ranking,
            todayPlaces: LeagueMath.places(players.mapValues(\.today)),
            rivalry: rivalry,
            active: standings.active,
            upcoming: ArenaChallenges.upcoming(inputs.challenges, now: now),
            past: standings.past,
            quests: todayProgress(inputs, player: inputs.me, quests: todaysQuests, stats: todayStats),
            achievements: achievementStats(inputs, id: inputs.me, player: players[inputs.me]).all,
            pastSeasons: pastSeasons(inputs, id: inputs.me),
            recaps: recaps(inputs, rival: rivalry?.rival, players: players),
            races: ArenaRaces.build(inputs.races, me: inputs.me)
        )
    }

    /// Settled bets per player, all or only this season's (v6).
    fileprivate static func betXP(_ inputs: ArenaInputs, season: ArenaSeason?) -> [String: Int] {
        ArenaBets.xp(
            bets: inputs.bets,
            challenges: inputs.challenges,
            results: inputs.challengeResults,
            now: inputs.now,
            season: season
        )
    }

    /// What building each player needs besides the inputs.
    private struct PlayerContext {
        let joined: [String: Date]
        let streaks: [String: Int]
        let trophies: [String: [Challenge]]
        let todaysQuests: [ArenaQuest]
        let todayStats: [String: QuestDayStats]
        let season: ArenaSeason
        let todayKey: String
        let betXP: [String: Int]
        let seasonBetXP: [String: Int]

        init(
            _ inputs: ArenaInputs,
            ids: [String],
            joined: [String: Date],
            quests: ([ArenaQuest], [String: QuestDayStats]),
            season: ArenaSeason,
            todayKey: String
        ) {
            self.joined = joined
            streaks = LeagueMath.streaks(
                members: ids,
                daily: inputs.daily,
                now: inputs.now,
                zone: inputs.league.timeZone
            )
            trophies = ArenaChallenges.trophies(
                challenges: inputs.challenges,
                results: inputs.challengeResults,
                now: inputs.now
            )
            todaysQuests = quests.0
            todayStats = quests.1
            self.season = season
            self.todayKey = todayKey
            betXP = ArenaSnapshot.betXP(inputs, season: nil)
            seasonBetXP = ArenaSnapshot.betXP(inputs, season: season)
        }
    }

    private static func players(_ inputs: ArenaInputs, ids: [String], context: PlayerContext) -> [String: ArenaPlayer] {
        let allTime = Dictionary(inputs.allTime.map { ($0.userID, $0) }, uniquingKeysWith: { lhs, _ in lhs })
        let month = Dictionary(inputs.month.map { ($0.userID, $0) }, uniquingKeysWith: { lhs, _ in lhs })
        let today = Dictionary(inputs.today.map { ($0.userID, $0) }, uniquingKeysWith: { lhs, _ in lhs })
        var players: [String: ArenaPlayer] = [:]
        for id in ids {
            let entry = allTime[id] ?? today[id] ?? month[id]
            let questDays = questCounts(id, ledger: inputs.questLedger, before: context.todayKey)
            let doneToday = todayProgress(inputs, player: id, quests: context.todaysQuests, stats: context.todayStats)
                .count(where: \.done)
            let quests = questDays.values.reduce(0, +) + doneToday
            let perfect = questDays.values.count { $0 >= ArenaQuests.perDay }
                + (doneToday >= ArenaQuests.perDay ? 1 : 0)
            let wins = context.trophies[id] ?? []
            let days = inputs.daily.filter { $0.userID == id }
            // Settled bets count in both; the totals shown never drop below 0 (v6).
            let lifetime = ArenaXP.total(readsXP: ArenaXP.reads(days: days), challengeWins: wins.count, quests: quests)
                + (context.betXP[id] ?? 0)
            let seasonWins = wins.count { context.season.owns(challengeEnd: $0.endsAt) }
            let seasonDays = LeagueMath.rows(days, in: context.season.interval, zone: inputs.league.timeZone)
            let seasonXP = max(
                ArenaXP.reads(days: seasonDays) + ArenaXP.perChallengeWin * seasonWins + (context.seasonBetXP[id] ?? 0),
                0
            )
            players[id] = ArenaPlayer(
                id: id,
                name: entry?.displayName ?? "Player",
                avatarURL: entry?.avatarURL,
                title: entry?.title,
                joinedAt: context.joined[id],
                level: ArenaLevel(xp: lifetime),
                seasonXP: seasonXP,
                today: LeagueScore(chapters: today[id]?.chapters ?? 0, seconds: today[id]?.seconds ?? 0),
                streak: context.streaks[id] ?? 0,
                trophies: wins,
                questsDone: quests,
                perfectDays: perfect
            )
        }
        return players
    }

    /// Season XP, then name (then ID, so the order is stable).
    static func ranking(_ ids: [String], players: [String: ArenaPlayer]) -> [String] {
        ids.sorted { lhs, rhs in
            let left = players[lhs]
            let right = players[rhs]
            if left?.seasonXP != right?.seasonXP {
                return (left?.seasonXP ?? 0) > (right?.seasonXP ?? 0)
            }
            let order = (left?.name ?? "").localizedCaseInsensitiveCompare(right?.name ?? "")
            return order == .orderedSame ? lhs < rhs : order == .orderedAscending
        }
    }

    /// A player's quests today; for you, unioned with what this device already saw completed.
    static func todayProgress(
        _ inputs: ArenaInputs,
        player: String,
        quests: [ArenaQuest],
        stats: [String: QuestDayStats]
    ) -> [QuestProgress] {
        quests.map { quest in
            let live = ArenaQuests.progress(quest, stats[player] ?? QuestDayStats())
            guard player == inputs.me, !live.done, inputs.ownToday.contains(quest.rawValue) else { return live }
            return QuestProgress(quest: quest, value: quest.target)
        }
    }

    /// Completed quests per finished day before `before`.
    private static func questCounts(_ id: String, ledger: [String: [String: [Int]]], before: String) -> [String: Int] {
        ledger.reduce(into: [:]) { result, item in
            guard item.key < before, let count = item.value[id]?.count, count > 0 else { return }
            result[item.key] = count
        }
    }

    private static func challengeStandings(_ inputs: ArenaInputs)
        -> (active: [ChallengeStanding], past: [ChallengeStanding]) {
        func standing(_ challenge: Challenge) -> ChallengeStanding {
            let scores = (inputs.challengeResults[challenge.id] ?? []).sorted {
                $0.score != $1.score ? $0.score > $1.score : $0.userID < $1.userID
            }
            return ChallengeStanding(challenge: challenge, scores: scores, leaders: ArenaChallenges.winners(scores))
        }
        return (
            ArenaChallenges.active(inputs.challenges, now: inputs.now).map(standing),
            ArenaChallenges.ended(inputs.challenges, now: inputs.now).map(standing)
        )
    }

    private static func rivalry(
        _ inputs: ArenaInputs,
        players: [String: ArenaPlayer],
        ranking: [String],
        joined: [String: Date]
    ) -> Rivalry? {
        let zone = inputs.league.timeZone
        let me = inputs.me
        guard let rival = ArenaRivalry.rival(of: me, ranking: ranking),
              let mine = players[me]?.today, let theirs = players[rival]?.today else { return nil }
        let calendar = LeagueCalendar.calendar(zone)
        let todayStart = calendar.startOfDay(for: inputs.now)
        // Finished days since both of you joined.
        let since = [joined[me], joined[rival], inputs.league.createdAt].compactMap(\.self).max() ?? todayStart
        let finished = LeagueCalendar.dayKeys(
            in: DateInterval(start: min(since, todayStart), end: todayStart),
            through: todayStart,
            zone: zone
        )
        let week = LeagueCalendar.interval(.week, now: inputs.now, zone: zone)
        let weekDays = LeagueCalendar.dayKeys(in: week, through: inputs.now, zone: zone)
        let record = ArenaRivalry.record(me: me, rival: rival, daily: inputs.daily, days: finished)
        let streak = ArenaRivalry.winStreak(me: me, rival: rival, daily: inputs.daily, days: finished)
        return Rivalry(
            me: me,
            rival: rival,
            mine: mine,
            theirs: theirs,
            share: ArenaRivalry.share(mine: mine.chapters, theirs: theirs.chapters),
            won: record.won,
            lost: record.lost,
            tied: record.tied,
            leadChanges: ArenaRivalry.leadChanges(me: me, rival: rival, daily: inputs.daily, days: weekDays),
            streakHolder: streak.holder,
            streakDays: streak.days
        )
    }

    static func achievementStats(_ inputs: ArenaInputs, id: String, player: ArenaPlayer?) -> AchievementStats {
        let entry = inputs.allTime.first { $0.userID == id }
        let days = Set(inputs.daily.filter { $0.userID == id && $0.chapters > 0 }.map(\.day))
        let hours = inputs.allHours.filter { $0.userID == id }
        return AchievementStats(
            chapters: entry?.chapters ?? 0,
            seconds: entry?.seconds ?? 0,
            longestStreak: LeagueMath.longestStreak(days: days, zone: inputs.league.timeZone),
            nightChapters: hours.filter { (0 ... 4).contains($0.hour) }.reduce(0) { $0 + $1.chapters },
            earlyChapters: hours.filter { (5 ... 8).contains($0.hour) }.reduce(0) { $0 + $1.chapters },
            genres: entry?.genres.count { $0.value > 0 } ?? 0,
            series: entry?.series ?? 0,
            challengeWins: player?.trophies.count ?? 0,
            longestWinRun: ArenaChallenges.longestWinRun(
                id,
                challenges: inputs.challenges,
                results: inputs.challengeResults,
                joined: player?.joinedAt,
                now: inputs.now
            ),
            perfectDays: player?.perfectDays ?? 0
        )
    }

    static func pastSeasons(_ inputs: ArenaInputs, id: String) -> [PastSeason] {
        ArenaSeason.past(before: inputs.now, zone: inputs.league.timeZone).reversed().compactMap { season in
            guard let xp = inputs.pastSeasons[season.number], let mine = xp[id] else { return nil }
            let place = 1 + xp.values.count { $0 > mine }
            return PastSeason(season: season, xp: mine, place: place)
        }
    }

    /// Season XP per player for a finished season, from its days (per-day minute cap) and the
    /// challenges that ended in it. Players with no XP have no entry.
    static func seasonXP(
        _ season: ArenaSeason,
        daily: [DailyRow],
        zone: TimeZone,
        challenges: [Challenge],
        results: [Int: [ChallengeScore]],
        bets: [Bet] = [],
        now: Date = .distantFuture
    ) -> [String: Int] {
        var xp: [String: Int] = [:]
        for row in LeagueMath.rows(daily, in: season.interval, zone: zone) {
            xp[row.userID, default: 0] += ArenaXP.reads(chapters: row.chapters, seconds: row.seconds)
        }
        for challenge in challenges where season.owns(challengeEnd: challenge.endsAt) {
            for winner in ArenaChallenges.winners(results[challenge.id] ?? []) {
                xp[winner, default: 0] += ArenaXP.perChallengeWin
            }
        }
        for (player, total) in ArenaBets.xp(
            bets: bets,
            challenges: challenges,
            results: results,
            now: now,
            season: season
        ) {
            xp[player, default: 0] += total
        }
        // Shown (and ranked) clamped at 0 (v6).
        return xp.mapValues { max($0, 0) }
    }
}
