import Foundation

/// Fetches one Arena load: boards, daily rows, hours, challenges and their boards, and the
/// quest days and seasons the ledger doesn't hold yet. Results that can't change any more go
/// into the ledger so later loads skip them.
struct ArenaLoader: Sendable {
    let service: any FriendsService

    /// Days evaluated with per-day boards and hours; older unrecorded days use daily rows only.
    static let fullQuestDays = 7
    /// A finished day or challenge is final this long after it ended (late uploads land).
    static let settleTime: TimeInterval = 3 * 3600

    func load(league: FriendsLeague, me: String, now: Date, ledger: ArenaLedger) async throws
        -> (inputs: ArenaInputs, ledger: ArenaLedger) {
        let zone = league.timeZone
        let id = league.id
        let today = LeagueCalendar.interval(.today, now: now, zone: zone)
        let week = LeagueCalendar.interval(.week, now: now, zone: zone)
        let month = LeagueCalendar.interval(.month, now: now, zone: zone)
        let allTime = LeagueCalendar.interval(.allTime, now: now, zone: zone)
        let historyStart = min(league.createdAt, month.start)
        let todaysQuests = ArenaQuests.quests(on: LeagueCalendar.dayKey(now, zone: zone), zone: zone)
        let needsWeekBefore = todaysQuests.contains(.newSeries) && week.start < today.start

        async let members = service.members(league: id)
        async let challenges = service.challenges()
        async let todayBoard = service.board(league: id, from: today.start, to: today.end)
        async let weekBoard = service.board(league: id, from: week.start, to: today.end)
        async let weekBefore = needsWeekBefore
            ? service.board(league: id, from: week.start, to: today.start) : []
        async let monthBoard = service.board(league: id, from: month.start, to: month.end)
        async let allBoard = service.board(league: id, from: allTime.start, to: allTime.end)
        async let daily = service.daily(league: id, from: historyStart, to: today.end)
        async let todayHours = service.hours(league: id, from: today.start, to: today.end)
        async let monthHours = service.hours(league: id, from: month.start, to: month.end)
        async let allHours = service.hours(league: id, from: allTime.start, to: allTime.end)
        async let feed = service.feed(league: id, limit: 30)
        async let social = Self.social(service)

        var inputs = try await ArenaInputs(
            league: league,
            me: me,
            now: now,
            members: members,
            challenges: challenges,
            today: todayBoard,
            week: weekBoard,
            weekBeforeToday: needsWeekBefore ? weekBefore : [],
            month: monthBoard,
            allTime: allBoard,
            daily: daily,
            todayHours: todayHours,
            monthHours: monthHours,
            allHours: allHours,
            feed: feed
        )
        (inputs.bets, inputs.races) = await social
        if ledger.seen.questDay == LeagueCalendar.dayKey(now, zone: zone) {
            inputs.ownToday = ledger.seen.quests
        }
        var ledger = ledger
        try await loadChallenges(&inputs, ledger: &ledger)
        try await loadQuestDays(&inputs, ledger: &ledger)
        loadSeasons(&inputs, ledger: &ledger)
        return (inputs, ledger)
    }

    /// v6 bets and races; a server without them (or a failure) just means none.
    private static func social(_ service: any FriendsService) async -> ([Bet], [RaceRow]) {
        guard let social = service as? any ArenaSocialService else { return ([], []) }
        async let bets = try? social.bets()
        async let races = try? social.races()
        return await (bets ?? [], races ?? [])
    }

    /// Boards of running and finished challenges; finished ones are cached once settled.
    private func loadChallenges(_ inputs: inout ArenaInputs, ledger: inout ArenaLedger) async throws {
        let now = inputs.now
        let started = inputs.challenges.filter { $0.status(at: now) != .upcoming }
        var results: [Int: [ChallengeScore]] = [:]
        var missing: [Challenge] = []
        for challenge in started {
            if challenge.status(at: now) == .ended, let cached = ledger.challengeResults[challenge.id] {
                results[challenge.id] = cached
            } else {
                missing.append(challenge)
            }
        }
        let service = service
        let fetched = try await withThrowingTaskGroup(of: (Int, [ChallengeScore]).self) { group in
            for challenge in missing {
                group.addTask { try await (challenge.id, service.challengeBoard(id: challenge.id)) }
            }
            var collected: [Int: [ChallengeScore]] = [:]
            for try await (id, scores) in group {
                collected[id] = scores
            }
            return collected
        }
        for challenge in missing {
            let scores = fetched[challenge.id] ?? []
            results[challenge.id] = scores
            if challenge.endsAt.addingTimeInterval(Self.settleTime) <= now {
                ledger.challengeResults[challenge.id] = scores
            }
        }
        inputs.challengeResults = results
    }

