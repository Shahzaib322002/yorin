import Foundation
@testable import MediaCore
import Testing

/// `contracts/fixtures/episode-seasons` (Android `EpisodeSeasonInferenceTest` and desktop `tests/episode_seasons.rs`
/// check the same cases), then a few cases of its own.
struct EpisodeSeasonInferenceTests {
    private typealias Inference = EpisodeSeasonInference

    private func entries(_ numbers: [Double], title: (Double) -> String? = { _ in nil }) -> [Inference.Entry] {
        numbers.map { Inference.Entry(title: title($0), number: $0) }
    }

    private func run(_ range: ClosedRange<Int>) -> [Double] {
        range.map(Double.init)
    }

    @Test func everyFixtureCase() throws {
        let cases = try JSONValue.array(Fixtures.json("episode-seasons/cases.json")["cases"])
        #expect(cases.count >= 10)
        for value in cases {
            let item = JSONValue.object(value) ?? [:]
            let list = JSONValue.array(item["episodes"]).map { value in
                let episode = JSONValue.object(value) ?? [:]
                return Inference.Entry(
                    title: JSONValue.string(episode["title"]),
                    number: JSONValue.double(episode["number"]) ?? 0,
                    season: JSONValue.double(episode["season"])
                )
            }
            let expected = JSONValue.array(item["expect"]).compactMap(JSONValue.double)
            #expect(Inference.seasons(list) == expected, "\(JSONValue.string(item["name"]) ?? "")")
        }
    }

    @Test func fixtureSeasonNames() throws {
        for value in try JSONValue.array(Fixtures.json("episode-seasons/cases.json")["seasonNamed"]) {
            let pair = JSONValue.array(value)
            let name = JSONValue.string(pair.first) ?? ""
            #expect(Inference.season(named: name) == JSONValue.double(pair.last), "\(name)")
        }
    }

    @Test func oneSeasonStaysUnset() {
        #expect(Inference.seasons(entries(run(1 ... 12))) == Array(repeating: -1, count: 12))
        #expect(Inference.seasons([]) == [])
        #expect(Inference.seasons(entries([1])) == [-1])
    }

    @Test func sourceSeasonsWin() {
        let list = [
            Inference.Entry(title: "A", number: 1, season: 1),
            Inference.Entry(title: "B", number: 2, season: 1),
            Inference.Entry(title: "C", number: 1, season: 2),
        ]
        #expect(Inference.seasons(list) == [1, 1, 2])
    }

    @Test func sourceWithOneSeasonIsSingle() {
        let list = [
            Inference.Entry(title: nil, number: 1, season: 1),
            Inference.Entry(title: nil, number: 2, season: 1),
        ]
        #expect(Inference.seasons(list) == [-1, -1])
    }

    @Test func namesSaySeasons() {
        let list = [
            Inference.Entry(title: "S1E1 Start", number: 1), Inference.Entry(title: "S1E2", number: 2),
            Inference.Entry(title: "Season 2 Episode 1", number: 3), Inference.Entry(title: "2x02", number: 4),
        ]
        #expect(Inference.seasons(list) == [1, 1, 2, 2])
    }

    @Test func plainNamesAreNotSeasons() {
        #expect(Inference.season(named: "Episode 5") == nil)
        #expect(Inference.season(named: "Specials 12") == nil)
        #expect(Inference.season(named: "S2 E5") == 2)
    }

    @Test func restartAscending() {
        let numbers = run(1 ... 12) + run(1 ... 12)
        let seasons = Inference.seasons(entries(numbers))
        #expect(seasons == Array(repeating: 1.0, count: 12) + Array(repeating: 2.0, count: 12))
    }

    @Test func restartNewestFirst() {
        let numbers = Array(run(1 ... 13).reversed()) + Array(run(1 ... 12).reversed())
        let seasons = Inference.seasons(entries(numbers))
        #expect(seasons == Array(repeating: 2.0, count: 13) + Array(repeating: 1.0, count: 12))
    }

    @Test func subAndDubCopiesAreNotSeasons() {
        let list = entries(run(1 ... 6) + run(1 ... 6)) { "Episode \(Int($0)) (Dub)" }
        #expect(Set(Inference.seasons(list)) == [-1])
    }

    @Test func shortRunsAreNotSeasons() {
        #expect(Set(Inference.seasons(entries([1, 2, 3, 4, 1, 2]))) == [-1])
    }
}
