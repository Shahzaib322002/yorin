import Foundation

/// Everything a player's profile shows, from the loaded Arena (any player, not just you).
struct PlayerStats: Equatable, Sendable {
    var chapters = 0
    var series = 0
    var allSeconds = 0
    var seasonSeconds = 0
    var weekSeconds = 0
    var currentStreak = 0
    var longestStreak = 0
    var bestDay = 0
    /// Chapters per hour of the day (Arena time zone), 24 values.
    var hours = Array(repeating: 0, count: 24)
    /// Chapters per genre, most first.
    var genres: [GenreCount] = []
    var topSeries: [TopSeries] = []

    /// Average minutes per chapter, among timed reading; nil without any.
    var minutesPerChapter: Double? {
        chapters > 0 && allSeconds > 0 ? Double(allSeconds) / 60 / Double(chapters) : nil
    }

    /// The hour with the most chapters, nil before any read.
    var favouriteHour: Int? {
        guard let top = hours.max(), top > 0 else { return nil }
        return hours.firstIndex(of: top)
    }
}

struct GenreCount: Equatable, Sendable, Identifiable {
    var genre: String
    var chapters: Int

    var id: String {
        genre
    }
}

/// A genre and who reads it most in a period: owned by the one player with the most chapters,
/// contested on a tie for the most, unclaimed when nobody read it.
struct GenreTerritory: Equatable, Sendable, Identifiable {
    enum Status: Equatable, Sendable {
        case owned(String)
        case contested
        case unclaimed
    }

    var genre: String
    /// Every player's chapters in it, most first.
    var counts: [PlayerCount]
    /// A genre challenge is running for it (listed first, marked 🔥).
    var live = false

    var id: String {
        genre
    }

    var total: Int {
        counts.reduce(0) { $0 + $1.chapters }
    }

    var status: Status {
        guard let top = counts.first?.chapters, top > 0 else { return .unclaimed }
        return counts.count { $0.chapters == top } == 1 ? .owned(counts[0].player) : .contested
    }

    var owner: String? {
        if case let .owned(player) = status {
            return player
        }
        return nil
    }
}

struct PlayerCount: Equatable, Sendable {
    var player: String
    var chapters: Int
}

enum GenreWars {
    static let maxTerritories = 12

    /// Territories for the period's `board`. `genres` is the Arena's genre map (all-time, most
    /// read first); genres with a running challenge (`live`, lowercased) come first.
    static func territories(
        _ board: [BoardEntry],
        genres: [String],
        live: Set<String> = [],
        limit: Int = maxTerritories
    ) -> [GenreTerritory] {
        let ordered = genres.filter { live.contains($0.lowercased()) } + genres
            .filter { !live.contains($0.lowercased()) }
        return ordered.prefix(limit).map { genre in
            let counts = board.map { PlayerCount(player: $0.userID, chapters: $0.genres[genre] ?? 0) }
                .sorted { $0.chapters != $1.chapters ? $0.chapters > $1.chapters : $0.player < $1.player }
            return GenreTerritory(genre: genre, counts: counts, live: live.contains(genre.lowercased()))
        }
    }

    /// A player's genres on `board`, most first (ties by name).
    static func genres(of player: String, board: [BoardEntry], limit: Int = 12) -> [GenreCount] {
        let genres = board.first { $0.userID == player }?.genres ?? [:]
        return Array(genres.filter { $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit)
            .map { GenreCount(genre: $0.key, chapters: $0.value) })
    }

    /// Crowns per player.
    static func owned(_ territories: [GenreTerritory]) -> [String: Int] {
        territories.reduce(into: [:]) { result, territory in
            if let owner = territory.owner {
                result[owner, default: 0] += 1
            }
        }
    }

    /// Genres both players read on `board`, by their combined chapters (ties by name).
    static func shared(_ me: String, _ rival: String, board: [BoardEntry], limit: Int = 6) -> [SharedGenre] {
        let mine = board.first { $0.userID == me }?.genres ?? [:]
        let theirs = board.first { $0.userID == rival }?.genres ?? [:]
        return Array(mine.keys.filter { (mine[$0] ?? 0) > 0 && (theirs[$0] ?? 0) > 0 }
            .map { SharedGenre(genre: $0, mine: mine[$0] ?? 0, theirs: theirs[$0] ?? 0) }
            .sorted { lhs, rhs in
                let left = lhs.mine + lhs.theirs
                let right = rhs.mine + rhs.theirs
                return left != right ? left > right : lhs.genre < rhs.genre
            }
            .prefix(limit))
    }
}

/// A genre two players both read, with each one's chapters.
struct SharedGenre: Equatable, Sendable {
    var genre: String
    var mine: Int
    var theirs: Int
}

/// Cumulative XP at the end of a day.
struct XPPoint: Equatable, Sendable, Identifiable {
    var day: Date
    var xp: Int

    var id: Date {
        day
    }
}

