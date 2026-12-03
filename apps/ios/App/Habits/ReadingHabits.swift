import Foundation
import MangaData

/// Local days as text ("2026-11-14"), as `reading_days` stores them: the calendar's own
/// midnight, so a day is the user's day wherever they are.
enum ReadingDay {
    static func key(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// `start ..< end` of the day holding `date`, in milliseconds.
    static func range(of date: Date, calendar: Calendar) -> (start: Millis, end: Millis) {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
        return (Millis(start.timeIntervalSince1970 * 1000), Millis(end.timeIntervalSince1970 * 1000))
    }
}

/// Chapters finished per day and what the "today" pill says: today's count, the optional daily
/// goal and the streak of days that met it. A chapter counts on the day it was first finished.
struct HabitSummary: Equatable {
    /// Chapters finished per local day (keys are starts of days).
    var perDay: [Date: Int] = [:]
    var today = 0
    /// Nil while the daily goal is off.
    var goal: Int?
    /// Consecutive days meeting the goal, ending today, or yesterday while today's isn't met yet.
    var goalStreak = 0

    init() {}

    init(finishTimes: [Millis], now: Date, goal: Int?, calendar: Calendar) {
        for time in finishTimes {
            perDay[calendar.startOfDay(for: ReadingActivity.date(time)), default: 0] += 1
        }
        let day = calendar.startOfDay(for: now)
        today = perDay[day] ?? 0
        self.goal = goal.map { max($0, 1) }
        if let goal = self.goal {
            let met = Set(perDay.filter { $0.value >= goal }.keys)
            goalStreak = ReadingActivity.streak(readDays: met, today: day, calendar: calendar)
        }
    }

    var goalMet: Bool {
        goal.map { today >= $0 } ?? false
    }

    /// Chapters still to read today for the goal; nil without one.
    var remaining: Int? {
        goal.map { max($0 - today, 0) }
    }

    /// 0 to 1 towards the goal.
    var progress: Double {
        guard let goal else { return 0 }
        return min(Double(today) / Double(goal), 1)
    }

    /// The reader's note when a chapter is finished: "Chapter 7 today · 3 left to goal".
    static func toastText(today: Int, goal: Int?) -> String {
        let count = "Chapter \(today) today"
        guard let goal else { return count }
        if today < goal {
            return "\(count) · \(goal - today) left to goal"
        }
        return today == goal ? "\(count) · Goal reached 🔥" : count
    }

    /// Siri's answer to "How many chapters did I read today".
    static func spokenAnswer(today: Int, goal: Int?, streak: Int) -> String {
        let chapters = today == 1 ? "1 chapter" : "\(today) chapters"
        var answer = today == 0 ? "You haven't finished a chapter today yet." : "You've read \(chapters) today."
        if let goal {
            if today >= goal {
                answer += " Daily goal of \(goal) reached"
                answer += streak > 1 ? ", \(streak) days in a row." : "."
            } else {
                let left = goal - today
                answer += " \(left) more for your goal of \(goal)."
            }
        }
        return answer
    }
}

/// Active reading time in the reader. Time counts between page turns, at most `idleLimit` after
/// the last one (put down, the phone reading on its own), and not while paused (the app away).
/// Time is kept per local day, split at midnight, until taken for saving.
struct ReadingClock: Equatable {
    static let idleLimit: TimeInterval = 120

    /// The last page turn or resume; nil while paused.
    private(set) var lastActivity: Date?
    /// Time not yet saved, per day key.
    private(set) var pending: [String: Millis] = [:]

    /// A page turn: counts the time since the last one.
    mutating func activity(at now: Date, calendar: Calendar) {
        accrue(until: now, calendar: calendar)
        lastActivity = now
    }

    /// The app went away or the reader closed: counts up to now and stops.
    mutating func pause(at now: Date, calendar: Calendar) {
        accrue(until: now, calendar: calendar)
        lastActivity = nil
    }

    /// The reader is back in front: counting starts again from now.
    mutating func resume(at now: Date) {
        lastActivity = now
    }

    /// The time counted so far, cleared.
    mutating func takePending() -> [String: Millis] {
        defer { pending = [:] }
        return pending
    }

    private mutating func accrue(until now: Date, calendar: Calendar) {
        guard let last = lastActivity, now > last else { return }
        var start = last
        let end = min(now, last.addingTimeInterval(Self.idleLimit))
        while start < end {
            let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start)) ?? end
            let stop = min(end, midnight)
            let key = ReadingDay.key(start, calendar: calendar)
            pending[key, default: 0] += Millis(stop.timeIntervalSince(start) * 1000)
            start = stop
        }
    }
}

/// "You stopped at Ch. 84 · 23 new since": a series not opened for `days` or more that has
/// unread chapters. "Hide" remembers the read it was hidden at, so the banner comes back after
/// the series is read and left again.
enum CatchUp {
    static let days = 30
    static let hiddenKey = "habits_catch_up_hidden"

    static func isDue(lastRead: Millis, unread: Int, now: Date, calendar: Calendar) -> Bool {
        guard unread > 0, lastRead > 0,
              let cutoff = calendar.date(byAdding: .day, value: -days, to: now) else { return false }
        return ReadingActivity.date(lastRead) <= cutoff
    }

    static func isDue(_ series: SeriesLastRead, now: Date, calendar: Calendar, hidden: [String: Millis]) -> Bool {
        guard hidden[String(series.id)] != series.lastRead else { return false }
        return isDue(lastRead: series.lastRead, unread: series.unread, now: now, calendar: calendar)
    }

    static func text(_ series: SeriesLastRead) -> String {
        let new = "\(series.unread) new since"
        guard series.chapterNumber >= 0 else { return "You stopped at \(series.chapterName) · \(new)" }
        return "You stopped at Ch. \(ChapterNumberText.format(series.chapterNumber)) · \(new)"
    }

    static func hidden(defaults: UserDefaults = .standard) -> [String: Millis] {
        (defaults.dictionary(forKey: hiddenKey) as? [String: Millis]) ?? [:]
    }

    static func hide(_ series: SeriesLastRead, defaults: UserDefaults = .standard) {
        var hidden = hidden(defaults: defaults)
        hidden[String(series.id)] = series.lastRead
        defaults.set(hidden, forKey: hiddenKey)
    }
}

/// Chapter numbers as people write them: "84", "84.5".
enum ChapterNumberText {
    static func format(_ number: Double) -> String {
        number.rounded() == number ? String(Int(number)) : String(format: "%g", number)
    }
}
