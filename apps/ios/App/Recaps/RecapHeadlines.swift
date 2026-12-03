import Foundation

/// A line that sums up something notable about a recap: "Your biggest week since March".
struct RecapHeadline: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable {
        case record, nightOwl, earlyBird, hooked, streak, finisher, explorer, weekend, change, summary
    }

    let kind: Kind
    let text: String
    let systemImage: String

    var id: Kind {
        kind
    }
}

/// Picks a recap's headlines by simple rules, most notable first, at most `limit`. Each rule
/// needs enough reading to mean something (`minimumChapters`), so a single chapter is never a
/// "night owl".
enum RecapHeadlines {
    static let limit = 3
    static let minimumChapters = 5
    /// A share of chapters this large (night, morning, weekend) makes a headline.
    static let habitShare = 0.4
    static let weekendShare = 0.7
    /// A change from the previous period this large, either way, makes a headline.
    static let bigChange = 0.5

    static func make(
        for recap: Recap,
        earlier: [(period: RecapPeriod, totals: RecapTotals)],
        calendar: Calendar,
        now: Date
    ) -> [RecapHeadline] {
        guard !recap.isEmpty else { return [] }
        let rules: [RecapHeadline?] = [
            record(recap, earlier: earlier, calendar: calendar, now: now),
            nightOwl(recap),
            earlyBird(recap),
            hooked(recap),
            streak(recap),
            finisher(recap),
            explorer(recap),
            weekend(recap),
            change(recap),
        ]
        let picked = Array(rules.compactMap(\.self).prefix(limit))
        return picked.isEmpty ? [summary(recap)] : picked
    }

    // MARK: Rules

    /// The most chapters in a while: "Your biggest week since March", or "yet" when no earlier
    /// period had as many. Needs a few earlier periods to compare with, and a record set at
    /// least a few periods back, so ordinary weeks don't all claim one.
    static func record(
        _ recap: Recap,
        earlier: [(period: RecapPeriod, totals: RecapTotals)],
        calendar: Calendar,
        now: Date
    ) -> RecapHeadline? {
        let noun = recap.period.kind.noun
        guard recap.totals.chapters >= minimumChapters, earlier.count >= 3 else { return nil }
        guard let bigger = earlier.first(where: { $0.totals.chapters >= recap.totals.chapters }) else {
            return RecapHeadline(kind: .record, text: "Your biggest \(noun) yet", systemImage: "trophy.fill")
        }
        let gap = calendar.dateComponents(
            [recap.period.kind.component],
            from: bigger.period.start,
            to: recap.period.start
        )
        let periodsBack = recap.period.kind == .week ? gap.weekOfYear ?? 0 : gap.month ?? 0
        guard periodsBack >= (recap.period.kind == .week ? 4 : 3) else { return nil }
        // Named by the month the bigger period started in, with its year when not this year's.
        var style = Date.FormatStyle.dateTime.month(.wide)
        if calendar.component(.year, from: bigger.period.start) != calendar.component(.year, from: now) {
            style = style.year()
        }
        let month = RecapPeriod.format(bigger.period.start, style, calendar: calendar)
        return RecapHeadline(
            kind: .record,
            text: "Your biggest \(noun) since \(month)",
            systemImage: "chart.line.uptrend.xyaxis"
        )
    }

    static func nightOwl(_ recap: Recap) -> RecapHeadline? {
        share(recap.afterMidnight, of: recap, atLeast: habitShare).map {
            RecapHeadline(kind: .nightOwl, text: "Night owl: \($0)% after midnight", systemImage: "moon.stars.fill")
        }
    }

    static func earlyBird(_ recap: Recap) -> RecapHeadline? {
        share(recap.beforeNine, of: recap, atLeast: habitShare).map {
            RecapHeadline(kind: .earlyBird, text: "Early bird: \($0)% before 9 AM", systemImage: "sunrise.fill")
        }
    }

