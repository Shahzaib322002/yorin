import Foundation
import MangaData

/// How often a series gets chapters, inferred from its chapters' upload dates (or the dates they
/// were found, when the source gives none).
enum ReleaseRhythm: Equatable, Sendable {
    /// Every week on `weekday` (Calendar's numbering: 1 is Sunday).
    case weekly(weekday: Int, confidence: Double)
    /// Every `days` days, not tied to a weekday.
    case everyNDays(Int, confidence: Double)
    /// No steady pattern; `averageDays` apart on average.
    case irregular(averageDays: Double)
    /// No release for over three times the usual interval.
    case hiatus(usualDays: Double, sinceDays: Int)
    /// Too few releases to tell.
    case unknown

    /// The line the details page shows, or nil when there is nothing to say.
    var summary: String? {
        switch self {
        case let .weekly(weekday, _):
            "Usually updates on \(Self.weekdayName(weekday))s"
        case let .everyNDays(days, _):
            switch days {
            case 1: "Usually updates daily"
            case 14: "Usually updates every 2 weeks"
            case 28 ... 31: "Usually updates monthly"
            default: "Usually updates every \(days) days"
            }
        case let .irregular(average):
            average >= 1.5 ? "Updates irregularly, about every \(Int(average.rounded())) days" : "Updates irregularly"
        case let .hiatus(_, since):
            "Likely on hiatus: no new chapter in \(since) days"
        case .unknown:
            nil
        }
    }

    var systemImage: String {
        switch self {
        case .weekly, .everyNDays: "calendar.badge.clock"
        case .irregular: "waveform.path.ecg"
        case .hiatus: "pause.circle"
        case .unknown: "questionmark.circle"
        }
    }

    static func weekdayName(_ weekday: Int) -> String {
        // The app is in English; a bare calendar's symbols can come out abbreviated.
        let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        return names[((weekday - 1) % 7 + 7) % 7]
    }
}

enum ReleaseRhythmLogic {
    static let day: Millis = 86_400_000
    /// Fewer distinct release days than this tell nothing.
    static let minimumReleases = 4
    /// Only the latest releases count: a series' pace changes over the years.
    static let window = 12

    /// When each chapter came out: its upload date, else when it was found.
    static func releaseDates(_ chapters: [ChapterRecord]) -> [Millis] {
        chapters.map { $0.dateUpload > 0 ? $0.dateUpload : $0.dateFetch }.filter { $0 > 0 }
    }

    static func infer(_ chapters: [ChapterRecord], now: Millis, calendar: Calendar = .current) -> ReleaseRhythm {
        infer(dates: releaseDates(chapters), now: now, calendar: calendar)
    }

    static func infer(dates: [Millis], now: Millis, calendar: Calendar = .current) -> ReleaseRhythm {
        // Chapters out on the same day are one release (several at once are common).
        let days = Array(Set(dates.map { calendar.startOfDay(for: date($0)) })).sorted().suffix(window)
        guard days.count >= minimumReleases, let last = days.last else { return .unknown }
        let intervals = zip(days.dropFirst(), days).map { later, earlier in
            max(1, (later.timeIntervalSince(earlier) / 86400).rounded())
        }
        let usual = median(intervals)
        let since = Int(date(now).timeIntervalSince(last) / 86400)
        if Double(since) > 3 * max(usual, 1), since > 7 {
            return .hiatus(usualDays: usual, sinceDays: since)
        }
        let tolerance = max(1, usual * 0.25)
        let steady = Double(intervals.count { abs($0 - usual) <= tolerance }) / Double(intervals.count)
        guard steady >= 0.6 else {
            return .irregular(averageDays: intervals.reduce(0, +) / Double(intervals.count))
        }
        if (6 ... 8).contains(usual) {
            let weekdays = days.map { calendar.component(.weekday, from: $0) }
            let counts = Dictionary(weekdays.map { ($0, 1) }, uniquingKeysWith: +)
            if let (weekday, count) = counts.max(by: { $0.value < $1.value }) {
                let share = Double(count) / Double(weekdays.count)
                if share >= 0.6 {
                    return .weekly(weekday: weekday, confidence: min(steady, share))
                }
            }
        }
        return .everyNDays(Int(usual), confidence: steady)
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    static func date(_ millis: Millis) -> Date {
        Date(timeIntervalSince1970: TimeInterval(millis) / 1000)
    }

    // MARK: Upcoming

    /// A series likely to release on a day.
    struct Expected: Equatable, Identifiable {
        let mangaID: Int64
        /// The start of the day it is expected.
        let day: Date
        let confidence: Double
        var id: String {
            "\(mangaID)-\(day.timeIntervalSince1970)"
        }
    }

    /// The days in `[today, today + days)` a series with `rhythm` is likely to release on.
    /// `last` is its latest release.
    static func expected(
        mangaID: Int64,
        rhythm: ReleaseRhythm,
        lastRelease last: Millis,
        now: Millis,
        days: Int = 7,
        calendar: Calendar = .current
    ) -> [Expected] {
        let today = calendar.startOfDay(for: date(now))
        let range = (0 ..< days).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        guard let end = calendar.date(byAdding: .day, value: days, to: today) else { return [] }
        let lastDay = calendar.startOfDay(for: date(last))
        switch rhythm {
        case let .weekly(weekday, confidence):
            return range.filter { calendar.component(.weekday, from: $0) == weekday && $0 > lastDay }
                .map { Expected(mangaID: mangaID, day: $0, confidence: confidence) }
        case let .everyNDays(interval, confidence):
            return stepping(from: lastDay, every: interval, today: today, end: end, calendar: calendar)
                .map { Expected(mangaID: mangaID, day: $0, confidence: confidence) }
        case let .irregular(average):
            // A rough guess: the average gap after the last release, once.
            let interval = max(1, Int(average.rounded()))
            return stepping(from: lastDay, every: interval, today: today, end: end, calendar: calendar)
                .prefix(1)
                .map { Expected(mangaID: mangaID, day: $0, confidence: 0.3) }
        case .hiatus, .unknown:
            return []
        }
    }

    /// `start + n × interval` days that fall in `[today, end)`: a missed release keeps the
    /// series on its schedule.
    private static func stepping(
        from start: Date,
        every interval: Int,
        today: Date,
        end: Date,
        calendar: Calendar
    ) -> [Date] {
        guard interval > 0, var next = calendar.date(byAdding: .day, value: interval, to: start) else { return [] }
        if next < today {
            let overdue = calendar.dateComponents([.day], from: next, to: today).day ?? 0
            let steps = (overdue + interval - 1) / interval
            next = calendar.date(byAdding: .day, value: steps * interval, to: next) ?? today
        }
        var result: [Date] = []
        while next < end {
            result.append(next)
            guard let following = calendar.date(byAdding: .day, value: interval, to: next) else { break }
            next = following
        }
        return result
    }

    static func confidenceTitle(_ confidence: Double) -> String {
        switch confidence {
        case 0.8...: "Very likely"
        case 0.6...: "Likely"
        default: "Maybe"
        }
    }
}
