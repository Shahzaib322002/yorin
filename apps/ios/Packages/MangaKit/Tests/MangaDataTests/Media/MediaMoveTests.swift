import Foundation
import Testing
@testable import MangaData

struct MediaMoveTests {
    private func row(_ id: Int64?, _ number: Double, url: String, seen: Bool = false, position: Int64 = 0)
        -> MediaEpisodeRecord {
        var row = MediaEpisodeRecord(mediaID: 1, url: url, name: "E\(number)", episodeNumber: number)
        row.id = id
        row.seen = seen
        row.positionMs = position
        return row
    }

    @Test func keepsProgressPerNumber() {
        let stored = [
            row(1, 1, url: "old/1", seen: true),
            row(2, 2, url: "old/2", position: 500),
            row(3, 3, url: "old/3"),
        ]
        let plan = MediaEpisodeRemap.plan(
            stored: stored,
            incoming: [row(nil, 1, url: "new/1"), row(nil, 2, url: "new/2"), row(nil, 4, url: "new/4")]
        )
        #expect(plan.updates.map(\.id) == [1, 2])
        #expect(plan.updates.map(\.url) == ["new/1", "new/2"])
        #expect(plan.updates[0].seen)
        #expect(plan.updates[1].positionMs == 500)
        #expect(plan.inserts.map(\.url) == ["new/4"])
        #expect(plan.deletes == [3])
    }

    @Test func pairsInOrderWhenTheSourceCountsOn() {
        let plan = MediaEpisodeRemap.plan(
            stored: [row(1, 13, url: "old/13", seen: true), row(2, 14, url: "old/14")],
            incoming: [row(nil, 1, url: "new/1"), row(nil, 2, url: "new/2")]
        )
        #expect(plan.updates.map(\.episodeNumber) == [1, 2])
        #expect(plan.updates[0].seen)
        #expect(plan.deletes.isEmpty)
    }

    @Test func moveKeepsTheRowsAndProgress() async throws {
        let database = try AppDatabase.inMemory()
        let media = try await database.networkToLocalMedia(MediaRecord(sourceID: 9, url: "/a", title: "A"))
        let id = try #require(media.id)
        try await database.syncEpisodes(
            (1 ... 3)
                .map { MediaEpisodeRecord(mediaID: id, url: "/a/\($0)", name: "E\($0)", episodeNumber: Double($0)) },
            mediaID: id
        )
        let first = try #require(try await database.episodes(mediaID: id).first?.id)
        try await database.setSeen(episodeIDs: [first], true)
        let moved = try await database.moveMedia(
            mediaID: id,
            toSource: 7,
            url: "/b",
            episodes: (1 ... 2).map { MediaEpisodeRecord(
                mediaID: 0,
                url: "/b/\($0)",
                name: "E\($0)",
                episodeNumber: Double($0)
            ) }
        )
        #expect(moved?.sourceID == 7)
        let after = try await database.episodes(mediaID: id)
        #expect(after.map(\.url) == ["/b/1", "/b/2"])
        #expect(after.first?.id == first)
        #expect(after.first?.seen == true)
        #expect(try await database.media(sourceID: 7, url: "/b")?.id == id)
    }

    /// `contracts/fixtures/cloudstream-anime` "moves" (Android `MediaSyncTest` and desktop `every_fixture_move`).
    @Test func everyFixtureMove() async throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 8 {
            root.deleteLastPathComponent()
        }
        let file = root.appendingPathComponent("contracts/fixtures/cloudstream-anime/cases.json")
        let fixture = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let moves = try #require(fixture["moves"] as? [[String: Any]])
        #expect(moves.count >= 4)
        for move in moves {
            let name = move["name"] as? String ?? ""
            let database = try AppDatabase.inMemory()
            let id = try await seeded(database, urls: move["stored"] as? [String] ?? [])
            let stored = try await database.episodes(mediaID: id)
            let before = Dictionary(uniqueKeysWithValues: stored.map { ($0.url, $0.id) })
            let incoming = (move["incoming"] as? [[String: Any]] ?? []).enumerated().map { index, episode in
                var row = MediaEpisodeRecord(
                    mediaID: 0,
                    url: episode["url"] as? String ?? "",
                    name: "N",
                    episodeNumber: (episode["number"] as? NSNumber)?.doubleValue ?? 0
                )
                row.sourceOrder = index
                return row
            }
            _ = try await database.moveMedia(mediaID: id, toSource: 7, url: "/b", episodes: incoming)
            let after = try await database.episodes(mediaID: id).sorted { $0.episodeNumber < $1.episodeNumber }
            #expect(after.map(\.url) == move["expect"] as? [String] ?? [], "\(name)")
            for (old, new) in move["kept"] as? [String: String] ?? [:] {
                let row = after.first { $0.id == before[old] ?? nil }
                #expect(row?.url == new, "\(name): \(old)")
            }
        }
    }

    @Test func duplicateIncomingURLsKeepTheFirst() {
        let plan = MediaEpisodeRemap.plan(
            stored: [row(1, 1, url: "old/1")],
            incoming: [row(nil, 1, url: "x"), row(nil, 2, url: "x"), row(nil, 3, url: "y")]
        )
        #expect(plan.updates.map(\.url) == ["x"])
        #expect(plan.inserts.map(\.url) == ["y"])
    }

    private func seeded(_ database: AppDatabase, urls: [String]) async throws -> Int64 {
        let media = try await database.networkToLocalMedia(MediaRecord(sourceID: 9, url: "/a", title: "A"))
        let id = try #require(media.id)
        try await database.syncEpisodes(
            urls.enumerated().map { MediaEpisodeRecord(
                mediaID: id, url: $0.element, name: "E", episodeNumber: Double($0.offset + 1)
            ) },
            mediaID: id
        )
        return id
    }

    @Test func moveWithDuplicateAndOverlappingURLsDoesNotCollide() async throws {
        let database = try AppDatabase.inMemory()
        let id = try await seeded(database, urls: ["u/1", "u/2", "u/3"])
        // The new list reuses stored urls in another order, and lists one link twice.
        let incoming = ["u/2", "u/1", "u/1", "u/4"].enumerated().map { MediaEpisodeRecord(
            mediaID: 0, url: $0.element, name: "N", episodeNumber: Double($0.offset + 1)
        ) }
        _ = try await database.moveMedia(mediaID: id, toSource: 7, url: "/b", episodes: incoming)
        let after = try await database.episodes(mediaID: id)
        #expect(Set(after.map(\.url)).count == after.count)
        #expect(Set(after.map(\.url)) == ["u/2", "u/1", "u/4"])
    }

    @Test func aFailureMidSwitchLeavesTheOldSource() async throws {
        struct Boom: Error {}
        let database = try AppDatabase.inMemory()
        let id = try await seeded(database, urls: ["/a/1", "/a/2"])
        await #expect(throws: Boom.self) {
            try await database.moveMedia(
                mediaID: id, toSource: 7, url: "/b",
                episodes: [MediaEpisodeRecord(mediaID: 0, url: "/b/1", name: "N", episodeNumber: 1)],
                beforeCommit: { _ in throw Boom() }
            )
        }
        #expect(try await database.media(sourceID: 9, url: "/a")?.id == id)
        #expect(try await database.media(sourceID: 7, url: "/b") == nil)
        #expect(try await database.episodes(mediaID: id).map(\.url) == ["/a/1", "/a/2"])
    }
}
