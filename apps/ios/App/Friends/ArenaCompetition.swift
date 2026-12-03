import Foundation

// Challenges, rivalry and achievements (backend/README.md, "v2"). Pure functions of the RPCs.

enum ArenaChallenges {
    /// The winners of a finished challenge: the highest score above 0; ties share the win.
    static func winners(_ scores: [ChallengeScore]) -> Set<String> {
        guard let top = scores.map(\.score).max(), top > 0 else { return [] }
        return Set(scores.filter { $0.score == top }.map(\.userID))
    }

    /// Running now, the soonest to end first (a weekly and a special can overlap).
    static func active(_ challenges: [Challenge], now: Date) -> [Challenge] {
        challenges.filter { $0.status(at: now) == .active }.sorted { ($0.endsAt, $0.id) < ($1.endsAt, $1.id) }
    }

    /// The next one to start.
    static func upcoming(_ challenges: [Challenge], now: Date) -> Challenge? {
        challenges.filter { $0.status(at: now) == .upcoming }.min { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
    }

    /// Finished, most recent first.
    static func ended(_ challenges: [Challenge], now: Date) -> [Challenge] {
        challenges.filter { $0.status(at: now) == .ended }.sorted { ($0.endsAt, $0.id) > ($1.endsAt, $1.id) }
    }

    /// Every player's 🏆 trophies: the finished challenges they won, most recent first.
    static func trophies(
        challenges: [Challenge],
        results: [Int: [ChallengeScore]],
        now: Date
    ) -> [String: [Challenge]] {
        var trophies: [String: [Challenge]] = [:]
        for challenge in ended(challenges, now: now) {
            for winner in winners(results[challenge.id] ?? []) {
                trophies[winner, default: []].append(challenge)
            }
        }
        return trophies
    }

    /// The longest run of finished challenges won back to back by `player`, in the order they
    /// ended, counting only challenges that ended after the player joined.
    static func longestWinRun(
        _ player: String,
        challenges: [Challenge],
        results: [Int: [ChallengeScore]],
        joined: Date?,
        now: Date
    ) -> Int {
        let finished = ended(challenges, now: now).reversed().filter { $0.endsAt > (joined ?? .distantPast) }
        var best = 0
        var run = 0
        for challenge in finished {
            if winners(results[challenge.id] ?? []).contains(player) {
                run += 1
                best = max(best, run)
            } else {
                run = 0
            }
        }
        return best
    }

    /// "2d 4h", "3h 12m", "45m", "<1m".
    static func countdown(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds), 0)
        let days = total / 86400
        let hours = total % 86400 / 3600
        let minutes = total % 3600 / 60
        if days > 0 {
            return "\(days)d \(hours)h"
        }
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return minutes > 0 ? "\(minutes)m" : "<1m"
    }
}

/// You against your rival.
struct Rivalry: Equatable, Sendable {
    var me: String
    var rival: String
    var mine: LeagueScore
    var theirs: LeagueScore
    /// Your share of today's chapters, 0…1 (0.5 when both are at 0).
    var share: Double
    var won: Int
    var lost: Int
    var tied: Int
    var leadChanges: Int
    /// Who won the most recent finished days in a row, and how many.
    var streakHolder: String?
    var streakDays: Int

    /// Positive when you're ahead today (chapters).
    var gap: Int {
        mine.chapters - theirs.chapters
    }

    var leader: String? {
        if mine.beats(theirs) {
            return me
        }
        return theirs.beats(mine) ? rival : nil
    }
}

/// Days won, lost and tied against a rival.
struct DayRecord: Equatable, Sendable {
    var won = 0
    var lost = 0
    var tied = 0
}

enum ArenaRivalry {
    /// The player right above you in `ranking` (best first), or right below when you're 1st.
    static func rival(of me: String, ranking: [String]) -> String? {
        guard let index = ranking.firstIndex(of: me) else { return ranking.first { $0 != me } }
        if index > 0 {
            return ranking[index - 1]
        }
        return ranking.count > 1 ? ranking[1] : nil
    }

    /// Your chapters / (yours + theirs), 0.5 when both are 0.
    static func share(mine: Int, theirs: Int) -> Double {
        let total = max(mine, 0) + max(theirs, 0)
        return total == 0 ? 0.5 : Double(max(mine, 0)) / Double(total)
    }

