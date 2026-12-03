import Foundation

/// A finished week's boards, fetched once (README v6 §2): the week itself and the 7 days before
/// it (for Genre Wars changes).
struct RecapBoards: Codable, Equatable, Sendable {
    var week: [BoardEntry]
    var before: [BoardEntry]
}

/// One player's week.
struct RecapPlayer: Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var avatarURL: String?
    var chapters: Int
    var minutes: Int
    var xp: Int
    /// The day with most chapters (ties → earliest), nil when nothing was read.
    var bestDay: (day: String, chapters: Int)?
    var topSeries: TopSeries?
    /// The settled bet, if they placed one.
    var bet: Int?

    static func == (lhs: RecapPlayer, rhs: RecapPlayer) -> Bool {
        lhs.id == rhs.id && lhs.chapters == rhs.chapters && lhs.minutes == rhs.minutes && lhs.xp == rhs.xp
            && lhs.bestDay?.day == rhs.bestDay?.day && lhs.bestDay?.chapters == rhs.bestDay?.chapters
            && lhs.topSeries == rhs.topSeries && lhs.bet == rhs.bet && lhs.name == rhs.name
    }
}

/// A genre whose Genre Wars state changed over the week.
struct RecapGenreChange: Equatable, Sendable {
    var genre: String
    var before: GenreTerritory.Status
    var after: GenreTerritory.Status
}

/// "Week 46 recap".
struct WeekRecap: Equatable, Sendable, Identifiable {
    var challenge: Challenge
    var week: Int
    var me: String
    /// Best first: chapters, then seconds.
    var players: [RecapPlayer]
    /// Nil when the top two are level on chapters and seconds ("Tied week").
    var winner: String?
    var scores: [ChallengeScore]
    var challengeWinners: Set<String>
    var genreChanges: [RecapGenreChange]
    var leadChanges: Int
    var dateRange: String

    var id: Int {
        challenge.id
    }

    var title: String {
        "Week \(week) recap"
    }

    func player(_ id: String) -> RecapPlayer? {
        players.first { $0.id == id }
    }

    func name(_ id: String) -> String {
        id == me ? "You" : player(id)?.name ?? "Someone"
    }

    /// "Riku won the week 🏆" / "You won the week 🏆" / "Tied week".
    var headline: String {
        guard let winner else { return "Tied week" }
        return "\(name(winner)) won the week 🏆"
    }

    /// "Action: Riku took it" / "Romance: now contested" / "Isekai: unclaimed".
    func text(_ change: RecapGenreChange) -> String {
        switch change.after {
        case let .owned(owner): "\(change.genre): \(owner == me ? "you" : name(owner)) took it"
        case .contested: "\(change.genre): now contested"
        case .unclaimed: "\(change.genre): unclaimed"
        }
    }

    /// "Tue · 14 chapters".
    static func bestDayText(_ best: (day: String, chapters: Int), zone: TimeZone) -> String {
        let weekday = LeagueCalendar.date(dayKey: best.day, zone: zone).map { date in
            date.formatted(Date.FormatStyle(timeZone: zone).weekday(.abbreviated).locale(Locale(identifier: "en_US")))
        } ?? best.day
        return "\(weekday) · \(LeagueFormat.chapters(best.chapters))"
    }
}

enum ArenaRecaps {
    static let maxGenreChanges = 5
    /// The latest recap stays on the Arena this long after its week ended.
    static let freshFor: TimeInterval = 7 * 86400

    /// Finished weeks (ended challenges of ≤ 7 days), most recent first.
    static func weeks(_ challenges: [Challenge], now: Date) -> [Challenge] {
        ArenaChallenges.ended(challenges, now: now).filter(ArenaBets.isWeekly)
    }

    /// ISO-8601 week number of the week's start in the Arena's time zone.
    static func weekNumber(_ date: Date, zone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = zone
        return calendar.component(.weekOfYear, from: date)
    }

    /// "9–15 Nov" / "30 Nov – 6 Dec".
    static func dateRange(_ challenge: Challenge, zone: TimeZone) -> String {
        let calendar = LeagueCalendar.calendar(zone)
        let last = challenge.endsAt.addingTimeInterval(-1)
        let style = Date.FormatStyle(timeZone: zone).locale(Locale(identifier: "en_GB"))
        let startDay = challenge.startsAt.formatted(style.day())
        let sameMonth = calendar.component(.month, from: challenge.startsAt) == calendar.component(.month, from: last)
        let end = last.formatted(style.day().month(.abbreviated))
        let start = challenge.startsAt.formatted(style.day().month(.abbreviated))
        return sameMonth ? "\(startDay)–\(end)" : "\(start) – \(end)"
    }

