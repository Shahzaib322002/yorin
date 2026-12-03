import Foundation
import MangaData

/// The reading card's numbers: chapters and time read over the last seven days, chapters per
/// day for the bar chart, and the streak of consecutive days with at least one chapter read.
/// Days follow `calendar`, so its time zone decides where midnight falls.
struct ReadingActivity: Equatable {
    struct Day: Identifiable, Equatable {
        let date: Date
        let chapters: Int

        var id: Date {
            date
        }
    }

    /// The last seven days, oldest first, today last.
    var days: [Day] = []
    var chapters = 0
    var timeRead: Millis = 0
    var streak = 0
    var readToday = false
    /// Whether anything was ever read; without it the card has nothing to say.
    var hasHistory = false

    init() {}

    init(entries: [ReadingLogEntry], now: Date, calendar: Calendar) {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        var perDay: [Date: Int] = [:]
        for entry in entries where entry.lastRead > 0 {
            let day = calendar.startOfDay(for: Self.date(entry.lastRead))
            perDay[day, default: 0] += 1
            if day >= start, day <= today {
                chapters += 1
                timeRead += max(entry.timeRead, 0)
            }
        }
        days = (0 ..< 7).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: start).map { Day(date: $0, chapters: perDay[$0] ?? 0) }
        }
        streak = Self.streak(readDays: Set(perDay.keys), today: today, calendar: calendar)
        readToday = perDay[today] != nil
        hasHistory = !perDay.isEmpty
    }

    /// Consecutive days with reading, ending today, or yesterday when nothing is read yet
    /// today (the streak is still alive until the day ends). `readDays` are starts of days.
    static func streak(readDays: Set<Date>, today: Date, calendar: Calendar) -> Int {
        var day = today
        if !readDays.contains(day) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day),
                  readDays.contains(yesterday) else { return 0 }
            day = yesterday
        }
        var count = 0
        while readDays.contains(day) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }

    /// The tallest bar, at least one, so an empty week draws flat bars.
    var maxPerDay: Int {
        max(days.map(\.chapters).max() ?? 0, 1)
    }

    static func date(_ millis: Millis) -> Date {
        Date(timeIntervalSince1970: Double(millis) / 1000)
    }
}
