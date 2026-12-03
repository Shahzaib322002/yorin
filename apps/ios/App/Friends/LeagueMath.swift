import Foundation

/// A player's score for one period: what ranking and medals compare.
struct LeagueScore: Equatable, Sendable {
    var chapters = 0
    var seconds = 0

    /// Better: more chapters, then more time.
    func beats(_ other: LeagueScore) -> Bool {
        chapters != other.chapters ? chapters > other.chapters : seconds > other.seconds
    }
}

enum Medal: Int, CaseIterable, Comparable, Sendable {
    case gold = 1, silver, bronze

    var emoji: String {
        switch self {
        case .gold: "🥇"
        case .silver: "🥈"
        case .bronze: "🥉"
        }
    }

    var name: String {
        switch self {
        case .gold: "Gold"
        case .silver: "Silver"
        case .bronze: "Bronze"
        }
    }

    static func < (lhs: Medal, rhs: Medal) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

struct MedalCounts: Equatable, Sendable {
    var gold = 0
    var silver = 0
    var bronze = 0

    var total: Int {
        gold + silver + bronze
    }

    subscript(medal: Medal) -> Int {
        switch medal {
        case .gold: gold
        case .silver: silver
        case .bronze: bronze
        }
    }

    mutating func add(_ medal: Medal) {
        switch medal {
        case .gold: gold += 1
        case .silver: silver += 1
        case .bronze: bronze += 1
        }
    }
}

/// Ranking, medals and streaks (backend/README.md, "Fun layer"). Pure functions of the RPC
/// results, so both apps reach the same answers.
enum LeagueMath {
    /// Chapters desc, then seconds desc, then display name.
    static func ranked(_ entries: [BoardEntry]) -> [BoardEntry] {
        entries.sorted { lhs, rhs in
            if lhs.chapters != rhs.chapters {
                return lhs.chapters > rhs.chapters
            }
            if lhs.seconds != rhs.seconds {
                return lhs.seconds > rhs.seconds
            }
            let order = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            return order == .orderedSame ? lhs.userID < rhs.userID : order == .orderedAscending
        }
    }

    /// By XP (season board), then the usual order.
    static func ranked(_ entries: [BoardEntry], xp: [String: Int]) -> [BoardEntry] {
        let order = Dictionary(uniqueKeysWithValues: ranked(entries).enumerated().map { ($1.userID, $0) })
        return entries.sorted { lhs, rhs in
            let left = xp[lhs.userID] ?? 0
            let right = xp[rhs.userID] ?? 0
            return left != right ? left > right : (order[lhs.userID] ?? 0) < (order[rhs.userID] ?? 0)
        }
    }

    /// Places with shared ties (1, 1, 3): one more than the number of players strictly ahead.
    /// Equal chapters and equal time tie; the name only orders the list.
    static func places(_ scores: [String: LeagueScore]) -> [String: Int] {
        var places: [String: Int] = [:]
        for (id, score) in scores {
            places[id] = 1 + scores.values.count { $0.beats(score) }
        }
        return places
    }

    /// The medals of one completed period: gold for 1st, silver for 2nd, bronze for 3rd when
    /// there are at least three members. Nothing when nobody read a chapter. `scores` holds
    /// every member, zeros included.
    static func medals(_ scores: [String: LeagueScore]) -> [String: Medal] {
        guard scores.values.contains(where: { $0.chapters > 0 }) else { return [:] }
        var result: [String: Medal] = [:]
        for (id, place) in places(scores) {
            guard let medal = Medal(rawValue: place) else { continue }
            if medal == .bronze, scores.count < 3 {
                continue
            }
            result[id] = medal
        }
        return result
    }

    /// Every member's medal counts per period type, over completed periods since the league
    /// was created, from `league_daily` rows.
    static func cabinet(
        members: [String],
        daily: [DailyRow],
        created: Date,
        now: Date,
        zone: TimeZone
    ) -> [String: [MedalPeriod: MedalCounts]] {
        var cabinet: [String: [MedalPeriod: MedalCounts]] = [:]
        for member in members {
            cabinet[member] = Dictionary(uniqueKeysWithValues: MedalPeriod.allCases.map { ($0, MedalCounts()) })
        }
        let dated = daily.compactMap { row in LeagueCalendar.date(dayKey: row.day, zone: zone).map { (row, $0) } }
        let memberSet = Set(members)
        for period in MedalPeriod.allCases {
            for interval in LeagueCalendar.completed(period, since: created, now: now, zone: zone) {
                var scores = Dictionary(uniqueKeysWithValues: members.map { ($0, LeagueScore()) })
                for (row, date) in dated where memberSet.contains(row.userID) && interval.contains(date)
                    && date < interval.end {
                    scores[row.userID]?.chapters += row.chapters
                    scores[row.userID]?.seconds += row.seconds
                }
                for (id, medal) in medals(scores) {
                    cabinet[id]?[period]?.add(medal)
                }
            }
        }
        return cabinet
    }

