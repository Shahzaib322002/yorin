import Foundation

/// A title for this month and who holds it (nobody on a tie or when no one qualifies).
struct LeagueTitle: Equatable, Identifiable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case champion, streak, bingeLord, nightOwl, earlyBird, marathoner, speedReader, explorer, genreKing

        var emoji: String {
            switch self {
            case .champion: "👑"
            case .streak: "🔥"
            case .bingeLord: "📚"
            case .nightOwl: "🦉"
            case .earlyBird: "🌅"
            case .marathoner: "⏱️"
            case .speedReader: "⚡"
            case .explorer: "🧭"
            case .genreKing: "🎭"
            }
        }

        var name: String {
            switch self {
            case .champion: "League Champion"
            case .streak: "Streak Master"
            case .bingeLord: "Binge Lord"
            case .nightOwl: "Night Owl"
            case .earlyBird: "Early Bird"
            case .marathoner: "Marathoner"
            case .speedReader: "Speed Reader"
            case .explorer: "Explorer"
            case .genreKing: "Genre King"
            }
        }

        var rule: String {
            switch self {
            case .champion: "1st on this month's board"
            case .streak: "Longest current streak (3+ days)"
            case .bingeLord: "Most chapters in one day this month"
            case .nightOwl: "Most chapters read 00:00–04:59"
            case .earlyBird: "Most chapters read 05:00–08:59"
            case .marathoner: "Most reading time this month"
            case .speedReader: "Fastest per chapter (20+ timed chapters)"
            case .explorer: "Most different series this month"
            case .genreKing: "Most chapters in this genre (5+)"
            }
        }
    }

    var kind: Kind
    var genre: String?
    var holder: String?
    /// The holder's number, for the card ("12 chapters", "4 days").
    var detail: String?

    var id: String {
        kind.rawValue + (genre.map { ":" + $0 } ?? "")
    }

    /// As stored in a profile's `title` and shown under names: "🎭 Genre King · Action".
    var label: String {
        "\(kind.emoji) \(name)"
    }

    var name: String {
        genre.map { "\(kind.name) · \($0)" } ?? kind.name
    }
}

/// The current month's titles (backend/README.md, "Titles"), from the month's board, daily
/// rows, hour rows and everyone's current streak.
enum LeagueTitles {
    static let speedReaderMinimum = 20
    static let genreKingMinimum = 5

    static func titles(
        monthBoard: [BoardEntry],
        monthDaily: [DailyRow],
        monthHours: [HourRow],
        streaks: [String: Int]
    ) -> [LeagueTitle] {
        let readers = monthBoard.filter { $0.chapters > 0 }
        let active = Set(readers.map(\.userID))
        func onlyActive<Value>(_ values: [String: Value]) -> [String: Value] {
            values.filter { active.contains($0.key) }
        }
        var titles: [LeagueTitle] = []

        titles.append(LeagueTitle(kind: .champion, holder: champion(readers), detail: nil))

        let streakHolder = LeagueMath.uniqueMax(onlyActive(streaks), minimum: 3)
        titles.append(LeagueTitle(
            kind: .streak,
            holder: streakHolder,
            detail: streakHolder.flatMap { streaks[$0] }.map { "\($0) days" }
        ))

        let best = onlyActive(LeagueMath.bestDays(monthDaily))
        titles.append(maxTitle(.bingeLord, best, unit: "in a day"))

        let night = hourCounts(monthHours, 0 ... 4)
        titles.append(maxTitle(.nightOwl, onlyActive(night), unit: "at night"))
        let morning = hourCounts(monthHours, 5 ... 8)
        titles.append(maxTitle(.earlyBird, onlyActive(morning), unit: "early"))

        let time = Dictionary(uniqueKeysWithValues: readers.map { ($0.userID, $0.seconds) })
        let marathoner = LeagueMath.uniqueMax(time, minimum: 1)
        titles.append(LeagueTitle(
            kind: .marathoner,
            holder: marathoner,
            detail: marathoner.flatMap { time[$0] }.map { LeagueFormat.duration(seconds: $0) }
        ))

        // Timed players only: a reader whose chapters carry no time has no pace.
        let paces = Dictionary(uniqueKeysWithValues: readers
            .filter { $0.chapters >= speedReaderMinimum && $0.seconds > 0 }
            .map { ($0.userID, Double($0.seconds) / Double($0.chapters)) })
        let speedy = LeagueMath.uniqueMin(paces)
        titles.append(LeagueTitle(
            kind: .speedReader,
            holder: speedy,
            detail: speedy.flatMap { paces[$0] }.map { "\(LeagueFormat.duration(seconds: Int($0))) / ch" }
        ))

        let series = Dictionary(uniqueKeysWithValues: readers.map { ($0.userID, $0.series) })
        titles.append(maxTitle(.explorer, series, unit: "series", plain: true))

        for genre in topGenres(monthBoard, limit: 3) {
            let counts = Dictionary(uniqueKeysWithValues: readers.map { ($0.userID, $0.genres[genre] ?? 0) })
            let holder = LeagueMath.uniqueMax(counts, minimum: genreKingMinimum)
            titles.append(LeagueTitle(
                kind: .genreKing,
                genre: genre,
                holder: holder,
                detail: holder.flatMap { counts[$0] }.map { $0 == 1 ? "1 chapter" : "\($0) chapters" }
            ))
        }
        return titles
    }

    /// 1st on the board with at least a chapter, unless tied with 2nd.
    static func champion(_ readers: [BoardEntry]) -> String? {
        let ranked = LeagueMath.ranked(readers)
        guard let first = ranked.first else { return nil }
        if ranked.count > 1 {
            let second = ranked[1]
            let lead = LeagueScore(chapters: first.chapters, seconds: first.seconds)
            guard lead.beats(LeagueScore(chapters: second.chapters, seconds: second.seconds)) else { return nil }
        }
        return first.userID
    }

    /// The league's genres with the most chapters (all members together), ties by name.
    static func topGenres(_ board: [BoardEntry], limit: Int) -> [String] {
        var totals: [String: Int] = [:]
        for entry in board {
            for (genre, count) in entry.genres {
                totals[genre, default: 0] += count
            }
        }
        return Array(totals.filter { $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map(\.key)
            .prefix(limit))
    }

    static func hourCounts(_ hours: [HourRow], _ range: ClosedRange<Int>) -> [String: Int] {
        hours.filter { range.contains($0.hour) }
            .reduce(into: [:]) { $0[$1.userID, default: 0] += $1.chapters }
    }

    private static func maxTitle(
        _ kind: LeagueTitle.Kind,
        _ values: [String: Int],
        unit: String,
        plain: Bool = false
    ) -> LeagueTitle {
        let holder = LeagueMath.uniqueMax(values, minimum: 1)
        let detail = holder.flatMap { values[$0] }.map { count in
            plain ? "\(count) \(unit)" : (count == 1 ? "1 chapter \(unit)" : "\(count) chapters \(unit)")
        }
        return LeagueTitle(kind: kind, holder: holder, detail: detail)
    }
}

/// Numbers as the league shows them.
enum LeagueFormat {
    static func duration(seconds: Int) -> String {
        guard seconds >= 60 else { return seconds > 0 ? "\(seconds)s" : "0m" }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter.string(from: Double(seconds)) ?? "0m"
    }

    static func chapters(_ count: Int) -> String {
        count == 1 ? "1 chapter" : "\(count) chapters"
    }
}
