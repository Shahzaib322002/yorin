import Foundation

/// The stretch of time a recap covers: an ISO week (Monday to Sunday) or a calendar month, in
/// the calendar's time zone. `end` is the start of the next period, so a period is
/// `start ..< end`, and a week across a daylight saving change is 167 or 169 hours long.
struct RecapPeriod: Hashable, Sendable, Identifiable {
    enum Kind: String, Hashable, Sendable, CaseIterable {
        case week
        case month

        var component: Calendar.Component {
            switch self {
            case .week: .weekOfYear
            case .month: .month
            }
        }

        var noun: String {
            rawValue
        }
    }

    let kind: Kind
    let start: Date
    let end: Date
    /// Stable across launches and time zones: "week-2026-W46", "month-2026-11".
    let key: String

    var id: String {
        key
    }

    /// The calendar recaps use: Gregorian, weeks from Monday with ISO week numbering, in the
    /// device's time zone unless one is given (tests pin one).
    static func calendar(timeZone: TimeZone = .current) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        calendar.locale = .current
        return calendar
    }

    /// The week or month containing `date`.
    init?(_ kind: Kind, containing date: Date, calendar: Calendar) {
        guard let interval = calendar.dateInterval(of: kind.component, for: date) else { return nil }
        self.kind = kind
        start = interval.start
        end = interval.end
        switch kind {
        case .week:
            let parts = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: interval.start)
            key = String(format: "week-%04d-W%02d", parts.yearForWeekOfYear ?? 0, parts.weekOfYear ?? 0)
        case .month:
            let parts = calendar.dateComponents([.year, .month], from: interval.start)
            key = String(format: "month-%04d-%02d", parts.year ?? 0, parts.month ?? 0)
        }
    }

    func contains(_ date: Date) -> Bool {
        date >= start && date < end
    }

    func previous(calendar: Calendar) -> RecapPeriod? {
        calendar.date(byAdding: kind.component, value: -1, to: start)
            .flatMap { RecapPeriod(kind, containing: $0, calendar: calendar) }
    }

    func next(calendar: Calendar) -> RecapPeriod? {
        RecapPeriod(kind, containing: end, calendar: calendar)
    }

    /// Whether the period is over at `now`.
    func hasEnded(at now: Date) -> Bool {
        now >= end
    }

    /// Local midnights from the first day to the last.
    func days(calendar: Calendar) -> [Date] {
        var days: [Date] = []
        var day = start
        while day < end {
            days.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        return days
    }

    // MARK: Names

    /// "Nov 3 – 9", "Dec 29 – Jan 4", or with the year when it isn't `now`'s.
    func title(calendar: Calendar, now: Date = .now) -> String {
        switch kind {
        case .month:
            var style = Date.FormatStyle.dateTime.month(.wide)
            if calendar.component(.year, from: start) != calendar.component(.year, from: now) {
                style = style.year()
            }
            return Self.format(start, style, calendar: calendar)
        case .week:
            let last = calendar.date(byAdding: .day, value: -1, to: end) ?? start
            let sameMonth = calendar.component(.month, from: start) == calendar.component(.month, from: last)
            let yearShown = calendar.component(.year, from: last) != calendar.component(.year, from: now)
            let first = Self.format(start, .dateTime.month(.abbreviated).day(), calendar: calendar)
            var second = Self.format(
                last,
                sameMonth ? .dateTime.day() : .dateTime.month(.abbreviated).day(),
                calendar: calendar
            )
            if yearShown {
                second += ", \(calendar.component(.year, from: last))"
            }
            return "\(first) – \(second)"
        }
    }

    /// `date` in `style`, in the calendar's time zone and locale.
    static func format(_ date: Date, _ style: Date.FormatStyle, calendar: Calendar) -> String {
        var style = style
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        style.locale = calendar.locale ?? .current
        return date.formatted(style)
    }

    /// "This week", "Last month", or the title.
    func relativeTitle(calendar: Calendar, now: Date = .now) -> String {
        guard let current = RecapPeriod(kind, containing: now, calendar: calendar)
        else { return title(calendar: calendar) }
        if current == self {
            return "This \(kind.noun)"
        }
        if current.previous(calendar: calendar) == self {
            return "Last \(kind.noun)"
        }
        return title(calendar: calendar, now: now)
    }
}
