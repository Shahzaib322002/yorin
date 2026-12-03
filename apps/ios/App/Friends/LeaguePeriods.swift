import Foundation

/// The board's time ranges, cut in the league's time zone (backend/README.md, "Periods"). The
/// season is the calendar month, ranked by season XP.
enum LeaguePeriod: String, CaseIterable, Identifiable, Sendable {
    case today, week, month, season, allTime

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .today: "Today"
        case .week: "Week"
        case .month: "Month"
        case .season: "Season"
        case .allTime: "All"
        }
    }

    /// "this week" and friends, for sentences.
    var phrase: String {
        switch self {
        case .today: "today"
        case .week: "this week"
        case .month: "this month"
        case .season: "this season"
        case .allTime: "of all time"
        }
    }
}

/// Medals are handed out per completed day, week and month.
enum MedalPeriod: String, CaseIterable, Identifiable, Sendable {
    case day, week, month

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .day: "Daily"
        case .week: "Weekly"
        case .month: "Monthly"
        }
    }

    var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
    }
}

enum LeagueCalendar {
    /// All time starts here (UTC).
    static let allTimeStart = Date(timeIntervalSince1970: 946_684_800)

    /// Gregorian, weeks from Monday, in `zone`.
    static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    /// `[from, to)` of `period` around `now`. Days are local midnight to midnight (23 or 25
    /// hours across a DST change), weeks Monday to Monday, months 1st to 1st.
    static func interval(_ period: LeaguePeriod, now: Date, zone: TimeZone) -> DateInterval {
        let calendar = calendar(zone)
        let component: Calendar.Component
        switch period {
        case .today: component = .day
        case .week: component = .weekOfYear
        case .month, .season: component = .month
        case .allTime: return DateInterval(start: allTimeStart, end: now.addingTimeInterval(86400))
        }
        return calendar.dateInterval(of: component, for: now) ?? DateInterval(start: now, duration: 86400)
    }

    static func interval(_ period: MedalPeriod, containing date: Date, calendar: Calendar) -> DateInterval {
        calendar.dateInterval(of: period.component, for: date) ?? DateInterval(start: date, duration: 86400)
    }

    /// Every completed `period` since the league was created (the one it was created in
    /// included), oldest first.
    static func completed(_ period: MedalPeriod, since created: Date, now: Date, zone: TimeZone) -> [DateInterval] {
        let calendar = calendar(zone)
        var result: [DateInterval] = []
        var current = interval(period, containing: created, calendar: calendar)
        while current.end <= now, result.count < 5000 {
            result.append(current)
            current = interval(period, containing: current.end, calendar: calendar)
        }
        return result
    }

    /// `yyyy-MM-dd` of `date` in `zone`, as `league_daily` returns days.
    static func dayKey(_ date: Date, zone: TimeZone) -> String {
        let parts = calendar(zone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The local midnight starting the day `key` in `zone`.
    static func date(dayKey key: String, zone: TimeZone) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar(zone).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// The day keys from `interval`'s start up to `last` (inclusive), for charts.
    static func dayKeys(in interval: DateInterval, through last: Date, zone: TimeZone) -> [String] {
        let calendar = calendar(zone)
        var keys: [String] = []
        var day = calendar.startOfDay(for: interval.start)
        let end = min(interval.end, last)
        while day < end, keys.count < 400 {
            keys.append(dayKey(day, zone: zone))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return keys
    }
}