    /// Quest results for finished days since the first player joined.
    private func loadQuestDays(_ inputs: inout ArenaInputs, ledger: inout ArenaLedger) async throws {
        let zone = inputs.league.timeZone
        let calendar = LeagueCalendar.calendar(zone)
        let now = inputs.now
        let todayStart = calendar.startOfDay(for: now)
        let firstJoin = inputs.members.map(\.joinedAt).min() ?? inputs.league.createdAt
        let members = Array(Set(inputs.members.map(\.userID) + inputs.allTime.map(\.userID))).sorted()
        let days = LeagueCalendar.dayKeys(
            in: DateInterval(start: min(firstJoin, todayStart), end: todayStart),
            through: todayStart,
            zone: zone
        )
        let fullFrom = calendar.date(byAdding: .day, value: -Self.fullQuestDays, to: todayStart) ?? todayStart
        var merged = ledger.quests
        for day in days where ledger.quests[day] == nil {
            guard let start = LeagueCalendar.date(dayKey: day, zone: zone),
                  let end = calendar.date(byAdding: .day, value: 1, to: start) else { continue }
            let quests = ArenaQuests.quests(on: day, zone: zone)
            let stats = if start >= fullFrom {
                try await fullStats(
                    league: inputs.league.id,
                    day: DateInterval(start: start, end: end),
                    quests: quests,
                    members: members,
                    zone: zone
                )
            } else {
                ArenaQuests.dailyStats(day: day, members: members, daily: inputs.daily)
            }
            var done: [String: [Int]] = [:]
            for member in members {
                var completed = Set(ArenaQuests.completed(quests, stats[member] ?? QuestDayStats()).map(\.rawValue))
                // Union with what this device saw completed live that day.
                if member == inputs.me, ledger.seen.questDay == day {
                    completed.formUnion(ledger.seen.quests.filter { raw in quests.contains { $0.rawValue == raw } })
                }
                if !completed.isEmpty {
                    done[member] = completed.sorted()
                }
            }
            merged[day] = done
            if end.addingTimeInterval(Self.settleTime) <= now {
                ledger.quests[day] = done
            }
        }
        inputs.questLedger = merged
    }

    private func fullStats(
        league: String,
        day: DateInterval,
        quests: [ArenaQuest],
        members: [String],
        zone: TimeZone
    ) async throws -> [String: QuestDayStats] {
        let week = LeagueCalendar.interval(.week, now: day.start, zone: zone)
        let needsHours = quests.contains(.beforeNine) || quests.contains(.afterTen)
        let needsWeek = quests.contains(.newSeries)
        async let board = service.board(league: league, from: day.start, to: day.end)
        async let hours = needsHours ? service.hours(league: league, from: day.start, to: day.end) : []
        async let before = needsWeek && week.start < day.start
            ? service.board(league: league, from: week.start, to: day.start) : []
        async let through = needsWeek ? service.board(league: league, from: week.start, to: day.end) : []
        return try await ArenaQuests.fullStats(
            members: members,
            dayBoard: board,
            dayHours: hours,
            weekBefore: before,
            weekThrough: through
        )
    }

    /// XP per player for finished seasons, cached once settled.
    private func loadSeasons(_ inputs: inout ArenaInputs, ledger: inout ArenaLedger) {
        let zone = inputs.league.timeZone
        var seasons = ledger.seasons
        for season in ArenaSeason.past(before: inputs.now, zone: zone) where seasons[season.number] == nil {
            var xp = ArenaSnapshot.seasonXP(
                season,
                daily: inputs.daily,
                zone: zone,
                challenges: inputs.challenges,
                results: inputs.challengeResults,
                bets: inputs.bets,
                now: inputs.now
            )
            for member in inputs.members where xp[member.userID] == nil {
                xp[member.userID] = 0
            }
            seasons[season.number] = xp
            if season.interval.end.addingTimeInterval(86400) <= inputs.now {
                ledger.seasons[season.number] = xp
            }
        }
        inputs.pastSeasons = seasons
    }
}

extension ArenaLoader {
    /// Boards of finished weeks since the first player joined (README v6 §2): settled weeks come
    /// from `cached`, the rest are fetched (and cached once settled). A failed fetch just leaves
    /// that week out until the next load.
    func loadRecapBoards(_ inputs: inout ArenaInputs, cached: inout [Int: RecapBoards]) async {
        let firstJoin = inputs.members.map(\.joinedAt).min() ?? inputs.league.createdAt
        let weeks = ArenaRecaps.weeks(inputs.challenges, now: inputs.now).filter { $0.endsAt > firstJoin }
        var boards: [Int: RecapBoards] = [:]
        let league = inputs.league.id
        for week in weeks {
            if let known = cached[week.id] {
                boards[week.id] = known
                continue
            }
            let before = week.startsAt.addingTimeInterval(-ArenaBets.maxWeekLength)
            async let board = service.board(league: league, from: week.startsAt, to: week.endsAt)
            async let previous = service.board(league: league, from: before, to: week.startsAt)
            guard let board = try? await board, let previous = try? await previous else { continue }
            let loaded = RecapBoards(week: board, before: previous)
            boards[week.id] = loaded
            if week.endsAt.addingTimeInterval(Self.settleTime) <= inputs.now {
                cached[week.id] = loaded
            }
        }
        inputs.recapBoards = boards
    }
}
