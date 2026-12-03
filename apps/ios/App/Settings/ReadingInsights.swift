import Foundation
import MangaData

/// The stats page's reading insights, worked out from the reading history: favourite genres,
/// when you read (hour of day, day of week), the longest binge, chapters per week, the most-read
/// series and the average session. History keeps one entry per chapter (its last read and the
/// total time spent on it), so a session is a run of chapters with gaps under `bingeGap`.
/// Pure and `Sendable`, so the stats page works it out off the main thread.
struct ReadingInsights: Equatable, Sendable {
    struct Genre: Identifiable, Equatable, Sendable {
        let name: String
        var chapters: Int
        var time: Millis

        var id: String {
            name
        }
    }

    struct Bucket: Identifiable, Equatable, Sendable {
        /// Hour 0…23, or weekday 1…7 (Sunday is 1, as `Calendar`).
        let value: Int
        let chapters: Int

        var id: Int {
            value
        }
    }

    struct Week: Identifiable, Equatable, Sendable {
        let start: Date
        let chapters: Int

        var id: Date {
            start
        }
    }

    struct Series: Identifiable, Equatable, Sendable {
        let mangaID: Int64
        let title: String
        var chapters: Int
        var time: Millis

        var id: Int64 {
            mangaID
        }
    }

    struct Session: Equatable, Sendable {
        let start: Date
        let end: Date
        let chapters: Int

        var duration: TimeInterval {
            end.timeIntervalSince(start)
        }
    }

    /// Chapters closer together than this belong to one session.
    static let bingeGap: TimeInterval = 30 * 60
    static let weeksShown = 12

    /// Most read first; at most six.
    var genres: [Genre] = []
    /// Whether `genres` is ranked by time read, or by chapters when no time was recorded.
    var genresByTime = false
    /// 24 buckets, midnight first.
    var hours: [Bucket] = []
    /// 7 buckets, starting on the calendar's first weekday.
    var weekdays: [Bucket] = []
    /// The last `weeksShown` weeks, oldest first, this week last.
    var weeks: [Week] = []
    /// Most chapters first; at most five.
    var topSeries: [Series] = []
    var longestBinge: Session?
    /// The mean length of sessions that lasted any time at all.
    var averageSession: TimeInterval?
    var sessionCount = 0
    var chapterCount = 0

    var isEmpty: Bool {
        chapterCount == 0
    }

    init() {}

    init(entries: [ReadingSessionEntry], now: Date, calendar: Calendar) {
        let entries = entries.filter { $0.lastRead > 0 }
        chapterCount = entries.count
        guard !entries.isEmpty else { return }
        (genres, genresByTime) = Self.genres(entries)
        hours = Self.hours(entries, calendar: calendar)
        weekdays = Self.weekdays(entries, calendar: calendar)
        weeks = Self.weeks(entries, now: now, calendar: calendar)
        topSeries = Self.topSeries(entries)
        let sessions = Self.sessions(entries)
        sessionCount = sessions.count
        longestBinge = Self.longest(sessions)
        let timed = sessions.filter { $0.duration > 0 }
        averageSession = timed.isEmpty ? nil : timed.map(\.duration).reduce(0, +) / Double(timed.count)
    }

    // MARK: Pieces

    static func date(_ millis: Millis) -> Date {
        Date(timeIntervalSince1970: Double(millis) / 1000)
    }

