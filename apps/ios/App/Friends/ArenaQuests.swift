import Foundation

/// The daily quest pool, in the contract's order (the raw value is the pool index).
enum ArenaQuest: Int, CaseIterable, Codable, Sendable, Identifiable {
    case read3, minutes20, twoSeries, beforeNine, afterTen, streak, outRead, read5, newSeries, minutes45

    var id: Int {
        rawValue
    }

    var emoji: String {
        switch self {
        case .read3: "📖"
        case .minutes20: "⏳"
        case .twoSeries: "🎨"
        case .beforeNine: "🌅"
        case .afterTen: "🌙"
        case .streak: "🔥"
        case .outRead: "⚔️"
        case .read5: "📚"
        case .newSeries: "🧭"
        case .minutes45: "⏱️"
        }
    }

    var title: String {
        switch self {
        case .read3: "Read 3 chapters"
        case .minutes20: "Read for 20 minutes"
        case .twoSeries: "Read 2 different series"
        case .beforeNine: "Read a chapter before 9:00"
        case .afterTen: "Read a chapter after 22:00"
        case .streak: "Keep your streak alive"
        case .outRead: "Out-read your rival today"
        case .read5: "Read 5 chapters"
        case .newSeries: "Read a series you haven't read this week"
        case .minutes45: "Read for 45 minutes"
        }
    }

    /// A few words for the library's pills.
    var shortTitle: String {
        switch self {
        case .read3: "3 chapters"
        case .minutes20: "20 min"
        case .twoSeries: "2 series"
        case .beforeNine: "Before 9:00"
        case .afterTen: "After 22:00"
        case .streak: "Streak"
        case .outRead: "Out-read"
        case .read5: "5 chapters"
        case .newSeries: "New series"
        case .minutes45: "45 min"
        }
    }

    var target: Int {
        switch self {
        case .read3: 3
        case .minutes20: 20
        case .twoSeries: 2
        case .read5: 5
        case .minutes45: 45
        case .beforeNine, .afterTen, .streak, .outRead, .newSeries: 1
        }
    }

    /// Quests `league_daily` alone can decide, so both phones agree on any past day.
    var fromDailyRows: Bool {
        switch self {
        case .read3, .read5, .minutes20, .minutes45, .streak, .outRead: true
        case .twoSeries, .beforeNine, .afterTen, .newSeries: false
        }
    }
}

/// What one player did on one day, as much as the quests need.
struct QuestDayStats: Equatable, Sendable {
    var chapters = 0
    var seconds = 0
    /// Distinct series that day.
    var series = 0
    /// Chapters per hour of the day (Arena time zone).
    var hours: [Int: Int] = [:]
    /// Read a series that day which they hadn't read earlier in the same week.
    var newSeries = false
    /// The most chapters any other player read that day.
    var othersBest = 0
}

/// A quest's state for one player on one day.
struct QuestProgress: Equatable, Sendable, Identifiable {
    let quest: ArenaQuest
    let value: Int

    var id: Int {
        quest.rawValue
    }

    var target: Int {
        quest.target
    }

    var done: Bool {
        value >= target
    }

    var fraction: Double {
        min(Double(value) / Double(max(target, 1)), 1)
    }

    /// "2/3", "12/20 min", "✓".
    var label: String {
        if done {
            return "Done"
        }
        switch quest {
        case .minutes20, .minutes45: return "\(value)/\(target) min"
        case .read3, .read5, .twoSeries: return "\(value)/\(target)"
        default: return "0/1"
        }
    }
}

enum ArenaQuests {
    /// Day 0 of the quest rotation.
    static let epochDay = "2026-11-11"
    static let perDay = 3

    /// Days since 2026-11-11 in the Arena's zone (negative before it).
    static func dayIndex(_ date: Date, zone: TimeZone) -> Int {
        dayIndex(dayKey: LeagueCalendar.dayKey(date, zone: zone), zone: zone)
    }

    static func dayIndex(dayKey: String, zone: TimeZone) -> Int {
        let calendar = LeagueCalendar.calendar(zone)
        guard let epoch = LeagueCalendar.date(dayKey: epochDay, zone: zone),
              let day = LeagueCalendar.date(dayKey: dayKey, zone: zone) else { return 0 }
        return calendar.dateComponents([.day], from: epoch, to: day).day ?? 0
    }