extension ArenaSnapshot {
    /// A player's reading numbers.
    func stats(for id: String) -> PlayerStats {
        let inputs = inputs.value
        let all = inputs.allTime.first { $0.userID == id }
        let days = inputs.daily.filter { $0.userID == id && $0.chapters > 0 }
        var hours = Array(repeating: 0, count: 24)
        for row in inputs.allHours where row.userID == id && (0 ..< 24).contains(row.hour) {
            hours[row.hour] += row.chapters
        }
        return PlayerStats(
            chapters: all?.chapters ?? 0,
            series: all?.series ?? 0,
            allSeconds: all?.seconds ?? 0,
            seasonSeconds: inputs.month.first { $0.userID == id }?.seconds ?? 0,
            weekSeconds: inputs.week.first { $0.userID == id }?.seconds ?? 0,
            currentStreak: players[id]?.streak ?? 0,
            longestStreak: LeagueMath.longestStreak(days: Set(days.map(\.day)), zone: zone),
            bestDay: LeagueMath.bestDays(days)[id] ?? 0,
            hours: hours,
            genres: GenreWars.genres(of: id, board: inputs.allTime),
            topSeries: all?.topSeries ?? []
        )
    }

    func achievements(for id: String) -> [AchievementProgress] {
        id == me ? achievements : Self.achievementStats(inputs.value, id: id, player: players[id]).all
    }

    func pastSeasons(for id: String) -> [PastSeason] {
        id == me ? pastSeasons : Self.pastSeasons(inputs.value, id: id)
    }

    /// The player's day record against everyone else, over finished days since both joined.
    func records(for id: String) -> [(rival: String, record: DayRecord)] {
        let calendar = LeagueCalendar.calendar(zone)
        let todayStart = calendar.startOfDay(for: now)
        return ranking.filter { $0 != id }.map { rival in
            let since = [players[id]?.joinedAt, players[rival]?.joinedAt, league.createdAt].compactMap(\.self).max()
                ?? todayStart
            let days = LeagueCalendar.dayKeys(
                in: DateInterval(start: min(since, todayStart), end: todayStart),
                through: todayStart,
                zone: zone
            )
            return (rival, ArenaRivalry.record(me: id, rival: rival, daily: inputs.value.daily, days: days))
        }
    }

    /// Running genre challenges, by lowercased genre (for highlighting their genre).
    var activeGenres: [String: Challenge] {
        Dictionary(
            active.compactMap { standing in
                standing.challenge.metric == .genre ? standing.challenge.genre.map { (
                    $0.lowercased(),
                    standing.challenge
                ) } : nil
            },
            uniquingKeysWith: { lhs, _ in lhs }
        )
    }

    /// The Arena's genres, all time, most read first.
    var arenaGenres: [String] {
        LeagueTitles.topGenres(inputs.value.allTime, limit: 40)
    }

    /// A player's XP at the end of each day since they joined (reads per day, quests, challenge
    /// wins on the day they ended); the last point is their lifetime XP.
    func xpTimeline(for id: String) -> [XPPoint] {
        guard let player = players[id] else { return [] }
        let inputs = inputs.value
        let calendar = LeagueCalendar.calendar(zone)
        let todayStart = calendar.startOfDay(for: now)
        let rows = inputs.daily.filter { $0.userID == id }
        let first = ([player.joinedAt].compactMap(\.self) + rows.compactMap { LeagueCalendar.date(
            dayKey: $0.day,
            zone: zone
        ) })
        .min() ?? todayStart
        let keys = LeagueCalendar.dayKeys(
            in: DateInterval(start: min(first, todayStart), end: todayStart.addingTimeInterval(86400 * 2)),
            through: now,
            zone: zone
        )
        let reads = Dictionary(
            rows.map { ($0.day, ArenaXP.reads(chapters: $0.chapters, seconds: $0.seconds)) },
            uniquingKeysWith: +
        )
        var quests = inputs.questLedger.compactMapValues { $0[id]?.count }.filter { $0.key < todayKey }
        quests[todayKey] = max(player.questsDone - quests.values.reduce(0, +), 0)
        let wins = Dictionary(
            player.trophies.map { (LeagueCalendar.dayKey($0.endsAt, zone: zone), 1) },
            uniquingKeysWith: +
        )
        // Settled bets land on the day their challenge ended (v6).
        let bets = Dictionary(
            settledBets(for: id).map { (LeagueCalendar.dayKey($0.challenge.endsAt, zone: zone), $0.xp) },
            uniquingKeysWith: +
        )
        var total = 0
        return keys.compactMap { key in
            total += (reads[key] ?? 0) + ArenaXP.perQuest * (quests[key] ?? 0) + ArenaXP
                .perChallengeWin * (wins[key] ?? 0) + (bets[key] ?? 0)
            return LeagueCalendar.date(dayKey: key, zone: zone).map { XPPoint(day: $0, xp: max(total, 0)) }
        }
    }

    /// A player's settled bets, the most recent first (XP history).
    func settledBets(for id: String) -> [ArenaBets.Settled] {
        let inputs = inputs.value
        return ArenaBets.settled(
            id,
            bets: inputs.bets,
            challenges: inputs.challenges,
            results: inputs.challengeResults,
            now: now
        )
    }
}
