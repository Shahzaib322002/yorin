import Foundation

/// Weekly bets (README v6 §5): who may bet when, and what a bet is worth once its challenge ends.
/// Pure, so both apps settle every bet the same way.
enum ArenaBets {
    static let minStake = 10
    static let maxStake = 100
    static let stakeStep = 10
    static let defaultStake = 50
    /// Weekly challenges (and the Grand Opening) last at most this long; monthly specials longer.
    static let maxWeekLength: TimeInterval = 7 * 86400

    static var stakes: [Int] {
        Array(stride(from: minStake, through: maxStake, by: stakeStep))
    }

    /// A weekly challenge: lasts at most 7 days.
    static func isWeekly(_ challenge: Challenge) -> Bool {
        challenge.endsAt.timeIntervalSince(challenge.startsAt) <= maxWeekLength
    }

    /// Betting closes at the challenge's halfway point.
    static func closesAt(_ challenge: Challenge) -> Date {
        challenge.startsAt.addingTimeInterval(challenge.endsAt.timeIntervalSince(challenge.startsAt) / 2)
    }

    /// Weekly, started, and before halfway (the server checks the same with its clock).
    static func isOpen(_ challenge: Challenge, now: Date) -> Bool {
        isWeekly(challenge) && now >= challenge.startsAt && now < closesAt(challenge)
    }

    /// +stake for a winner (sole or shared), −stake otherwise (nobody scoring included); nil
    /// while the challenge is still running.
    static func result(_ bet: Bet, challenge: Challenge, scores: [ChallengeScore], now: Date) -> Int? {
        guard challenge.status(at: now) == .ended else { return nil }
        return ArenaChallenges.winners(scores).contains(bet.userID) ? bet.stake : -bet.stake
    }

    /// A settled bet, for the XP history.
    struct Settled: Equatable, Sendable, Identifiable {
        var bet: Bet
        var challenge: Challenge
        var xp: Int

        var id: Int {
            challenge.id
        }
    }

    /// A player's settled bets, the most recently ended challenge first.
    static func settled(
        _ player: String,
        bets: [Bet],
        challenges: [Challenge],
        results: [Int: [ChallengeScore]],
        now: Date
    ) -> [Settled] {
        let byID = Dictionary(challenges.map { ($0.id, $0) }, uniquingKeysWith: { lhs, _ in lhs })
        return bets.filter { $0.userID == player }.compactMap { bet in
            guard let challenge = byID[bet.challengeID],
                  let xp = result(bet, challenge: challenge, scores: results[bet.challengeID] ?? [], now: now)
            else { return nil }
            return Settled(bet: bet, challenge: challenge, xp: xp)
        }
        .sorted { ($0.challenge.endsAt, $0.challenge.id) > ($1.challenge.endsAt, $1.challenge.id) }
    }

    /// Σ settled bets per player, optionally only challenges ending in `season`.
    static func xp(
        bets: [Bet],
        challenges: [Challenge],
        results: [Int: [ChallengeScore]],
        now: Date,
        season: ArenaSeason? = nil
    ) -> [String: Int] {
        var totals: [String: Int] = [:]
        for player in Set(bets.map(\.userID)) {
            let settled = settled(player, bets: bets, challenges: challenges, results: results, now: now)
                .filter { season?.owns(challengeEnd: $0.challenge.endsAt) ?? true }
            if !settled.isEmpty {
                totals[player] = settled.reduce(0) { $0 + $1.xp }
            }
        }
        return totals
    }

    /// "You bet 50 XP you'd win Action Week 🎲" / "Riku bet 30 XP 🎲".
    static func line(_ bet: Bet, challenge: Challenge, me: String, name: String) -> String {
        bet.userID == me
            ? "You bet \(bet.stake) XP you'd win \(challenge.title) 🎲"
            : "\(name) bet \(bet.stake) XP 🎲"
    }

    /// "🎲 Bet won: +50 XP" / "🎲 Bet lost: −50 XP".
    static func resultLine(_ xp: Int) -> String {
        xp >= 0 ? "🎲 Bet won: +\(xp) XP" : "🎲 Bet lost: −\(-xp) XP"
    }
}
