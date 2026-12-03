import Foundation

// XP, levels, seasons and tiers (backend/README.md, "Gamification"). Pure functions, so the iOS
// and Android apps reach the same numbers from the same RPC results.

enum ArenaXP {
    /// XP is violet on both apps.
    static let colorHex: UInt32 = 0x8B5CF6
    static let perChapter = 10
    /// Minutes count up to this many per chapter, so leaving the reader open earns nothing.
    static let minutesCapPerChapter = 30
    static let perChallengeWin = 250
    static let perQuest = 50

    /// `10 × chapters + min(minutes, 30 × chapters)`, minutes = floor(seconds / 60).
    static func reads(chapters: Int, seconds: Int) -> Int {
        let chapters = max(chapters, 0)
        let minutes = max(seconds, 0) / 60
        return perChapter * chapters + min(minutes, minutesCapPerChapter * chapters)
    }

    /// Reads XP over days: the minutes cap applies per day (Arena time zone), so the sum of
    /// `league_daily` rows is what lifetime, season and XP-over-time all use.
    static func reads(days: [DailyRow]) -> Int {
        days.reduce(0) { $0 + reads(chapters: $1.chapters, seconds: $1.seconds) }
    }

    static func total(readsXP: Int, challengeWins: Int, quests: Int) -> Int {
        readsXP + perChallengeWin * challengeWins + perQuest * quests
    }
}

/// A level from lifetime XP: level L needs `50 × L × (L + 1)` XP in total.
struct ArenaLevel: Equatable, Sendable {
    let xp: Int
    let level: Int

    init(xp: Int) {
        self.xp = max(xp, 0)
        level = Self.level(forXP: max(xp, 0))
    }

    static func threshold(_ level: Int) -> Int {
        50 * level * (level + 1)
    }

    static func level(forXP xp: Int) -> Int {
        // Start from the closed form, then settle on the exact integer.
        var level = Int(((sqrt(1 + 4 * Double(max(xp, 0)) / 50) - 1) / 2).rounded(.down))
        while threshold(level + 1) <= xp {
            level += 1
        }
        while level > 0, threshold(level) > xp {
            level -= 1
        }
        return level
    }

    /// 1–4 Novice Reader … 50+ Legendary Reader. Level 0 is a Novice too.
    static func name(_ level: Int) -> String {
        switch level {
        case ..<5: "Novice Reader"
        case 5 ..< 10: "Page Turner"
        case 10 ..< 15: "Chapter Chaser"
        case 15 ..< 20: "Binge Apprentice"
        case 20 ..< 25: "Manga Knight"
        case 25 ..< 30: "Arc Conqueror"
        case 30 ..< 40: "Volume Lord"
        case 40 ..< 50: "Otaku Sage"
        default: "Legendary Reader"
        }
    }

    var name: String {
        Self.name(level)
    }

    var floor: Int {
        Self.threshold(level)
    }

    var next: Int {
        Self.threshold(level + 1)
    }

    /// 0…1 of the way from this level to the next.
    var progress: Double {
        Double(xp - floor) / Double(max(next - floor, 1))
    }

    var toNext: Int {
        next - xp
    }
}

/// A season's rank badge, from that season's XP.
enum ArenaTier: Int, CaseIterable, Comparable, Codable, Sendable {
    case bronze, silver, gold, platinum, diamond, legend

    var threshold: Int {
        switch self {
        case .bronze: 0
        case .silver: 500
        case .gold: 1500
        case .platinum: 3000
        case .diamond: 5000
        case .legend: 8000
        }
    }

    var name: String {
        switch self {
        case .bronze: "Bronze"
        case .silver: "Silver"
        case .gold: "Gold"
        case .platinum: "Platinum"
        case .diamond: "Diamond"
        case .legend: "Legend"
        }
    }

    /// The symbol inside the badge.
    var symbol: String {
        switch self {
        case .bronze: "shield.fill"
        case .silver: "shield.lefthalf.filled"
        case .gold: "crown.fill"
        case .platinum: "star.circle.fill"
        case .diamond: "diamond.fill"
        case .legend: "sparkles"
        }
    }

    /// The contract's colours (legend's is the start of its purple → pink gradient).
    var hex: UInt32 {
        switch self {
        case .bronze: 0xCD7F32
        case .silver: 0xC0C7D0
        case .gold: 0xF5C542
        case .platinum: 0x5ED3C9
        case .diamond: 0x6AA8FF
        case .legend: 0x9B5CFF
        }
    }

    static func tier(forXP xp: Int) -> ArenaTier {
        allCases.last { xp >= $0.threshold } ?? .bronze
    }

    var next: ArenaTier? {
        ArenaTier(rawValue: rawValue + 1)
    }

    /// 0…1 of the way to the next tier; 1 at Legend.
    static func progress(xp: Int) -> Double {
        let tier = tier(forXP: xp)
        guard let next = tier.next else { return 1 }
        return Double(xp - tier.threshold) / Double(next.threshold - tier.threshold)
    }

    static func < (lhs: ArenaTier, rhs: ArenaTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Seasons are calendar months in the Arena's time zone, numbered from November 2026.
struct ArenaSeason: Equatable, Hashable, Sendable {
    let number: Int
    let interval: DateInterval
    let monthName: String

    static let firstYear = 2026
    static let firstMonth = 11

    /// "Season 1 — November 2026".
    var name: String {
        "Season \(number) — \(monthName)"
    }

    var shortName: String {
        "Season \(number)"
    }

    static func number(year: Int, month: Int) -> Int {
        (year - firstYear) * 12 + (month - firstMonth) + 1
    }

    static func containing(_ date: Date, zone: TimeZone) -> ArenaSeason {
        let calendar = LeagueCalendar.calendar(zone)
        let parts = calendar.dateComponents([.year, .month], from: date)
        let interval = LeagueCalendar.interval(.month, now: date, zone: zone)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "LLLL yyyy"
        return ArenaSeason(
            number: number(year: parts.year ?? firstYear, month: parts.month ?? firstMonth),
            interval: interval,
            monthName: formatter.string(from: interval.start)
        )
    }

    /// Finished seasons from Season 1 up to the one before `now`'s, oldest first.
    static func past(before now: Date, zone: TimeZone) -> [ArenaSeason] {
        let calendar = LeagueCalendar.calendar(zone)
        guard let first = calendar.date(from: DateComponents(year: firstYear, month: firstMonth, day: 1)) else {
            return []
        }
        var result: [ArenaSeason] = []
        var season = containing(first, zone: zone)
        while season.interval.end <= now, result.count < 240 {
            result.append(season)
            season = containing(season.interval.end, zone: zone)
        }
        return result
    }

    /// Whether a challenge ending at `end` counts for this season: its `ends_at` falls in the
    /// month (Arena time zone), start included, end excluded.
    func owns(challengeEnd end: Date) -> Bool {
        end >= interval.start && end < interval.end
    }
}
