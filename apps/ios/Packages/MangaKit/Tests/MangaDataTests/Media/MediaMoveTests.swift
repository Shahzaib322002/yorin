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
}