    /// One series took at least half the reading, and at least ten chapters.
    static func hooked(_ recap: Recap) -> RecapHeadline? {
        guard let top = recap.topSeries.first, top.chapters >= 10,
              Double(top.chapters) / Double(recap.totals.chapters) >= 0.5 else { return nil }
        return RecapHeadline(
            kind: .hooked,
            text: "Hooked on \(top.title): \(top.chapters) chapters",
            systemImage: "bolt.heart.fill"
        )
    }

    /// Every day of a finished week, or a run of at least four days (seven in a month).
    static func streak(_ recap: Recap) -> RecapHeadline? {
        let days = recap.longestStreak
        if recap.period.kind == .week, days == 7 {
            return RecapHeadline(kind: .streak, text: "Seven for seven: you read every day", systemImage: "flame.fill")
        }
        guard days >= (recap.period.kind == .week ? 4 : 7) else { return nil }
        return RecapHeadline(kind: .streak, text: "\(days) days in a row", systemImage: "flame.fill")
    }

    static func finisher(_ recap: Recap) -> RecapHeadline? {
        guard let first = recap.finished.first else { return nil }
        if recap.finished.count > 1 {
            return RecapHeadline(
                kind: .finisher,
                text: "Caught up on \(recap.finished.count) series",
                systemImage: "checkmark.seal.fill"
            )
        }
        return RecapHeadline(
            kind: .finisher,
            text: first.completed ? "Finished \(first.title)" : "All caught up on \(first.title)",
            systemImage: "checkmark.seal.fill"
        )
    }

    static func explorer(_ recap: Recap) -> RecapHeadline? {
        guard recap.newSeries.count >= 3 else { return nil }
        return RecapHeadline(
            kind: .explorer,
            text: "Explorer: \(recap.newSeries.count) new series",
            systemImage: "safari.fill"
        )
    }

    /// Most reading on Saturday and Sunday; weeks only, as a month's weekends are a smaller share.
    static func weekend(_ recap: Recap) -> RecapHeadline? {
        guard recap.period.kind == .week else { return nil }
        return share(recap.weekend, of: recap, atLeast: weekendShare).map {
            RecapHeadline(kind: .weekend, text: "Weekend reader: \($0)% on Sat & Sun", systemImage: "sofa.fill")
        }
    }

    /// A big swing from the previous period. A period still in progress only reports going up:
    /// "down" would just mean it isn't over yet.
    static func change(_ recap: Recap) -> RecapHeadline? {
        guard let change = recap.chaptersChange, recap.totals.chapters >= minimumChapters
            || recap.previous.chapters >= minimumChapters else { return nil }
        let percent = Int((abs(change) * 100).rounded())
        let noun = recap.period.kind.noun
        if change >= bigChange {
            return RecapHeadline(kind: .change, text: "Up \(percent)% on last \(noun)", systemImage: "arrow.up.right")
        }
        if change <= -bigChange, !recap.isInProgress {
            return RecapHeadline(
                kind: .change,
                text: "A quieter \(noun): \(percent)% fewer chapters",
                systemImage: "leaf.fill"
            )
        }
        return nil
    }

    static func summary(_ recap: Recap) -> RecapHeadline {
        let chapters = AccessibilityText.count(recap.totals.chapters, "chapter")
        let series = AccessibilityText.count(recap.totals.series, "series", "series")
        return RecapHeadline(kind: .summary, text: "\(chapters) across \(series)", systemImage: "book.fill")
    }

    /// The percentage of the recap's chapters `count` is, when at least `atLeast` and there is
    /// enough reading.
    private static func share(_ count: Int, of recap: Recap, atLeast: Double) -> Int? {
        guard recap.totals.chapters >= minimumChapters else { return nil }
        let share = Double(count) / Double(recap.totals.chapters)
        return share >= atLeast ? Int((share * 100).rounded()) : nil
    }
}
