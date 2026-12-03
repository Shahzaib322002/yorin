import Foundation

/// What this device remembers about the Arena between launches: finished quest days, final
/// challenge boards, past seasons' XP, and which celebrations were already shown.
struct ArenaLedger: Codable, Equatable, Sendable {
    /// Finished days: day → player → completed quests (pool indices).
    var quests: [String: [String: [Int]]] = [:]
    /// Final boards of challenges that ended over a day ago (late uploads have landed).
    var challengeResults: [Int: [ChallengeScore]] = [:]
    /// Finished seasons: number → player → season XP.
    var seasons: [Int: [String: Int]] = [:]
    var seen = Seen()

    /// The last state celebrated, so each event gets its confetti once.
    struct Seen: Codable, Equatable, Sendable {
        /// False until the first load after installing (or resetting), which only records.
        var primed = false
        var level = 0
        /// Season number → tier reached.
        var tiers: [Int: Int] = [:]
        var wins: Set<Int> = []
        var questDay: String?
        var quests: [Int] = []
        var perfectDay: String?
        var leadDay: String?
        var leading = false
    }

    /// How many of a player's quests were completed on finished days from `fromDay` on.
    func completedQuests(_ player: String, fromDay: String? = nil) -> [String: Int] {
        quests.reduce(into: [:]) { result, item in
            guard fromDay.map({ item.key >= $0 }) ?? true else { return }
            let count = item.value[player]?.count ?? 0
            if count > 0 {
                result[item.key] = count
            }
        }
    }
}

/// A moment worth confetti.
struct ArenaCelebration: Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable {
        case levelUp(Int)
        case tierUp(ArenaTier)
        case quest(ArenaQuest)
        case perfectDay
        case challengeWon(Int)
        case tookLead
    }

    let id = UUID()
    let kind: Kind
    let emoji: String
    let title: String
    let message: String

    static func == (lhs: ArenaCelebration, rhs: ArenaCelebration) -> Bool {
        lhs.id == rhs.id
    }
}

enum ArenaCelebrations {
    /// The celebrations `snapshot` earns compared with `seen`, and the updated memory. The first
    /// load only records the current state.
    static func detect(_ snapshot: ArenaSnapshot, seen: ArenaLedger.Seen) -> ([ArenaCelebration], ArenaLedger.Seen) {
        guard let me = snapshot.player(snapshot.me) else { return ([], seen) }
        var next = seen
        var found = progression(me, snapshot, seen: seen, next: &next)
        found += quests(snapshot, seen: seen, next: &next)
        found += lead(snapshot, seen: seen, next: &next)
        next.primed = true
        return (seen.primed ? found : [], next)
    }

    /// Level up, tier up and challenge wins.
    private static func progression(
        _ me: ArenaPlayer,
        _ snapshot: ArenaSnapshot,
        seen: ArenaLedger.Seen,
        next: inout ArenaLedger.Seen
    ) -> [ArenaCelebration] {
        var found: [ArenaCelebration] = []
        if me.level.level > seen.level {
            found.append(ArenaCelebration(
                kind: .levelUp(me.level.level),
                emoji: "⬆️",
                title: "Level \(me.level.level)!",
                message: "You're a \(me.level.name) now"
            ))
        }
        next.level = max(seen.level, me.level.level)

        let season = snapshot.season.number
        let knownTier = seen.tiers[season] ?? 0
        if me.tier.rawValue > knownTier {
            found.append(ArenaCelebration(
                kind: .tierUp(me.tier),
                emoji: "🛡️",
                title: "\(me.tier.name) tier!",
                message: "You ranked up in \(snapshot.season.shortName)"
            ))
        }
        next.tiers[season] = max(knownTier, me.tier.rawValue)

        for challenge in me.trophies where !seen.wins.contains(challenge.id) {
            found.append(ArenaCelebration(
                kind: .challengeWon(challenge.id),
                emoji: "🏆",
                title: "Challenge won!",
                message: "\(challenge.emoji) \(challenge.title) is yours"
            ))
        }
        next.wins.formUnion(me.trophies.map(\.id))
        return found
    }

    /// Each quest completed today, and the perfect day.
    private static func quests(
        _ snapshot: ArenaSnapshot,
        seen: ArenaLedger.Seen,
        next: inout ArenaLedger.Seen
    ) -> [ArenaCelebration] {
        let today = snapshot.todayKey
        let known = seen.questDay == today ? Set(seen.quests) : []
        var found = snapshot.quests.filter { $0.done && !known.contains($0.quest.rawValue) }.map { progress in
            ArenaCelebration(
                kind: .quest(progress.quest),
                emoji: progress.quest.emoji,
                title: "Quest complete · +\(ArenaXP.perQuest) XP",
                message: progress.quest.title
            )
        }
        next.questDay = today
        next.quests = Array(known.union(snapshot.quests.filter(\.done).map(\.quest.rawValue))).sorted()
        if snapshot.perfectToday, seen.perfectDay != today {
            found.append(ArenaCelebration(
                kind: .perfectDay,
                emoji: "🌟",
                title: "Perfect day!",
                message: "All three quests done"
            ))
            next.perfectDay = today
        }
        return found
    }

    /// Going ahead of your rival today (again, after they passed you).
    private static func lead(
        _ snapshot: ArenaSnapshot,
        seen: ArenaLedger.Seen,
        next: inout ArenaLedger.Seen
    ) -> [ArenaCelebration] {
        let today = snapshot.todayKey
        let leading = snapshot.rivalry.map { $0.leader == snapshot.me && $0.mine.chapters > 0 } ?? false
        let wasLeading = seen.leadDay == today && seen.leading
        next.leadDay = today
        next.leading = leading
        guard leading, !wasLeading, let rivalry = snapshot.rivalry else { return [] }
        let name = snapshot.player(rivalry.rival)?.name ?? "your rival"
        let celebration = ArenaCelebration(
            kind: .tookLead,
            emoji: "🔥",
            title: "You took the lead!",
            message: "Ahead of \(name) today"
        )
        return [celebration]
    }
}

/// Keeps one ledger per player in Application Support.
struct ArenaLedgerStore: Sendable {
    let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FriendsLeague", isDirectory: true)
    }

    private func file(_ userID: String) -> URL {
        directory.appendingPathComponent("arena-\(userID).json")
    }

    func load(_ userID: String) -> ArenaLedger {
        guard let data = try? Data(contentsOf: file(userID)),
              let ledger = try? JSONDecoder().decode(ArenaLedger.self, from: data) else { return ArenaLedger() }
        return ledger
    }

    func save(_ ledger: ArenaLedger, _ userID: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(ledger) {
            try? data.write(to: file(userID), options: .atomic)
        }
    }

    func clear(_ userID: String) {
        try? FileManager.default.removeItem(at: file(userID))
    }
}
