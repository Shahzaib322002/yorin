import Foundation

/// Who was ahead of you at the last check, per metric and period (README v6 §1).
struct OvertakeState: Codable, Equatable, Sendable {
    /// False until the first check, which only records.
    var primed = false
    var day: String?
    /// Player → ahead of you in today's chapters.
    var today: [String: Bool] = [:]
    /// Active challenge → player → ahead in its score.
    var challenges: [Int: [String: Bool]] = [:]
    var season: Int?
    var seasonAhead: [String: Bool] = [:]
}

/// A friend passing you.
struct OvertakeEvent: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case today
        case challenge(Int)
        case season(Int)
    }

    var kind: Kind
    var player: String
    var message: String
}

/// The numbers one check compares.
struct OvertakeInput: Equatable, Sendable {
    struct Running: Equatable, Sendable {
        var challenge: Challenge
        var scores: [String: Double]
    }

    var me: String
    var names: [String: String]
    var dayKey: String
    var todayChapters: [String: Int]
    var challenges: [Running]
    var season: Int
    var seasonXP: [String: Int]
}

extension OvertakeInput {
    init(_ snapshot: ArenaSnapshot) {
        self.init(
            me: snapshot.me,
            names: snapshot.players.mapValues(\.name),
            dayKey: snapshot.todayKey,
            todayChapters: snapshot.players.mapValues(\.today.chapters),
            challenges: snapshot.active.map { standing in
                Running(
                    challenge: standing.challenge,
                    scores: Dictionary(standing.scores.map { ($0.userID, $0.score) }, uniquingKeysWith: max)
                )
            },
            season: snapshot.season.number,
            seasonXP: snapshot.players.mapValues(\.seasonXP)
        )
    }
}

enum ArenaOvertake {
    /// The friends who passed you since the last check, and the state to remember. A period not
    /// seen before starts with nobody ahead (everyone starts at 0).
    static func detect(_ input: OvertakeInput, state: OvertakeState) -> ([OvertakeEvent], OvertakeState) {
        var next = OvertakeState(primed: true, day: input.dayKey, season: input.season)
        let others = input.names.keys.filter { $0 != input.me }.sorted()
        let name = { (id: String) in input.names[id] ?? "Someone" }

        // Today's chapters.
        let myChapters = input.todayChapters[input.me] ?? 0
        let today = passes(
            others,
            values: input.todayChapters.mapValues(Double.init),
            mine: Double(myChapters),
            previous: state.day == input.dayKey ? state.today : [:]
        )
        next.today = today.ahead
        var events = today.passers.map { other in
            OvertakeEvent(
                kind: .today,
                player: other,
                message: "\(name(other)) just passed you today — "
                    + "\(input.todayChapters[other] ?? 0) vs \(myChapters) chapters 📚"
            )
        }

        // Each running challenge.
        for running in input.challenges {
            events += challengeEvents(running, input: input, others: others, state: state, next: &next)
        }

        // Season XP.
        let myXP = input.seasonXP[input.me] ?? 0
        let season = passes(
            others,
            values: input.seasonXP.mapValues(Double.init),
            mine: Double(myXP),
            previous: state.season == input.season ? state.seasonAhead : [:]
        )
        next.seasonAhead = season.ahead
        events += season.passers.map { other in
            OvertakeEvent(
                kind: .season(input.season),
                player: other,
                message: "\(name(other)) just passed you in Season \(input.season) — "
                    + "\(input.seasonXP[other] ?? 0) vs \(myXP) XP 👑"
            )
        }
        return (state.primed ? events : [], next)
    }

    private static func challengeEvents(
        _ running: OvertakeInput.Running,
        input: OvertakeInput,
        others: [String],
        state: OvertakeState,
        next: inout OvertakeState
    ) -> [OvertakeEvent] {
        let challenge = running.challenge
        let mine = running.scores[input.me] ?? 0
        let result = passes(others, values: running.scores, mine: mine, previous: state.challenges[challenge.id] ?? [:])
        next.challenges[challenge.id] = result.ahead
        return result.passers.map { other in
            let scores = "\(ArenaFormat.number(running.scores[other] ?? 0)) vs \(ArenaFormat.number(mine))"
            let name = input.names[other] ?? "Someone"
            return OvertakeEvent(
                kind: .challenge(challenge.id),
                player: other,
                message: "\(name) just passed you in \(challenge.title) — \(scores) \(challenge.emoji)"
            )
        }
    }

    /// Who is ahead now (strictly more than you), and who wasn't before.
    private static func passes(
        _ others: [String],
        values: [String: Double],
        mine: Double,
        previous: [String: Bool]
    ) -> (ahead: [String: Bool], passers: [String]) {
        var ahead: [String: Bool] = [:]
        var passers: [String] = []
        for other in others {
            let now = (values[other] ?? 0) > mine
            ahead[other] = now
            if now, previous[other] != true {
                passers.append(other)
            }
        }
        return (ahead, passers)
    }
}
