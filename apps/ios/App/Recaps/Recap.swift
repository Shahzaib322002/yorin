import Foundation
import MangaData

/// Chapters, time and series read in one period.
struct RecapTotals: Equatable, Sendable {
    var chapters = 0
    var time: Millis = 0
    var series = 0

    var isEmpty: Bool {
        chapters == 0
    }
}

/// One period's reading recap, worked out from the history by `RecapLibrary`. History keeps one
/// entry per chapter (its last read and total time read), so a chapter counts in the period it
/// was last read in.
struct Recap: Equatable, Sendable {
    struct Day: Identifiable, Equatable, Sendable {
        let date: Date
        var chapters: Int
        var time: Millis

        var id: Date {
            date
        }
    }

    /// Parts of the day, by the hour a chapter was read.
    enum TimeOfDay: Int, CaseIterable, Identifiable, Sendable {
        case morning, afternoon, evening, night

        var id: Int {
            rawValue
        }

        init(hour: Int) {
            switch hour {
            case 5 ..< 12: self = .morning
            case 12 ..< 17: self = .afternoon
            case 17 ..< 22: self = .evening
            default: self = .night
            }
        }

        var name: String {
            switch self {
            case .morning: "Morning"
            case .afternoon: "Afternoon"
            case .evening: "Evening"
            case .night: "Night"
            }
        }

        var systemImage: String {
            switch self {
            case .morning: "sunrise.fill"
            case .afternoon: "sun.max.fill"
            case .evening: "sunset.fill"
            case .night: "moon.stars.fill"
            }
        }
    }

    struct Slot: Identifiable, Equatable, Sendable {
        let part: TimeOfDay
        let chapters: Int

        var id: Int {
            part.rawValue
        }
    }

    struct Finished: Identifiable, Equatable, Sendable {
        let mangaID: Int64
        let title: String
        /// The series is over (completed or publishing finished), not just caught up.
        let completed: Bool

        var id: Int64 {
            mangaID
        }
    }

    let period: RecapPeriod
    var totals = RecapTotals()
    var previous = RecapTotals()
    /// Most chapters first; at most five.
    var topSeries: [ReadingInsights.Series] = []
    /// Series first read this period, most chapters first.
    var newSeries: [ReadingInsights.Series] = []
    var finished: [Finished] = []
    /// Most read first; at most five.
    var genres: [ReadingInsights.Genre] = []
    var genresByTime = false
    /// Every day of the period, first to last.
    var days: [Day] = []
    var longestStreak = 0
    var slots: [Slot] = []
    /// Chapters read between midnight and 5 AM.
    var afterMidnight = 0
    /// Chapters read between 5 and 9 AM.
    var beforeNine = 0
    /// Chapters read on Saturdays and Sundays.
    var weekend = 0
    var isInProgress = false
    /// The series this recap mentions, for covers and links.
    var manga: [Int64: MangaRecord] = [:]
    /// Most notable first; the first is the recap's headline.
    var headlines: [RecapHeadline] = []

    var isEmpty: Bool {
        totals.isEmpty
    }

    /// The day with the most chapters; the earlier on a tie.
    var busiestDay: Day? {
        days.filter { $0.chapters > 0 }.max { lhs, rhs in
            lhs.chapters != rhs.chapters ? lhs.chapters < rhs.chapters : lhs.date > rhs.date
        }
    }

    var busiestSlot: Slot? {
        slots.filter { $0.chapters > 0 }.max { $0.chapters < $1.chapters }
    }

    /// The change from the previous period as a fraction (0.25 is 25% more); nil when the
    /// previous period had none.
    static func change(_ current: Int, _ previous: Int) -> Double? {
        previous > 0 ? Double(current - previous) / Double(previous) : nil
    }

    static func change(_ current: Millis, _ previous: Millis) -> Double? {
        previous > 0 ? Double(current - previous) / Double(previous) : nil
    }

    var chaptersChange: Double? {
        Self.change(totals.chapters, previous.chapters)
    }

    var timeChange: Double? {
        // Under a minute either side is noise from history without reading time.
        totals.time >= 60000 ? Self.change(totals.time, previous.time) : nil
    }

    var seriesChange: Double? {
        Self.change(totals.series, previous.series)
    }

    /// A change as a badge shows it: a period still in progress isn't marked down for not
    /// being over yet, so only a rise shows until it ends.
    func badge(_ change: Double?) -> Double? {
        guard let change, !isInProgress || change > 0 else { return nil }
        return change
    }

    /// The longest run of consecutive days with reading among `days`.
    static func longestStreak(_ days: [Day]) -> Int {
        var best = 0
        var run = 0
        for day in days {
            run = day.chapters > 0 ? run + 1 : 0
            best = max(best, run)
        }
        return best
    }
}

/// The whole reading history, indexed for recaps: totals of every week and month with
/// reading, and each series' first and last read. Pure and `Sendable`; built off the main thread.
struct RecapLibrary: Sendable {
    let entries: [ReadingSessionEntry]
    let series: [Int64: RecapSeriesInfo]
    let calendar: Calendar
    private(set) var firstRead: [Int64: Millis] = [:]
    private(set) var lastRead: [Int64: Millis] = [:]
    private var totals: [RecapPeriod.Kind: [Date: RecapTotals]] = [:]