    /// Quest i = POOL[(D × 7 + i × 5) mod count], moving on to the next index on a duplicate.
    static func quests(dayIndex: Int) -> [ArenaQuest] {
        let pool = ArenaQuest.allCases
        var chosen: [ArenaQuest] = []
        for slot in 0 ..< perDay {
            var index = modulo(dayIndex * 7 + slot * 5, pool.count)
            while chosen.contains(pool[index]) {
                index = (index + 1) % pool.count
            }
            chosen.append(pool[index])
        }
        return chosen
    }

    static func quests(on dayKey: String, zone: TimeZone) -> [ArenaQuest] {
        quests(dayIndex: dayIndex(dayKey: dayKey, zone: zone))
    }

    private static func modulo(_ value: Int, _ divisor: Int) -> Int {
        ((value % divisor) + divisor) % divisor
    }

    /// How far a player got with `quest` on a day.
    static func progress(_ quest: ArenaQuest, _ stats: QuestDayStats) -> QuestProgress {
        let minutes = max(stats.seconds, 0) / 60
        let value = switch quest {
        case .read3, .read5: stats.chapters
        case .minutes20, .minutes45: minutes
        case .twoSeries: stats.series
        case .beforeNine: stats.hours.contains { $0.key < 9 && $0.value > 0 } ? 1 : 0
        case .afterTen: stats.hours.contains { $0.key >= 22 && $0.value > 0 } ? 1 : 0
        case .streak: stats.chapters > 0 ? 1 : 0
        case .outRead: stats.chapters > 0 && stats.chapters > stats.othersBest ? 1 : 0
        case .newSeries: stats.newSeries && stats.chapters > 0 ? 1 : 0
        }
        return QuestProgress(quest: quest, value: max(value, 0))
    }

    /// The quests a player completed with `stats` among `quests`.
    static func completed(_ quests: [ArenaQuest], _ stats: QuestDayStats) -> [ArenaQuest] {
        quests.filter { progress($0, stats).done }
    }

    /// Every player's stats for one day from `league_daily` alone (chapters, time, rivals'
    /// best); series, hours and new series stay empty.
    static func dailyStats(day: String, members: [String], daily: [DailyRow]) -> [String: QuestDayStats] {
        let rows = daily.filter { $0.day == day }
        var stats = Dictionary(uniqueKeysWithValues: members.map { ($0, QuestDayStats()) })
        for row in rows where stats[row.userID] != nil {
            stats[row.userID]?.chapters += row.chapters
            stats[row.userID]?.seconds += row.seconds
        }
        let chapters = stats.mapValues(\.chapters)
        for member in members {
            stats[member]?.othersBest = chapters.filter { $0.key != member }.values.max() ?? 0
        }
        return stats
    }

    /// Every player's full stats for a day from that day's board and hours, plus the week's
    /// series counts up to the day's start and end (for "a series you haven't read this week").
    static func fullStats(
        members: [String],
        dayBoard: [BoardEntry],
        dayHours: [HourRow],
        weekBefore: [BoardEntry]?,
        weekThrough: [BoardEntry]?
    ) -> [String: QuestDayStats] {
        var stats = Dictionary(uniqueKeysWithValues: members.map { ($0, QuestDayStats()) })
        for entry in dayBoard where stats[entry.userID] != nil {
            stats[entry.userID]?.chapters = entry.chapters
            stats[entry.userID]?.seconds = entry.seconds
            stats[entry.userID]?.series = entry.series
        }
        for row in dayHours where stats[row.userID] != nil {
            stats[row.userID]?.hours[row.hour, default: 0] += row.chapters
        }
        let before = Dictionary((weekBefore ?? []).map { ($0.userID, $0.series) }, uniquingKeysWith: max)
        let through = Dictionary((weekThrough ?? []).map { ($0.userID, $0.series) }, uniquingKeysWith: max)
        for member in members {
            // More distinct series by the day's end than before it means one is new this week.
            stats[member]?.newSeries = (through[member] ?? 0) > (before[member] ?? 0)
        }
        let chapters = stats.mapValues(\.chapters)
        for member in members {
            stats[member]?.othersBest = chapters.filter { $0.key != member }.values.max() ?? 0
        }
        return stats
    }
}
