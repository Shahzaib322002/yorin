import Foundation
import Testing
@testable import Tachiyomi

/// README v9: each player's today on their own local day, and the "Read it" answer.
struct LeagueTodayTests {
    private func entry(_ id: String, _ chapters: Int, _ seconds: Int) -> BoardEntry {
        BoardEntry(userID: id, displayName: id, chapters: chapters, seconds: seconds)
    }

    @Test func zoneFallsBackToTheArenaZone() throws {
        let arena = try #require(TimeZone(identifier: "Europe/Belgrade"))
        #expect(LeagueToday.zone(nil, fallback: arena) == arena)
        #expect(LeagueToday.zone("", fallback: arena) == arena)
        #expect(LeagueToday.zone("Not/AZone", fallback: arena) == arena)
        #expect(LeagueToday.zone("Asia/Tokyo", fallback: arena).identifier == "Asia/Tokyo")
    }

    @Test func eachPlayerScoresFromTheBoardOfTheirOwnZone() throws {
        let belgrade = try #require(TimeZone(identifier: "Europe/Belgrade"))
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let zones = ["me": belgrade, "riku": tokyo, "kai": belgrade]
        #expect(LeagueToday.byZone(zones) == ["Europe/Belgrade": ["kai", "me"], "Asia/Tokyo": ["riku"]])
        let entries = LeagueToday.entries(
            names: ["me": "You", "riku": "Riku", "kai": "Kai"],
            zones: zones,
            boards: [
                // The Belgrade board also has Riku; his row must come from Tokyo's.
                "Europe/Belgrade": [entry("me", 3, 600), entry("riku", 9, 0), entry("kai", 3, 600)],
                "Asia/Tokyo": [entry("riku", 2, 100)],
            ]
        )
        #expect(entries.map(\.userID) == ["kai", "me", "riku"])
        #expect(entries.map(\.place) == [1, 1, 3])
        #expect(entries.map(\.medal) == [.gold, .gold, .bronze])
    }

    @Test func nobodyWithZeroChaptersGetsAMedal() throws {
        let zone = try #require(TimeZone(identifier: "UTC"))
        let entries = LeagueToday.entries(
            names: [:],
            zones: ["a": zone, "b": zone],
            boards: [zone.identifier: [entry("a", 1, 0)]]
        )
        #expect(entries.map(\.medal) == [.gold, nil])
    }

    @Test func readCountsAsAcceptedAndShowsInEvents() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let rows = [
            Suggestion(
                id: "r", fromUser: "me", toUser: "k", sourceID: "1", mangaURL: "/r", title: "Berserk",
                status: .read, createdAt: now.addingTimeInterval(-100), respondedAt: now
            ),
            Suggestion(id: "p", fromUser: "k", toUser: "me", sourceID: "1", mangaURL: "/p", title: "P", createdAt: now),
            Suggestion(
                id: "x", fromUser: "k", toUser: "me", sourceID: "1", mangaURL: "/x", title: "X",
                status: .read, createdAt: now
            ),
        ]
        #expect(SuggestionRules.accepted(rows, by: "me") == 1)
        #expect(SuggestionRules.open(rows, me: "me").map(\.id) == ["p"])
        let events = SuggestionRules.events(rows, me: "me", name: { $0 == "k" ? "Kai" : $0 }, limit: 5)
        #expect(events.contains { $0.emoji == "📖" && $0.text == "Kai read Berserk" })
    }
}