    /// Consecutive days with a chapter, ending today or yesterday (league time zone).
    static func streak(days: Set<String>, now: Date, zone: TimeZone) -> Int {
        let calendar = LeagueCalendar.calendar(zone)
        var day = calendar.startOfDay(for: now)
        if !days.contains(LeagueCalendar.dayKey(day, zone: zone)) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day),
                  days.contains(LeagueCalendar.dayKey(yesterday, zone: zone)) else { return 0 }
            day = yesterday
        }
        var count = 0
        while days.contains(LeagueCalendar.dayKey(day, zone: zone)) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }

    /// Every member's current streak.
    static func streaks(members: [String], daily: [DailyRow], now: Date, zone: TimeZone) -> [String: Int] {
        var days: [String: Set<String>] = [:]
        for row in daily where row.chapters > 0 {
            days[row.userID, default: []].insert(row.day)
        }
        return Dictionary(uniqueKeysWithValues: members
            .map { ($0, streak(days: days[$0] ?? [], now: now, zone: zone)) })
    }

    /// Rows whose day falls in `interval`.
    static func rows(_ daily: [DailyRow], in interval: DateInterval, zone: TimeZone) -> [DailyRow] {
        daily.filter { row in
            guard let date = LeagueCalendar.date(dayKey: row.day, zone: zone) else { return false }
            return date >= interval.start && date < interval.end
        }
    }

    /// Most chapters each member read in one day among `daily`.
    static func bestDays(_ daily: [DailyRow]) -> [String: Int] {
        daily.reduce(into: [:]) { best, row in best[row.userID] = max(best[row.userID] ?? 0, row.chapters) }
    }

    /// The one member with the highest value at or above `minimum`; nobody on a tie.
    static func uniqueMax<Value: Comparable>(_ values: [String: Value], minimum: Value) -> String? {
        let eligible = values.filter { $0.value >= minimum }
        guard let top = eligible.values.max() else { return nil }
        let leaders = eligible.filter { $0.value == top }
        return leaders.count == 1 ? leaders.first?.key : nil
    }

    /// The one member with the lowest value; nobody on a tie.
    static func uniqueMin(_ values: [String: some Comparable]) -> String? {
        guard let bottom = values.values.min() else { return nil }
        let leaders = values.filter { $0.value == bottom }
        return leaders.count == 1 ? leaders.first?.key : nil
    }

    /// Days of `daily` won by `me` and by `rival` (more chapters, then more time).
    static func dayWins(me: String, rival: String, daily: [DailyRow]) -> (mine: Int, theirs: Int) {
        var perDay: [String: [String: LeagueScore]] = [:]
        for row in daily where row.userID == me || row.userID == rival {
            perDay[row.day, default: [:]][row.userID] = LeagueScore(chapters: row.chapters, seconds: row.seconds)
        }
        var wins = (mine: 0, theirs: 0)
        for scores in perDay.values {
            let mine = scores[me] ?? LeagueScore()
            let theirs = scores[rival] ?? LeagueScore()
            if mine.beats(theirs) {
                wins.mine += 1
            } else if theirs.beats(mine) {
                wins.theirs += 1
            }
        }
        return wins
    }

    /// "Leading by 3 chapters" / "Behind Ana by 2 chapters" for the live period.
    static func standing(of me: String, in entries: [BoardEntry]) -> Standing? {
        let ranked = ranked(entries)
        guard let index = ranked.firstIndex(where: { $0.userID == me }), ranked.count > 1 else { return nil }
        let mine = ranked[index]
        let scores = Dictionary(uniqueKeysWithValues: ranked.map {
            ($0.userID, LeagueScore(chapters: $0.chapters, seconds: $0.seconds))
        })
        let place = places(scores)[me] ?? index + 1
        if place == 1 {
            let others = ranked.filter { $0.userID != me }
            let runnerUp = others.first
            let gap = mine.chapters - (runnerUp?.chapters ?? 0)
            let tied = others.contains { scores[$0.userID] == scores[me] }
            return Standing(place: 1, gap: gap, rival: runnerUp?.displayName, tied: tied, total: ranked.count)
        }
        let leader = ranked[0]
        return Standing(
            place: place,
            gap: leader.chapters - mine.chapters,
            rival: leader.displayName,
            tied: false,
            total: ranked.count
        )
    }

    struct Standing: Equatable, Sendable {
        var place: Int
        /// Chapters ahead of 2nd (when 1st) or behind 1st.
        var gap: Int
        /// The runner-up (when 1st) or the leader.
        var rival: String?
        var tied: Bool
        var total: Int

        var headline: String {
            let chapters = gap == 1 ? "1 chapter" : "\(gap) chapters"
            if tied {
                return "Tied for first"
            }
            if place == 1 {
                return gap > 0 ? "Leading by \(chapters)" : "Leading on time read"
            }
            return gap > 0 ? "Behind by \(chapters)" : "Behind on time read"
        }
    }
}
