import Foundation
import MangaCore
import MangaData
import Observation
import SwiftUI

/// One queued series in today's plan, with where it is and where to read next.
struct PlanRow: Identifiable, Equatable {
    let key: SeriesKey
    let manga: MangaRecord
    var done: Int
    var target: Int
    /// The series' next unread chapter, for "Next in your plan".
    var nextChapterID: Int64?

    var id: SeriesKey {
        key
    }

    var finished: Bool {
        done >= target
    }
}

/// Today's reading plan and streak (`docs/reading-plan.md`): worked out from the Binge queue, the chapters finished
/// today and the days met. Read again whenever a chapter is finished or a screen showing it appears.
@MainActor
@Observable
final class HabitPlan {
    static let shared = HabitPlan()

    /// Today's rows in queue order; empty unless the goal is the queue's plan.
    private(set) var rows: [PlanRow] = []
    /// Series with nothing left to read, whose count has left the total.
    private(set) var skipped: [SeriesKey] = []
    /// Chapters of the plan read and wanted today (queue mode), or finished and the goal (number mode).
    private(set) var done = 0
    private(set) var target = 0
    private(set) var goalMet = false
    private(set) var streak = ReadingPlan.Streak(current: 0, longest: 0)
    /// The local day this was worked out for.
    private(set) var day = ""
    /// Series the reader chose to keep reading today, so the nudge leaves them alone.
    private(set) var keptReading: Set<SeriesKey> = []

    @ObservationIgnored private let settings: HabitSettings

    init(settings: HabitSettings = .shared) {
        self.settings = settings
    }

    var fraction: Double {
        target > 0 ? min(Double(done) / Double(target), 1) : 0
    }

    /// Whether `goalMet` was worked out for today (a day turned over since means it needs refreshing).
    func isFresh(now: Date = .now) -> Bool {
        day == ReadingPlan.localDay(at: now, calendar: .current)
    }

    func keepReading(_ series: SeriesKey) {
        keptReading.insert(series)
    }

    /// The first row after `series` still short of its count, wrapping round; never `series` itself.
    func nextRow(after series: SeriesKey) -> PlanRow? {
        guard let index = rows.firstIndex(where: { $0.key == series }) else {
            return rows.first { !$0.finished && $0.nextChapterID != nil }
        }
        let ordered = rows[(index + 1)...] + rows[..<index]
        return ordered.first { !$0.finished && $0.nextChapterID != nil }
    }

    func row(for series: SeriesKey) -> PlanRow? {
        rows.first { $0.key == series }
    }

    func refresh(app: AppModel, now: Date = .now) async {
        let calendar = Calendar.current
        let today = ReadingPlan.localDay(at: now, calendar: calendar)
        guard settings.goalEnabled else {
            rows = []
            skipped = []
            done = 0
            target = 0
            goalMet = false
            streak = ReadingPlan.Streak(current: 0, longest: 0)
            day = today
            return
        }
        if day != today {
            keptReading = []
        }
        let summary = HabitStore.shared.summary(now: now)
        if settings.queueMode {
            await refreshPlan(app: app, now: now, calendar: calendar)
        } else {
            rows = []
            skipped = []
            done = summary.today
            target = summary.goal ?? 0
            goalMet = summary.goalMet
        }
        if goalMet {
            settings.addMetDay(today)
        }
        var met = Set(settings.metDays)
        if !settings.queueMode, let goal = summary.goal {
            // Number mode counts every day whose chapters reached the goal, as it always has.
            for (start, count) in summary.perDay where count >= goal {
                met.insert(ReadingPlan.localDay(at: start, calendar: calendar))
            }
        }
        streak = ReadingPlan.streak(
            now: Millis(now.timeIntervalSince1970 * 1000),
            timeZone: calendar.timeZone.identifier,
            metDays: Array(met)
        )
        day = today
    }

    private func refreshPlan(app: AppModel, now: Date, calendar: Calendar) async {
        let store = PersonalStore.shared
        var entries: [ReadingPlan.QueueEntry] = []
        var found: [SeriesKey: (MangaRecord, ChapterRecord?)] = [:]
        for key in store.queue {
            guard let count = store.dailyCount(key) else { continue }
            var left = 0
            if let source = key.source, let url = key.url,
               let manga = try? await app.database.manga(url: url, source: source), let id = manga.id,
               let stored = try? await app.database.chapters(mangaID: id) {
                let visible = ScanlatorFilter.visible(stored, manga: manga)
                left = visible.filter { !$0.read }.count
                found[key] = (manga, UpNextLogic.nextChapter(in: visible))
            }
            entries.append(.init(series: key.rawValue, dailyCount: count, left: left))
        }
        let range = ReadingDay.range(of: now, calendar: calendar)
        let finishes = await (try? app.database.planFinishes(from: range.start, to: range.end)) ?? []
        let progress = ReadingPlan.planProgress(
            queue: entries,
            finishedToday: finishes.map {
                .init(series: SeriesKey(source: $0.source, url: $0.mangaURL).rawValue, chapter: $0.chapterURL)
            }
        )
        rows = progress.rows.compactMap { row in
            let key = SeriesKey(rawValue: row.series)
            guard let (manga, next) = found[key] else { return nil }
            return PlanRow(key: key, manga: manga, done: row.done, target: row.target, nextChapterID: next?.id)
        }
        skipped = progress.skipped.map { SeriesKey(rawValue: $0) }
        done = progress.done
        target = progress.target
        goalMet = progress.met
    }
}

extension HabitPlan {
    /// "14 / 24 today" or "4 / 11".
    var todayText: String {
        "\(done) / \(target)"
    }

    var streakText: String {
        streak.current == 1 ? "1 day" : "\(streak.current) days"
    }

    var bestText: String {
        streak.longest == 1 ? "1 day" : "\(streak.longest) days"
    }
}
