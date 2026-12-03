import SwiftUI

/// Where a card sits in its rank (grading v3, pipeline_version 3): the canonical 0–100 score the
/// server decided the rank from, the progress through the rank's score band and what is left to
/// the next rank. Only cards graded by v3 have one; older cards show their judge scores only.
///
/// The stored grade (`cards.grade`, C U R E L M S) is the result; the display rank (E D C B A S SR)
/// is what players see; the score explains it. Nothing here grades anything.
struct CardRankProgress: Equatable {
    /// The canonical score, 0–100.
    let score: Double
    /// Progress through the current rank's score band, 0–1 (not the score over 100).
    let progress: Double
    /// Points still needed for the next rank; 0 at SR and when a rule holds the card.
    let pointsToNext: Double
    /// The next rank up; nil at SR.
    let next: CardGrade?
    /// A limit (one SR per 30 days, one S per 7 days, S/SR only for climactic scenes) kept the
    /// card below the rank its score reached.
    let held: Bool

    init?(scores: CardScores?, grade: CardGrade) {
        guard let scores, let score = scores.rankScore, score.isFinite else { return nil }
        self.score = min(max(score, 0), 100)
        progress = min(max(scores.rankProgress ?? 0, 0), 1)
        pointsToNext = max(scores.pointsToNextRank ?? 0, 0)
        next = scores.nextGrade.flatMap(CardGrade.init(rawValue:))
            ?? CardGrade.allCases.first { $0 > grade }
        held = scores.rankHeldBy != nil && pointsToNext <= 0 && next != nil
    }

    var scoreText: String {
        String(format: "%.1f / 100", score)
    }

    /// "7.6 points to A", "Top rank" or "Held at A by a limit".
    func caption(grade: CardGrade) -> String {
        guard let next else { return "Top rank" }
        if held {
            return "Held at \(grade.rank) by a limit"
        }
        return String(format: "%.1f points to %@", pointsToNext, next.rank)
    }

    /// The bar: full at the top rank and when held.
    var barValue: Double {
        next == nil || held ? 1 : progress
    }
}

/// The card details' rank section: rank, score, the band bar and the caption.
struct CardRankProgressSection: View {
    let progress: CardRankProgress
    let grade: CardGrade

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Rank \(grade.rank)")
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(CardStyle.color(grade))
                Spacer()
                Text(progress.scoreText)
                    .font(.subheadline.monospacedDigit().weight(.semibold))
            }
            ProgressView(value: progress.barValue)
                .tint(CardStyle.color(grade))
            Text(progress.caption(grade: grade))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rank \(grade.rank), score \(progress.scoreText)")
        .accessibilityValue(progress.caption(grade: grade))
    }
}

/// The pull reveal's rank roulette: presentation only. The server has already decided the card;
/// this cycles E → SR, slowing down, and its last tick is the card's own rank.
enum RankRoulette {
    /// The ranks shown, one per tick: from E, round and round, ending on `grade`, at least
    /// `minimumTicks` long.
    static func ticks(landingOn grade: CardGrade, minimumTicks: Int = 22) -> [CardGrade] {
        let all = CardGrade.allCases
        let target = grade.tier
        var count = max(minimumTicks, 1)
        while (count - 1) % all.count != target {
            count += 1
        }
        return (0 ..< count).map { all[$0 % all.count] }
    }

    /// How long each tick stays, in milliseconds: quick at first, then easing out, about 7× slower
    /// by the end. The ticks before the landing add up to `spin` (the landing then holds on its own,
    /// for about three seconds in all).
    static func delays(count: Int, spin: Int = 2350) -> [Int] {
        guard count > 1 else { return Array(repeating: spin, count: max(count, 0)) }
        let weights = (0 ..< count).map { index in
            1 + 6 * pow(Double(index) / Double(count - 1), 2.6)
        }
        let scale = Double(spin) / weights.dropLast().reduce(0, +)
        return weights.map { Int(($0 * scale).rounded()) }
    }
}