    /// The recap of one finished week.
    static func make(
        _ challenge: Challenge,
        boards: RecapBoards,
        context: Context
    ) -> WeekRecap {
        let zone = context.zone
        let window = DateInterval(start: challenge.startsAt, end: max(challenge.endsAt, challenge.startsAt))
        let days = Set(LeagueCalendar.dayKeys(in: window, through: window.end, zone: zone))
        let scores = (context.results[challenge.id] ?? []).sorted {
            $0.score != $1.score ? $0.score > $1.score : $0.userID < $1.userID
        }
        let entries = Dictionary(boards.week.map { ($0.userID, $0) }, uniquingKeysWith: { lhs, _ in lhs })
        let players = players(challenge, boards: boards, scores: scores, days: days, context: context)
        let score = { (player: RecapPlayer) in
            LeagueScore(chapters: player.chapters, seconds: entries[player.id]?.seconds ?? 0)
        }
        let winner: String? = if let first = players.first,
                                 players.count < 2 || score(first).beats(score(players[1])),
                                 first.chapters > 0 || (entries[first.id]?.seconds ?? 0) > 0 {
            first.id
        } else {
            nil
        }
        let leadChanges = context.rival.map { rival in
            ArenaRivalry.leadChanges(me: context.me, rival: rival, daily: context.daily, days: days.sorted())
        } ?? 0
        return WeekRecap(
            challenge: challenge,
            week: weekNumber(challenge.startsAt, zone: zone),
            me: context.me,
            players: players,
            winner: winner,
            scores: scores,
            challengeWinners: ArenaChallenges.winners(scores),
            genreChanges: genreChanges(before: boards.before, after: boards.week),
            leadChanges: leadChanges,
            dateRange: dateRange(challenge, zone: zone)
        )
    }

    /// Everyone's week, best first (chapters, then seconds, then name).
    private static func players(
        _ challenge: Challenge,
        boards: RecapBoards,
        scores: [ChallengeScore],
        days: Set<String>,
        context: Context
    ) -> [RecapPlayer] {
        let winners = ArenaChallenges.winners(scores)
        let ids = Array(Set(boards.week.map(\.userID) + scores.map(\.userID))).sorted()
        let entries = Dictionary(boards.week.map { ($0.userID, $0) }, uniquingKeysWith: { lhs, _ in lhs })
        let players = ids.map { id in
            let entry = entries[id]
            let rows = context.daily.filter { $0.userID == id && days.contains($0.day) }
            let bet = context.bets.first { $0.userID == id && $0.challengeID == challenge.id }
                .flatMap { ArenaBets.result($0, challenge: challenge, scores: scores, now: context.now) }
            let best = rows.filter { $0.chapters > 0 }
                .min { $0.chapters != $1.chapters ? $0.chapters > $1.chapters : $0.day < $1.day }
            return RecapPlayer(
                id: id,
                name: entry?.displayName ?? context.names[id] ?? "Player",
                avatarURL: entry?.avatarURL ?? context.avatars[id],
                chapters: entry?.chapters ?? 0,
                minutes: (entry?.seconds ?? 0) / 60,
                xp: ArenaXP.reads(days: rows) + (winners.contains(id) ? ArenaXP.perChallengeWin : 0) + (bet ?? 0),
                bestDay: best.map { (day: $0.day, chapters: $0.chapters) },
                topSeries: entry?.topSeries.first,
                bet: bet
            )
        }
        let score = { (player: RecapPlayer) in
            LeagueScore(chapters: player.chapters, seconds: entries[player.id]?.seconds ?? 0)
        }
        return players.sorted { lhs, rhs in
            let left = score(lhs)
            let right = score(rhs)
            if left.beats(right) || right.beats(left) {
                return left.beats(right)
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// What the recap needs besides the week's boards.
    struct Context {
        var me: String
        var rival: String?
        var zone: TimeZone
        var now: Date
        var daily: [DailyRow]
        var results: [Int: [ChallengeScore]]
        var bets: [Bet]
        var names: [String: String] = [:]
        var avatars: [String: String] = [:]
    }

    /// Genres whose owner state differs between the two boards, by name, at most 5.
    static func genreChanges(before: [BoardEntry], after: [BoardEntry]) -> [RecapGenreChange] {
        let genres = Set((before + after).flatMap { $0.genres.filter { $0.value > 0 }.keys })
        let old = Dictionary(
            GenreWars.territories(before, genres: Array(genres), limit: genres.count).map { ($0.genre, $0.status) },
            uniquingKeysWith: { lhs, _ in lhs }
        )
        let new = GenreWars.territories(after, genres: Array(genres), limit: genres.count)
        return new.compactMap { territory -> RecapGenreChange? in
            let previous = old[territory.genre] ?? .unclaimed
            return previous == territory.status ? nil
                : RecapGenreChange(genre: territory.genre, before: previous, after: territory.status)
        }
        .sorted { $0.genre.localizedCaseInsensitiveCompare($1.genre) == .orderedAscending }
        .prefix(maxGenreChanges)
        .map(\.self)
    }
}

extension ArenaSnapshot {
    /// Every finished week with its boards loaded, most recent first.
    static func recaps(_ inputs: ArenaInputs, rival: String?, players: [String: ArenaPlayer]) -> [WeekRecap] {
        let context = ArenaRecaps.Context(
            me: inputs.me,
            rival: rival,
            zone: inputs.league.timeZone,
            now: inputs.now,
            daily: inputs.daily,
            results: inputs.challengeResults,
            bets: inputs.bets,
            names: players.mapValues(\.name),
            avatars: players.compactMapValues(\.avatarURL)
        )
        return ArenaRecaps.weeks(inputs.challenges, now: inputs.now).compactMap { challenge in
            inputs.recapBoards[challenge.id].map { ArenaRecaps.make(challenge, boards: $0, context: context) }
        }
    }

    /// The latest recap while it is fresh (7 days after its week ended).
    var freshRecap: WeekRecap? {
        recaps.first.flatMap { now.timeIntervalSince($0.challenge.endsAt) < ArenaRecaps.freshFor ? $0 : nil }
    }

    func recap(_ id: Int) -> WeekRecap? {
        recaps.first { $0.id == id }
    }
}
