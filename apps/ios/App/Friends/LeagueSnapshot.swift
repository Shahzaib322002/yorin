import Foundation

/// One period's board with v1's fun layer (titles, medals, streaks), worked out once per load.
struct LeagueSnapshot: Equatable, Sendable {
    var league: FriendsLeague
    var me: String
    var period: LeaguePeriod
    var now: Date
    /// The selected period's board, ranked.
    var board: [BoardEntry]
    /// This month's board (titles, head-to-head wins).
    var monthBoard: [BoardEntry]
    /// Daily rows for the last 400 days (or since the league's first month, if earlier).
    var daily: [DailyRow]
    var feed: [FeedRow]
    var titles: [LeagueTitle]
    var cabinet: [String: [MedalPeriod: MedalCounts]]
    var streaks: [String: Int]
    var places: [String: Int]
    var standing: LeagueMath.Standing?

    /// Season: this month ranked by season XP (when given).
    var seasonXP: [String: Int] = [:]

    // swiftlint:disable:next function_parameter_count
    static func make(
        league: FriendsLeague,
        me: String,
        period: LeaguePeriod,
        board: [BoardEntry],
        monthBoard: [BoardEntry],
        daily: [DailyRow],
        monthHours: [HourRow],
        feed: [FeedRow],
        now: Date,
        seasonXP: [String: Int] = [:]
    ) -> LeagueSnapshot {
        let zone = league.timeZone
        let members = Array(Set((board + monthBoard).map(\.userID))).sorted()
        let streaks = LeagueMath.streaks(members: members, daily: daily, now: now, zone: zone)
        let month = LeagueCalendar.interval(.month, now: now, zone: zone)
        let bySeason = period == .season
        let ranked = bySeason ? LeagueMath.ranked(board, xp: seasonXP) : LeagueMath.ranked(board)
        let places = bySeason
            ? LeagueMath.places(seasonXP.filter { id, _ in ranked.contains { $0.userID == id } }
                .mapValues { LeagueScore(chapters: $0, seconds: 0) })
            : LeagueMath.places(Dictionary(uniqueKeysWithValues: ranked.map {
                ($0.userID, LeagueScore(chapters: $0.chapters, seconds: $0.seconds))
            }))
        return LeagueSnapshot(
            league: league,
            me: me,
            period: period,
            now: now,
            board: ranked,
            monthBoard: LeagueMath.ranked(monthBoard),
            daily: daily,
            feed: feed,
            titles: LeagueTitles.titles(
                monthBoard: monthBoard,
                monthDaily: LeagueMath.rows(daily, in: month, zone: zone),
                monthHours: monthHours,
                streaks: streaks
            ),
            cabinet: LeagueMath.cabinet(
                members: members,
                daily: daily,
                created: league.createdAt,
                now: now,
                zone: zone
            ),
            streaks: streaks,
            places: places,
            standing: bySeason ? nil : LeagueMath.standing(of: me, in: ranked),
            seasonXP: seasonXP
        )
    }

    /// The period's board out of a loaded Arena: no extra request.
    static func make(arena: ArenaSnapshot, period: LeaguePeriod) -> LeagueSnapshot {
        let inputs = arena.inputs.value
        let board = switch period {
        case .today: inputs.today
        case .week: inputs.week
        case .month, .season: inputs.month
        case .allTime: inputs.allTime
        }
        return make(
            league: inputs.league,
            me: inputs.me,
            period: period,
            board: board,
            monthBoard: inputs.month,
            daily: inputs.daily,
            monthHours: inputs.monthHours,
            feed: inputs.feed,
            now: inputs.now,
            seasonXP: arena.players.mapValues(\.seasonXP)
        )
    }

    /// What the board ranks by: season XP on the season board, chapters otherwise.
    func score(_ entry: BoardEntry) -> Int {
        period == .season ? seasonXP[entry.userID] ?? 0 : entry.chapters
    }

    func scoreText(_ entry: BoardEntry) -> String {
        period == .season ? "\(score(entry)) XP" : LeagueFormat.chapters(entry.chapters)
    }

    var interval: DateInterval {
        LeagueCalendar.interval(period, now: now, zone: league.timeZone)
    }

    var mine: BoardEntry? {
        board.first { $0.userID == me }
    }

    var rivals: [BoardEntry] {
        board.filter { $0.userID != me }
    }

    /// Name, avatar and title of anyone in the league.
    func member(_ id: String) -> BoardEntry? {
        board.first { $0.userID == id } ?? monthBoard.first { $0.userID == id }
    }

    /// The selected period's daily rows.
    var periodDaily: [DailyRow] {
        LeagueMath.rows(daily, in: interval, zone: league.timeZone)
    }

    var monthDaily: [DailyRow] {
        LeagueMath.rows(
            daily,
            in: LeagueCalendar.interval(.month, now: now, zone: league.timeZone),
            zone: league.timeZone
        )
    }

    /// Titles `id` holds now.
    func titles(heldBy id: String) -> [LeagueTitle] {
        titles.filter { $0.holder == id }
    }

    func medals(of id: String) -> [MedalPeriod: MedalCounts] {
        cabinet[id] ?? [:]
    }

    func totalMedals(of id: String) -> MedalCounts {
        medals(of: id).values.reduce(into: MedalCounts()) { total, counts in
            total.gold += counts.gold
            total.silver += counts.silver
            total.bronze += counts.bronze
        }
    }
}