    /// Genres by time read, or by chapters when no entry has a time (history from before reading
    /// time was recorded, or restored from a backup without it). Names match ignoring case; ties
    /// go to more chapters, then the name.
    static func genres(_ entries: [ReadingSessionEntry], limit: Int = 6) -> (genres: [Genre], byTime: Bool) {
        var totals: [String: Genre] = [:]
        for entry in entries {
            let names = (entry.genre ?? "").split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            for name in Set(names) {
                let key = name.lowercased()
                var genre = totals[key] ?? Genre(name: name, chapters: 0, time: 0)
                genre.chapters += 1
                genre.time += max(entry.timeRead, 0)
                totals[key] = genre
            }
        }
        let byTime = totals.values.contains { $0.time > 0 }
        let ranked = totals.values.sorted { lhs, rhs in
            if byTime, lhs.time != rhs.time {
                return lhs.time > rhs.time
            }
            if lhs.chapters != rhs.chapters {
                return lhs.chapters > rhs.chapters
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return (Array(ranked.prefix(limit)), byTime)
    }

    /// Chapters finished in each hour of the day.
    static func hours(_ entries: [ReadingSessionEntry], calendar: Calendar) -> [Bucket] {
        var counts = [Int](repeating: 0, count: 24)
        for entry in entries {
            let hour = calendar.component(.hour, from: date(entry.lastRead))
            counts[hour] += 1
        }
        return counts.enumerated().map { Bucket(value: $0.offset, chapters: $0.element) }
    }

    /// Chapters finished on each day of the week, from the calendar's first weekday.
    static func weekdays(_ entries: [ReadingSessionEntry], calendar: Calendar) -> [Bucket] {
        var counts = [Int](repeating: 0, count: 7)
        for entry in entries {
            counts[calendar.component(.weekday, from: date(entry.lastRead)) - 1] += 1
        }
        return (0 ..< 7).map { offset in
            let weekday = (calendar.firstWeekday - 1 + offset) % 7 + 1
            return Bucket(value: weekday, chapters: counts[weekday - 1])
        }
    }

    /// Chapters per calendar week for the last `weeksShown` weeks, empty weeks included.
    static func weeks(_ entries: [ReadingSessionEntry], now: Date, calendar: Calendar) -> [Week] {
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        var counts: [Date: Int] = [:]
        for entry in entries {
            if let start = calendar.dateInterval(of: .weekOfYear, for: date(entry.lastRead))?.start {
                counts[start, default: 0] += 1
            }
        }
        return (0 ..< weeksShown).reversed().compactMap { back in
            calendar.date(byAdding: .weekOfYear, value: -back, to: thisWeek).map {
                Week(start: $0, chapters: counts[$0] ?? 0)
            }
        }
    }

    static func topSeries(_ entries: [ReadingSessionEntry], limit: Int = 5) -> [Series] {
        var totals: [Int64: Series] = [:]
        for entry in entries {
            var series = totals[entry.mangaID]
                ?? Series(mangaID: entry.mangaID, title: entry.title, chapters: 0, time: 0)
            series.chapters += 1
            series.time += max(entry.timeRead, 0)
            totals[entry.mangaID] = series
        }
        return Array(totals.values.sorted { lhs, rhs in
            if lhs.chapters != rhs.chapters {
                return lhs.chapters > rhs.chapters
            }
            if lhs.time != rhs.time {
                return lhs.time > rhs.time
            }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }.prefix(limit))
    }

    /// Runs of chapters, each starting when its reading started (last read less the time read),
    /// joined while the gap after the previous one ends is under `gap`. Oldest first.
    static func sessions(_ entries: [ReadingSessionEntry], gap: TimeInterval = bingeGap) -> [Session] {
        let spans = entries
            .map { (start: date($0.lastRead - max($0.timeRead, 0)), end: date($0.lastRead)) }
            .sorted { $0.start < $1.start }
        var sessions: [Session] = []
        for span in spans {
            if let open = sessions.last, span.start.timeIntervalSince(open.end) < gap {
                sessions[sessions.count - 1] = Session(
                    start: open.start,
                    end: max(open.end, span.end),
                    chapters: open.chapters + 1
                )
            } else {
                sessions.append(Session(start: span.start, end: span.end, chapters: 1))
            }
        }
        return sessions
    }

    /// The session with the most chapters; the longer one on a tie, then the latest.
    static func longest(_ sessions: [Session]) -> Session? {
        sessions.max { lhs, rhs in
            if lhs.chapters != rhs.chapters {
                return lhs.chapters < rhs.chapters
            }
            if lhs.duration != rhs.duration {
                return lhs.duration < rhs.duration
            }
            return lhs.start < rhs.start
        }
    }

    // MARK: Summaries

    var busiestHour: Bucket? {
        // The earlier hour on a tie.
        hours.filter { $0.chapters > 0 }.max { lhs, rhs in
            lhs.chapters != rhs.chapters ? lhs.chapters < rhs.chapters : lhs.value > rhs.value
        }
    }

    var busiestWeekday: Bucket? {
        weekdays.filter { $0.chapters > 0 }.max { $0.chapters < $1.chapters }
    }

    /// The last four weeks' average against the four before, as a fraction (0.25 is 25% more);
    /// nil without reading in the earlier four.
    var weeklyTrend: Double? {
        guard weeks.count >= 8 else { return nil }
        let recent = weeks.suffix(4).map(\.chapters).reduce(0, +)
        let before = weeks.dropLast(4).suffix(4).map(\.chapters).reduce(0, +)
        guard before > 0 else { return nil }
        return Double(recent - before) / Double(before)
    }
}
