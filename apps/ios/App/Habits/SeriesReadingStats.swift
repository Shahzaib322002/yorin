import Foundation
import MangaData

/// One series' reading stats for its details page: time spent, chapters a day while reading it,
/// when it was started and last read, and when it would be finished at that pace.
struct SeriesReadingStats: Equatable {
    /// Active reading time, in seconds.
    var timeRead: TimeInterval
    var chaptersFinished: Int
    var started: Date?
    var lastRead: Date?
    /// Days with at least one chapter of the series finished.
    var readingDays: Int
    /// Chapters finished per day from the first read to the latest; nil before any finish.
    var chaptersPerDay: Double?
    var unread: Int
    /// Days left at `chaptersPerDay`: 0 when caught up, nil without a pace.
    var daysToFinish: Int?

    init(record: SeriesReadingRecord, unread: Int, calendar: Calendar = .current) {
        timeRead = TimeInterval(record.timeRead) / 1000
        chaptersFinished = record.finishTimes.count
        started = record.firstRead.map(ReadingActivity.date)
        lastRead = record.lastRead.map(ReadingActivity.date)
        readingDays = Set(record.finishTimes.map { calendar.startOfDay(for: ReadingActivity.date($0)) }).count
        self.unread = unread
        if let started, let lastRead {
            chaptersPerDay = Self.chaptersPerDay(
                finished: chaptersFinished,
                from: started,
                to: lastRead,
                calendar: calendar
            )
        }
        daysToFinish = Self.daysToFinish(unread: unread, perDay: chaptersPerDay)
    }

    /// Whether there is anything to show: the series was read at some point.
    var hasHistory: Bool {
        lastRead != nil
    }

    /// Chapters a day over the local days from `start` to `end`, both counted.
    static func chaptersPerDay(finished: Int, from start: Date, to end: Date, calendar: Calendar) -> Double? {
        guard finished > 0 else { return nil }
        let first = calendar.startOfDay(for: min(start, end))
        let last = calendar.startOfDay(for: max(start, end))
        let days = (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1
        return Double(finished) / Double(max(days, 1))
    }

    /// Whole days to read `unread` chapters at `perDay`, rounded up.
    static func daysToFinish(unread: Int, perDay: Double?) -> Int? {
        guard unread > 0 else { return 0 }
        guard let perDay, perDay > 0 else { return nil }
        return Int((Double(unread) / perDay).rounded(.up))
    }

    // MARK: Text

    /// "3h 20m", "45m", "Under a minute".
    static func durationText(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        guard minutes > 0 else { return "Under a minute" }
        let hours = minutes / 60
        guard hours > 0 else { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(hours)h" : "\(hours)h \(minutes % 60)m"
    }

    /// "2.5", "1", "0.3": one decimal, none when whole.
    static func rateText(_ perDay: Double) -> String {
        let rounded = (perDay * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
    }

    /// "At your pace you'll finish in 12 days", or why there is no estimate.
    var paceText: String {
        switch daysToFinish {
        case 0?: "You're caught up"
        case 1?: "At your pace you'll finish in 1 day"
        case let days?: "At your pace you'll finish in \(days) days"
        case nil: "Finish a chapter to get an estimate"
        }
    }

    /// The details page's one line: "3h 20m read · 2.5 chapters a day".
    var summary: String {
        var parts = ["\(Self.durationText(timeRead)) read"]
        if let chaptersPerDay {
            let rate = Self.rateText(chaptersPerDay)
            parts.append(rate == "1" ? "1 chapter a day" : "\(rate) chapters a day")
        }
        return parts.joined(separator: " · ")
    }
}
