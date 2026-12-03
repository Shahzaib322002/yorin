import Foundation
import Testing
@testable import MediaCore

/// The season row on `contracts/fixtures/anilist-seasons` (docs/anime-seasons.md); Android reads the same cases.
struct AnimeSeasonsTests {
    private static var cases: [String: Any] {
        (try? Fixtures.json("anilist-seasons/cases.json")) ?? [:]
    }

    private func objects(_ key: String) -> [[String: Any]] {
        JSONValue.array(Self.cases[key]).compactMap(JSONValue.object)
    }

    /// The fixture's rounds, replayed: each round's asked ids must be what the walk's frontier wanted.
    private func graph(_ fixture: String, checkRounds: Int?) throws -> AnimeFranchiseGraph {
        let root = try Fixtures.json("anilist-seasons/\(fixture)")
        let current = JSONValue.int64(root["current"]) ?? 0
        var graph = AnimeFranchiseGraph()
        let responses = JSONValue.array(root["responses"])
        for (index, response) in responses.enumerated() {
            let data = try JSONSerialization.data(withJSONObject: response)
            if checkRounds != nil {
                let page = JSONValue.object(JSONValue.object(JSONValue.object(response)?["data"])?["Page"])
                let asked = JSONValue.array(page?["media"]).compactMap { JSONValue.int64(JSONValue.object($0)?["id"]) }
                #expect(graph.frontier(from: current) == asked.sorted(), "\(fixture) round \(index + 1)")
            }
            let merged = graph.merge(response: data)
            #expect(merged)
        }
        if let checkRounds {
            #expect(responses.count == checkRounds)
            #expect(graph.frontier(from: current).isEmpty, "\(fixture) walk finished")
        }
        return graph
    }

    private func pairs(_ value: Any?) -> [String] {
        JSONValue.array(value).map { pair in
            let items = JSONValue.array(pair)
            return "\(JSONValue.int64(items.first) ?? 0):\(JSONValue.string(items.last) ?? "")"
        }
    }

    @Test func walksFranchises() throws {
        let walks = objects("walks")
        #expect(walks.count >= 7)
        for walk in walks {
            let fixture = JSONValue.string(walk["fixture"]) ?? ""
            let current = JSONValue.int64(walk["current"]) ?? 0
            let graph = try graph(fixture, checkRounds: JSONValue.int(walk["rounds"]))
            let list = AnimeSeasons.build(graph, current: current)
            #expect(list.seasons.map { "\($0.id):\($0.label)" } == pairs(walk["seasons"]), "\(fixture) \(current)")
            #expect(list.extras.map { "\($0.id):\($0.label)" } == pairs(walk["extras"]), "\(fixture) \(current)")
            #expect(list.headerText(for: current) == JSONValue.string(walk["header"]), "\(fixture) \(current)")
            #expect(list.isShown(current: current))
        }
    }

    @Test func capsTheWalk() throws {
        let graph = try graph("aot.json", checkRounds: nil)
        let near = graph.walk(from: 16498, maxHops: 2)
        #expect(Set(near.keys) == [16498, 20811, 20958, 99147])
        #expect(near[99147] == 2)
        #expect(graph.walk(from: 99147)[16498] == -2)
    }

    @Test func keepsTitlesAndCounts() throws {
        let list = try AnimeSeasons.build(graph("jjk.json", checkRounds: nil), current: 113_415)
        let second = try #require(list.season(145_064))
        #expect(second.title == "Jujutsu Kaisen 2nd Season")
        #expect(second.englishTitle == "JUJUTSU KAISEN Season 2")
        #expect(second.episodes == 23)
        #expect(second.searchTitles.first == "Jujutsu Kaisen 2nd Season")
        #expect(list.priorEpisodes(before: 145_064) == 24)
        #expect(list.priorEpisodes(before: 113_415) == 0)
        #expect(list.priorEpisodes(before: 131_573) == nil)
        #expect(list.key == 113_415)
        #expect(list.headerText(for: 131_573) == nil)
    }

    @Test func rowNeedsTwoSeasons() throws {
        let graph = try graph("mob.json", checkRounds: nil)
        let list = AnimeSeasons.build(graph, current: 101_338)
        let single = AnimeSeasonList(seasons: Array(list.seasons.prefix(1)), extras: [])
        #expect(!single.isShown(current: 21507))
        #expect(!list.isShown(current: 999))
    }

    @Test func parsesTitleNumbers() {
        for item in objects("titles") {
            let parsed = AnimeSeasons.parse(JSONValue.string(item["title"]))
            #expect(parsed.season == JSONValue.int(item["season"]), "\(item)")
            #expect(parsed.part == JSONValue.int(item["part"]), "\(item)")
        }
    }

    @Test func renumbersContinuousSeasons() {
        for item in objects("renumbering") {
            let numbers = JSONValue.array(item["numbers"]).compactMap(JSONValue.double)
            let offset = AnimeSeasons.episodeOffset(
                numbers: numbers,
                count: JSONValue.int(item["count"]),
                prior: JSONValue.int(item["prior"])
            )
            #expect(offset == JSONValue.int(item["offset"]), "\(item)")
        }
    }

    @Test func listRoundTripsThroughCodable() throws {
        let list = try AnimeSeasons.build(graph("kny.json", checkRounds: nil), current: 101_922)
        let data = try JSONEncoder().encode(list)
        #expect(try JSONDecoder().decode(AnimeSeasonList.self, from: data) == list)
    }

    @Test func rejectsErrors() {
        var graph = AnimeFranchiseGraph()
        let merged = graph.merge(response: Data(#"{"errors":[{"message":"Too Many Requests"}],"data":null}"#.utf8))
        #expect(!merged)
        #expect(graph.frontier(from: 5) == [5])
        #expect(AnimeSeasons.build(graph, current: 5).all.isEmpty)
    }
}
