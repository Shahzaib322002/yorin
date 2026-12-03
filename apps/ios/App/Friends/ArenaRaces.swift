import Foundation

/// You and another player in the same series (README v6 §4).
struct SeriesRace: Equatable, Sendable, Identifiable {
    var seriesKey: String
    var title: String
    var coverURL: String?
    var rival: String
    var mine: Double
    var theirs: Double
    var myLastRead: Date
    var theirLastRead: Date

    var id: String {
        "\(seriesKey)|\(rival)"
    }

    /// |mine − theirs|.
    var gap: Double {
        abs(mine - theirs)
    }

    var youLead: Bool {
        mine > theirs
    }

    var tied: Bool {
        mine == theirs
    }

    var lastActivity: Date {
        max(myLastRead, theirLastRead)
    }

    /// "🏁 You're 3 chapters ahead in Solo Leveling" / "🏁 Riku is 1 chapter ahead in …" /
    /// "🏁 Neck and neck in Solo Leveling at Ch. 40".
    func headline(rivalName: String) -> String {
        if tied {
            return "🏁 Neck and neck in \(title) at Ch. \(ArenaFormat.number(mine))"
        }
        let gap = ArenaFormat.chapters(gap)
        return youLead ? "🏁 You're \(gap) ahead in \(title)" : "🏁 \(rivalName) is \(gap) ahead in \(title)"
    }

    /// "You +3" / "Riku +3" / "Tied".
    func badge(rivalName: String) -> String {
        if tied {
            return "Tied"
        }
        return "\(youLead ? "You" : rivalName) +\(ArenaFormat.number(gap))"
    }
}

enum ArenaRaces {
    static let shown = 5

    /// Races between `me` and each other player, most recent activity first. Series where either
    /// latest read has no chapter number are skipped.
    static func build(_ rows: [RaceRow], me: String) -> [SeriesRace] {
        let bySeries = Dictionary(grouping: rows, by: \.seriesKey)
        var races: [SeriesRace] = []
        for (key, series) in bySeries {
            guard let mine = series.first(where: { $0.userID == me }),
                  let myNumber = mine.chapterNumber, myNumber >= 0 else { continue }
            for other in series where other.userID != me {
                guard let number = other.chapterNumber, number >= 0 else { continue }
                races.append(SeriesRace(
                    seriesKey: key,
                    title: mine.seriesTitle,
                    coverURL: mine.coverURL ?? other.coverURL,
                    rival: other.userID,
                    mine: myNumber,
                    theirs: number,
                    myLastRead: mine.lastReadAt,
                    theirLastRead: other.lastReadAt
                ))
            }
        }
        return races.sorted { lhs, rhs in
            lhs.lastActivity != rhs.lastActivity ? lhs.lastActivity > rhs.lastActivity : lhs.id < rhs.id
        }
    }
}
