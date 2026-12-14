import Foundation

/// The pure logic of the Reading plan (`contracts/fixtures/reading-plan/README.md`): a daily goal built from the
/// Binge queue, the goal streak and the optional reading lock. Times are milliseconds since the epoch; days are
/// local dates (`YYYY-MM-DD`).
public enum ReadingPlan {
    public static let dayMillis: Int64 = 86_400_000
    public static let countRange = 1 ... 20

    /// A stored count as the plan reads it: nil (absent, null or below 1) is not in today's plan; above 20 is 20.
    public static func dailyCount(_ raw: Int?) -> Int? {
        guard let raw, raw >= 1 else { return nil }
        return min(raw, countRange.upperBound)
    }

    public struct QueueEntry: Equatable, Sendable {
        public var series: String
        public var dailyCount: Int?
        /// Chapters unread right now.
        public var left: Int

        public init(series: String, dailyCount: Int?, left: Int) {
            self.series = series
            self.dailyCount = dailyCount
            self.left = left
        }
    }

    public struct Finished: Equatable, Sendable {
        public var series: String
        public var chapter: String

        public init(series: String, chapter: String) {
            self.series = series
            self.chapter = chapter
        }
    }

    public struct Row: Equatable, Sendable {
        public var series: String
        public var done: Int
        public var target: Int
    }

    public struct Progress: Equatable, Sendable {
        public var rows: [Row]
        public var skipped: [String]
        public var done: Int
        public var target: Int
        public var met: Bool
    }

    public static func planProgress(queue: [QueueEntry], finishedToday: [Finished]) -> Progress {
        var chapters: [String: Set<String>] = [:]
        for item in finishedToday {
            chapters[item.series, default: []].insert(item.chapter)
        }
        var rows: [Row] = []
        var skipped: [String] = []
        for entry in queue {
            guard let count = dailyCount(entry.dailyCount) else { continue }
            let read = chapters[entry.series]?.count ?? 0
            let target = min(count, read + max(entry.left, 0))
            if target == 0 {
                skipped.append(entry.series)
                continue
            }
            rows.append(Row(series: entry.series, done: min(read, target), target: target))
        }
        let done = rows.reduce(0) { $0 + $1.done }
        let target = rows.reduce(0) { $0 + $1.target }
        return Progress(
            rows: rows,
            skipped: skipped,
            done: done,
            target: target,
            met: target > 0 && rows.allSatisfy { $0.done == $0.target }
        )
    }

    // MARK: Days

    private static func calendar(_ timeZone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone) ?? .current
        return calendar
    }

    private static func date(_ millis: Int64) -> Date {
        Date(timeIntervalSince1970: Double(millis) / 1000)
    }

    /// The local date of an instant.
    public static func localDay(at: Int64, timeZone: String) -> String {
        localDay(at: date(at), calendar: calendar(timeZone))
    }

    public static func localDay(at: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: at)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Days as a count since 1970-01-01 (civil calendar), so runs are plain arithmetic.
    private static func ordinal(_ day: String) -> Int? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, day.count == 10 else { return nil }
        var year = parts[0]
        let month = parts[1], dom = parts[2]
        guard (1 ... 12).contains(month), (1 ... 31).contains(dom) else { return nil }
        year -= month <= 2 ? 1 : 0
        let era = (year >= 0 ? year : year - 399) / 400
        let yoe = year - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + dom - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    public struct Streak: Equatable, Sendable {
        public var current: Int
        public var longest: Int

        public init(current: Int, longest: Int) {
            self.current = current
            self.longest = longest
        }
    }

    public static func streak(now: Int64, timeZone: String, metDays: [String]) -> Streak {
        let today = ordinal(localDay(at: now, timeZone: timeZone)) ?? 0
        let days = Set(metDays.compactMap(ordinal).filter { $0 <= today }).sorted()
        var longest = 0
        var run = 0
        var previous: Int?
        for day in days {
            run = previous == day - 1 ? run + 1 : 1
            longest = max(longest, run)
            previous = day
        }
        let set = Set(days)
        var cursor = set.contains(today) ? today : today - 1
        var current = 0
        while set.contains(cursor) {
            current += 1
            cursor -= 1
        }
        return Streak(current: current, longest: longest)
    }

    // MARK: Lock

    public enum LockState: String, Sendable {
        case open, locked, unlocked
    }

    public static func lockState(
        now: Int64,
        lockOn: Bool,
        goalMet: Bool,
        unlockedUntil: Int64?,
        inChapter: Bool
    ) -> LockState {
        guard lockOn, goalMet else { return .open }
        if let unlockedUntil, now < unlockedUntil {
            return .unlocked
        }
        return inChapter ? .open : .locked
    }

    /// The start of the next local day.
    public static func unlockUntil(now: Int64, timeZone: String) -> Int64 {
        unlockUntil(now: date(now), calendar: calendar(timeZone))
    }

    public static func unlockUntil(now: Date, calendar: Calendar) -> Int64 {
        let start = calendar.startOfDay(for: now)
        let next = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
        // `byAdding` lands on the next date's first instant; guard a skipped midnight.
        let first = calendar.startOfDay(for: next)
        return Int64((first.timeIntervalSince1970 * 1000).rounded())
    }

    // MARK: PIN

    public struct PinReset: Equatable, Sendable {
        public var readyAt: Int64
        public var ready: Bool
        public var remainingMs: Int64
    }

    public static func pinReset(requestedAt: Int64, now: Int64) -> PinReset {
        let readyAt = requestedAt + dayMillis
        return PinReset(
            readyAt: readyAt,
            ready: now >= readyAt,
            remainingMs: min(max(readyAt - now, 0), dayMillis)
        )
    }

    /// 4 to 6 ASCII digits.
    public static func pinValid(_ pin: String) -> Bool {
        (4 ... 6).contains(pin.utf8.count) && pin.utf8.allSatisfy { (48 ... 57).contains($0) }
    }
}