    private static func scores(_ player: String, _ daily: [DailyRow]) -> [String: LeagueScore] {
        daily.filter { $0.userID == player }.reduce(into: [:]) { result, row in
            result[row.day, default: LeagueScore()].chapters += row.chapters
            result[row.day, default: LeagueScore()].seconds += row.seconds
        }
    }

    /// Days won, lost and tied over `days` (chapters, then seconds). Days neither player read
    /// are skipped.
    static func record(me: String, rival: String, daily: [DailyRow], days: [String]) -> DayRecord {
        let mine = scores(me, daily)
        let theirs = scores(rival, daily)
        var result = DayRecord()
        for day in days {
            let left = mine[day] ?? LeagueScore()
            let right = theirs[day] ?? LeagueScore()
            if left.chapters == 0, right.chapters == 0, left.seconds == 0, right.seconds == 0 {
                continue
            }
            if left.beats(right) {
                result.won += 1
            } else if right.beats(left) {
                result.lost += 1
            } else {
                result.tied += 1
            }
        }
        return result
    }

    /// How often the lead passed from one player to the other over `days` (this week so far),
    /// comparing running totals at the end of each day. A tie keeps the previous leader.
    static func leadChanges(me: String, rival: String, daily: [DailyRow], days: [String]) -> Int {
        let mine = scores(me, daily)
        let theirs = scores(rival, daily)
        var left = LeagueScore()
        var right = LeagueScore()
        var leader: String?
        var changes = 0
        for day in days {
            left.chapters += mine[day]?.chapters ?? 0
            left.seconds += mine[day]?.seconds ?? 0
            right.chapters += theirs[day]?.chapters ?? 0
            right.seconds += theirs[day]?.seconds ?? 0
            let now: String? = left.beats(right) ? me : right.beats(left) ? rival : nil
            if let now, now != leader {
                if leader != nil {
                    changes += 1
                }
                leader = now
            }
        }
        return changes
    }

    /// Who won the latest of `days` and how many days in a row they won, walking back from the
    /// last day; a tie ends the run (and a tied last day means no streak).
    static func winStreak(
        me: String,
        rival: String,
        daily: [DailyRow],
        days: [String]
    ) -> (holder: String?, days: Int) {
        let mine = scores(me, daily)
        let theirs = scores(rival, daily)
        var holder: String?
        var count = 0
        for day in days.reversed() {
            let left = mine[day] ?? LeagueScore()
            let right = theirs[day] ?? LeagueScore()
            let winner: String? = left.beats(right) ? me : right.beats(left) ? rival : nil
            guard let winner, holder == nil || winner == holder else { break }
            holder = winner
            count += 1
        }
        return (holder, count)
    }
}

/// Lifetime badges, from counted reads (and, for Taste Maker, suggestions friends added).
enum ArenaAchievement: String, CaseIterable, Sendable, Identifiable {
    case firstChapter, bookworm, libraryCard, archivist, weekWarrior, unstoppable, nightOwl, earlyBird
    case genreHopper, collector, marathoner, champion, dynasty, perfectionist, tasteMaker

    var id: String {
        rawValue
    }

    var name: String {
        switch self {
        case .firstChapter: "First Chapter"
        case .bookworm: "Bookworm"
        case .libraryCard: "Library Card"
        case .archivist: "Archivist"
        case .weekWarrior: "Week Warrior"
        case .unstoppable: "Unstoppable"
        case .nightOwl: "Night Owl"
        case .earlyBird: "Early Bird"
        case .genreHopper: "Genre Hopper"
        case .collector: "Collector"
        case .marathoner: "Marathoner"
        case .champion: "Champion"
        case .dynasty: "Dynasty"
        case .perfectionist: "Perfectionist"
        case .tasteMaker: "Taste Maker"
        }
    }

    var rule: String {
        switch self {
        case .firstChapter: "Read your first chapter"
        case .bookworm: "Read 100 chapters"
        case .libraryCard: "Read 500 chapters"
        case .archivist: "Read 1,000 chapters"
        case .weekWarrior: "Read 7 days in a row"
        case .unstoppable: "Read 30 days in a row"
        case .nightOwl: "50 chapters between 0:00 and 5:00"
        case .earlyBird: "50 chapters between 5:00 and 9:00"
        case .genreHopper: "Read 10 different genres"
        case .collector: "Read 25 different series"
        case .marathoner: "Read for 10 hours in total"
        case .champion: "Win a challenge"
        case .dynasty: "Win 3 challenges in a row"
        case .perfectionist: "Complete 7 perfect days"
        case .tasteMaker: "3 of your suggestions added by friends"
        }
    }

