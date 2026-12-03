import Foundation
import Testing
@testable import Tachiyomi

/// Grading v3's rank progress in card details and the reveal's rank roulette.
struct CardRankProgressTests {
    private func scores(_ json: String) throws -> CardScores {
        try JSONDecoder().decode(CardScores.self, from: Data(json.utf8))
    }

    @Test func v3ScoresDecodeAndExplainTheRank() throws {
        let decoded = try scores("""
        {"composition": 7, "story": 5.5, "rank_score": 68.4, "next_rank_score": 76,
         "points_to_next_rank": 7.6, "rank_progress": 0.457, "next_grade": "L", "rank_held_by": null,
         "pipeline_version": 3}
        """)
        #expect(decoded.story == 5.5)
        let progress = try #require(CardRankProgress(scores: decoded, grade: .epic))
        #expect(progress.scoreText == "68.4 / 100")
        #expect(progress.caption(grade: .epic) == "7.6 points to A")
        #expect(progress.barValue == 0.457)
    }

    @Test func olderCardsStillOpenWithoutARankSection() throws {
        let legacy = try scores(#"{"composition": 5, "emotion": 4, "luck": "up", "suggested_grade": "R"}"#)
        #expect(legacy.composition == 5)
        #expect(legacy.rankScore == nil)
        #expect(CardRankProgress(scores: legacy, grade: .rare) == nil)
        #expect(CardRankProgress(scores: nil, grade: .rare) == nil)
    }

    @Test func topRankAndHeldCardsShowAFullBar() throws {
        let top = try #require(CardRankProgress(
            scores: scores(#"{"rank_score": 97.1, "points_to_next_rank": 0, "rank_progress": 1, "next_grade": null}"#),
            grade: .secret
        ))
        #expect(top.caption(grade: .secret) == "Top rank")
        #expect(top.barValue == 1)
        let held = try #require(CardRankProgress(
            scores: scores(#"""
            {"rank_score": 95, "points_to_next_rank": 0, "rank_progress": 1, "next_grade": "M", "rank_held_by": "S30"}
            """#),
            grade: .legendary
        ))
        #expect(held.caption(grade: .legendary) == "Held at A by a limit")
        #expect(held.barValue == 1)
    }

    @Test func rouletteEndsOnTheServersRankForEveryRank() {
        for grade in CardGrade.allCases {
            let ticks = RankRoulette.ticks(landingOn: grade)
            #expect(ticks.last == grade, "\(grade)")
            #expect(ticks.first == .common)
            #expect(ticks.count >= 22 && ticks.count < 22 + CardGrade.allCases.count)
            // E → D → … → SR in order, round and round.
            for (index, tick) in ticks.enumerated() {
                #expect(tick == CardGrade.allCases[index % CardGrade.allCases.count])
            }
        }
    }

    @Test func rouletteSlowsDownAndTakesAboutThreeSeconds() {
        for count in 22 ... 28 {
            let delays = RankRoulette.delays(count: count)
            #expect(delays.count == count)
            #expect(zip(delays, delays.dropFirst()).allSatisfy { $0 <= $1 })
            // The ticks before the landing (which then holds 650 ms): 2.35 s, whatever the count.
            let spin = delays.dropLast().reduce(0, +)
            #expect(abs(spin - 2350) <= count, "\(count): \(spin)")
            #expect(delays[count - 2] > delays[0] * 5)
        }
    }
}