    init(entries: [ReadingSessionEntry], series: [Int64: RecapSeriesInfo], calendar: Calendar) {
        self.entries = entries.filter { $0.lastRead > 0 }.sorted { $0.lastRead < $1.lastRead }
        self.series = series
        self.calendar = calendar
        var seriesPerPeriod: [RecapPeriod.Kind: [Date: Set<Int64>]] = [:]
        for entry in self.entries {
            firstRead[entry.mangaID] = min(firstRead[entry.mangaID] ?? .max, entry.lastRead)
            lastRead[entry.mangaID] = max(lastRead[entry.mangaID] ?? 0, entry.lastRead)
            let date = ReadingInsights.date(entry.lastRead)
            for kind in RecapPeriod.Kind.allCases {
                guard let start = calendar.dateInterval(of: kind.component, for: date)?.start else { continue }
                var total = totals[kind, default: [:]][start] ?? RecapTotals()
                total.chapters += 1
                total.time += max(entry.timeRead, 0)
                totals[kind, default: [:]][start] = total
                seriesPerPeriod[kind, default: [:]][start, default: []].insert(entry.mangaID)
            }
        }
        for (kind, periods) in seriesPerPeriod {
            for (start, ids) in periods {
                totals[kind]?[start]?.series = ids.count
            }
        }
    }

    var isEmpty: Bool {
        entries.isEmpty
    }

    /// The periods of `kind` with reading, newest first.
    func periods(_ kind: RecapPeriod.Kind) -> [RecapPeriod] {
        (totals[kind] ?? [:]).keys.sorted(by: >).compactMap { RecapPeriod(kind, containing: $0, calendar: calendar) }
    }

    func totals(for period: RecapPeriod) -> RecapTotals {
        totals[period.kind]?[period.start] ?? RecapTotals()
    }

    /// The recap of `period`, as of `now` (an unfinished period is "in progress").
    func recap(for period: RecapPeriod, now: Date) -> Recap {
        let inPeriod = entries.filter { period.contains(ReadingInsights.date($0.lastRead)) }
        var recap = Recap(period: period)
        recap.isInProgress = !period.hasEnded(at: now)
        recap.totals = totals(for: period)
        recap.previous = period.previous(calendar: calendar).map(totals(for:)) ?? RecapTotals()
        recap.topSeries = ReadingInsights.topSeries(inPeriod, limit: 5)
        let started = Set(firstRead.filter { period.contains(ReadingInsights.date($0.value)) }.keys)
        recap.newSeries = ReadingInsights.topSeries(inPeriod.filter { started.contains($0.mangaID) }, limit: .max)
        recap.finished = finished(in: period)
        (recap.genres, recap.genresByTime) = ReadingInsights.genres(inPeriod, limit: 5)
        recap.days = days(of: period, entries: inPeriod)
        recap.longestStreak = Recap.longestStreak(recap.days)
        var slots = [Int](repeating: 0, count: Recap.TimeOfDay.allCases.count)
        for entry in inPeriod {
            let date = ReadingInsights.date(entry.lastRead)
            let hour = calendar.component(.hour, from: date)
            slots[Recap.TimeOfDay(hour: hour).rawValue] += 1
            if hour < 5 {
                recap.afterMidnight += 1
            } else if hour < 9 {
                recap.beforeNine += 1
            }
            // Saturday and Sunday, whatever the region calls the weekend.
            if [1, 7].contains(calendar.component(.weekday, from: date)) {
                recap.weekend += 1
            }
        }
        recap.slots = Recap.TimeOfDay.allCases.map { Recap.Slot(part: $0, chapters: slots[$0.rawValue]) }
        let mentioned = Set(recap.topSeries.map(\.mangaID) + recap.newSeries.map(\.mangaID) + recap.finished
            .map(\.mangaID))
        for id in mentioned {
            recap.manga[id] = series[id]?.manga
        }
        recap.headlines = RecapHeadlines.make(for: recap, earlier: earlier(than: period), calendar: calendar, now: now)
        return recap
    }

    /// Series caught up on whose last chapter read falls in the period. History doesn't say
    /// when a series was caught up, so a series counts where its latest read is.
    private func finished(in period: RecapPeriod) -> [Recap.Finished] {
        lastRead.filter { period.contains(ReadingInsights.date($0.value)) }.compactMap { id, _ in
            guard let info = series[id], info.isCaughtUp else { return nil }
            // J2K's statuses: 2 completed, 4 publishing finished.
            return Recap.Finished(mangaID: id, title: info.manga.title, completed: [2, 4].contains(info.manga.status))
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func days(of period: RecapPeriod, entries: [ReadingSessionEntry]) -> [Recap.Day] {
        var perDay: [Date: Recap.Day] = [:]
        for entry in entries {
            let day = calendar.startOfDay(for: ReadingInsights.date(entry.lastRead))
            var total = perDay[day] ?? Recap.Day(date: day, chapters: 0, time: 0)
            total.chapters += 1
            total.time += max(entry.timeRead, 0)
            perDay[day] = total
        }
        return period.days(calendar: calendar).map { perDay[$0] ?? Recap.Day(date: $0, chapters: 0, time: 0) }
    }

    /// Earlier periods of the same kind with reading, newest first.
    private func earlier(than period: RecapPeriod) -> [(period: RecapPeriod, totals: RecapTotals)] {
        periods(period.kind).filter { $0.start < period.start }.map { ($0, totals(for: $0)) }
    }
}
