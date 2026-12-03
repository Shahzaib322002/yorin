import Foundation
import MediaCore
import MediaRuntime
import Testing
@testable import Tachiyomi

/// Season ↔ source matching and the library's season grouping (docs/anime-seasons.md), on the shared AniList
/// fixtures in `contracts/fixtures/anilist-seasons`.
struct AnimeSeasonFinderTests {
    private static func list(_ fixture: String, current: Int64) throws -> AnimeSeasonList {
        var url = URL(fileURLWithPath: #filePath)
        // AnimeSeasonsAppTests.swift, AppTests, ios, apps.
        for _ in 0 ..< 4 {
            url.deleteLastPathComponent()
        }
        let data = try Data(contentsOf: url.appendingPathComponent("contracts/fixtures/anilist-seasons/\(fixture)"))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var graph = AnimeFranchiseGraph()
        for response in root["responses"] as? [Any] ?? [] {
            graph.merge(response: try JSONSerialization.data(withJSONObject: response))
        }
        return AnimeSeasons.build(graph, current: current)
    }

    private func item(_ title: String, english: String? = nil, year: String? = nil) -> MediaItem {
        MediaItem(json: .object([
            "id": .string(title), "title": .string(title), "url": .string("/\(title)"),
            "englishTitle": english.map { .string($0) } ?? .null,
            "year": year.map { .string($0) } ?? .null,
        ]))
    }

    private func best(_ list: AnimeSeasonList, _ id: Int64, _ candidates: [MediaItem]) throws -> String? {
        let season = try #require(list.season(id))
        return AnimeSeasonFinder.best(season, siblings: list.all, candidates: candidates)?.title
    }

    @Test func picksTheSeasonNotTheFirst() throws {
        let jjk = try Self.list("jjk.json", current: 113415)
        let results = [
            item("Jujutsu Kaisen", year: "2020"),
            item("Jujutsu Kaisen 2nd Season", english: "Jujutsu Kaisen Season 2", year: "2023"),
            item("Jujutsu Kaisen 0 Movie", year: "2021"),
        ]
        #expect(try best(jjk, 145064, results) == "Jujutsu Kaisen 2nd Season")
        #expect(try best(jjk, 113415, results) == "Jujutsu Kaisen")
        #expect(try best(jjk, 145064, [item("Jujutsu Kaisen", year: "2020")]) == nil)
        // A source without the year still matches by title.
        #expect(try best(jjk, 145064, [item("Jujutsu Kaisen Season 2")]) == "Jujutsu Kaisen Season 2")
    }

    @Test func partsAndRomanNumerals() throws {
        let aot = try Self.list("aot.json", current: 16498)
        let results = [
            item("Attack on Titan Season 3", year: "2018"),
            item("Attack on Titan Season 3 Part 2", year: "2019"),
        ]
        #expect(try best(aot, 104578, results) == "Attack on Titan Season 3 Part 2")
        #expect(try best(aot, 99147, results) == "Attack on Titan Season 3")

        let mob = try Self.list("mob.json", current: 101338)
        let mobResults = [item("Mob Psycho 100"), item("Mob Psycho 100 II"), item("Mob Psycho 100 III")]
        #expect(try best(mob, 101338, mobResults) == "Mob Psycho 100 II")
        #expect(try best(mob, 140439, mobResults) == "Mob Psycho 100 III")
    }

    @Test func arcTitlesNeedTheirOwnEntry() throws {
        let kny = try Self.list("kny.json", current: 101922)
        let first = item("Demon Slayer: Kimetsu no Yaiba", english: "Kimetsu no Yaiba", year: "2019")
        let arc = item(
            "Demon Slayer: Kimetsu no Yaiba Entertainment District Arc",
            english: "Kimetsu no Yaiba: Yuukaku-hen",
            year: "2021"
        )
        #expect(try best(kny, 142329, [first, arc]) == arc.title)
        #expect(try best(kny, 142329, [first]) == nil)
        // A year more than one off rejects even a matching title.
        let wrongYear = item("Kimetsu no Yaiba: Yuukaku-hen", year: "2019")
        #expect(try best(kny, 142329, [wrongYear]) == nil)
    }

    @Test func searchTitlesStartWithRomaji() throws {
        let kny = try Self.list("kny.json", current: 101922)
        let season = try #require(kny.season(142329))
        #expect(season.searchTitles.first == "Kimetsu no Yaiba: Yuukaku-hen")
        #expect(season.searchTitles.contains("Demon Slayer: Kimetsu no Yaiba Entertainment District Arc"))
    }
}

struct AnimeSeasonGroupingTests {
    private func item(_ id: Int64, seen: Int, total: Int, lastSeen: Int64, new: Int = 0) -> MediaLibraryItem {
        var item = MediaLibraryItem(id: id, title: "T\(id)", seen: seen, total: total, lastSeen: lastSeen)
        item.newEpisodes = new
        return item
    }

    @Test func oneCardPerFranchise() {
        let items = [
            item(1, seen: 24, total: 24, lastSeen: 100),
            item(2, seen: 4, total: 23, lastSeen: 200, new: 2),
            item(3, seen: 0, total: 12, lastSeen: 0),
            item(4, seen: 1, total: 12, lastSeen: 50, new: 1),
        ]
        let memberships: [Int64: AnimeSeasonGrouping.Membership] = [
            1: .init(franchise: 10, label: "S1"),
            2: .init(franchise: 10, label: "S2"),
            4: .init(franchise: 10, label: "Movie"),
        ]
        let grouped = AnimeSeasonGrouping.group(items, memberships: memberships)
        #expect(grouped.map(\.id) == [2, 3])
        #expect(grouped[0].seasonBadge == "Continue S2 · E5")
        #expect(grouped[0].newEpisodes == 3)
        #expect(grouped[0].groupedIDs == [1, 2, 4])
        #expect(grouped[1].seasonBadge == nil)
    }

    @Test func offChangesNothing() {
        let items = [item(1, seen: 1, total: 2, lastSeen: 1), item(2, seen: 0, total: 2, lastSeen: 0)]
        #expect(AnimeSeasonGrouping.group(items, memberships: [:]) == items)
    }

    @Test func badges() {
        #expect(AnimeSeasonGrouping.badge(label: "S3 P2", seen: 10, total: 10) == "S3 P2 · Watched")
        #expect(AnimeSeasonGrouping.badge(label: "S2", seen: 0, total: 12) == "Start S2")
        #expect(AnimeSeasonGrouping.badge(label: "S2", seen: 4, total: 0) == "Continue S2 · E5")
    }
}