    var symbol: String {
        switch self {
        case .firstChapter: "book.fill"
        case .bookworm: "books.vertical.fill"
        case .libraryCard: "creditcard.fill"
        case .archivist: "archivebox.fill"
        case .weekWarrior: "flame.fill"
        case .unstoppable: "bolt.heart.fill"
        case .nightOwl: "moon.stars.fill"
        case .earlyBird: "sunrise.fill"
        case .genreHopper: "theatermasks.fill"
        case .collector: "square.stack.3d.up.fill"
        case .marathoner: "figure.run"
        case .champion: "trophy.fill"
        case .dynasty: "crown.fill"
        case .perfectionist: "star.circle.fill"
        case .tasteMaker: "gift.fill"
        }
    }

    /// The badge's colour, as a hex for the views.
    var hex: UInt32 {
        switch self {
        case .firstChapter: 0x34C759
        case .bookworm: 0x30B0C7
        case .libraryCard: 0x5E5CE6
        case .archivist: 0xA2845E
        case .weekWarrior: 0xFF9F0A
        case .unstoppable: 0xFF375F
        case .nightOwl: 0x5856D6
        case .earlyBird: 0xFFB340
        case .genreHopper: 0xBF5AF2
        case .collector: 0x0A84FF
        case .marathoner: 0x32D74B
        case .champion: 0xF5C542
        case .dynasty: 0xFFD60A
        case .perfectionist: 0xFF6482
        case .tasteMaker: 0x64D2FF
        }
    }

    var target: Int {
        switch self {
        case .firstChapter, .champion: 1
        case .bookworm: 100
        case .libraryCard: 500
        case .archivist: 1000
        case .weekWarrior, .perfectionist: 7
        case .unstoppable: 30
        case .nightOwl, .earlyBird: 50
        case .genreHopper, .marathoner: 10
        case .collector: 25
        case .dynasty, .tasteMaker: 3
        }
    }
}

/// The lifetime numbers achievements look at.
struct AchievementStats: Equatable, Sendable {
    var chapters = 0
    var seconds = 0
    var longestStreak = 0
    var nightChapters = 0
    var earlyChapters = 0
    var genres = 0
    var series = 0
    var challengeWins = 0
    var longestWinRun = 0
    var perfectDays = 0
    /// Filled in from suggestions, which the Arena snapshot doesn't load.
    var suggestionsAccepted = 0

    // One case per achievement reads clearer than any split.
    // swiftlint:disable:next cyclomatic_complexity
    func value(_ achievement: ArenaAchievement) -> Int {
        switch achievement {
        case .firstChapter, .bookworm, .libraryCard, .archivist: chapters
        case .weekWarrior, .unstoppable: longestStreak
        case .nightOwl: nightChapters
        case .earlyBird: earlyChapters
        case .genreHopper: genres
        case .collector: series
        case .marathoner: seconds / 3600
        case .champion: challengeWins
        case .dynasty: longestWinRun
        case .perfectionist: perfectDays
        case .tasteMaker: suggestionsAccepted
        }
    }

    func progress(_ achievement: ArenaAchievement) -> AchievementProgress {
        AchievementProgress(achievement: achievement, value: value(achievement))
    }

    var all: [AchievementProgress] {
        ArenaAchievement.allCases.map(progress)
    }
}

struct AchievementProgress: Equatable, Sendable, Identifiable {
    let achievement: ArenaAchievement
    let value: Int

    var id: String {
        achievement.rawValue
    }

    var unlocked: Bool {
        value >= achievement.target
    }

    var fraction: Double {
        min(Double(value) / Double(achievement.target), 1)
    }
}

extension LeagueMath {
    /// The longest run of consecutive days with a chapter, ever.
    static func longestStreak(days: Set<String>, zone: TimeZone) -> Int {
        let calendar = LeagueCalendar.calendar(zone)
        let dates = days.compactMap { LeagueCalendar.date(dayKey: $0, zone: zone) }.sorted()
        var best = 0
        var run = 0
        var previous: Date?
        for date in dates {
            if let previous, let next = calendar.date(byAdding: .day, value: 1, to: previous),
               calendar.isDate(next, inSameDayAs: date) {
                run += 1
            } else {
                run = 1
            }
            best = max(best, run)
            previous = date
        }
        return best
    }
}
