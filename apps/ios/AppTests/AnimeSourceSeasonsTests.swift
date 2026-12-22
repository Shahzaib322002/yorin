import Foundation
import MangaData
import MediaRuntime
import Testing
@testable import Tachiyomi

/// An anime source's flat episode list becomes season rows for the shared title page (same urls, so progress stays).
struct AnimeSourceSeasonsTests {
    private func episode(_ number: Int, season: Double? = nil) -> MediaEpisode {
        var json: [String: JSONValue] = [
            "url": .string("ep/\(number)-\(season ?? 0)"),
            "number": .number(Double(number)),
        ]
        if let season {
            json["season"] = .number(season)
        }
        return MediaEpisode(json: .object(json))
    }

    @Test func sourceSeasonsBecomeRows() {
        let rows = MediaUpdateStore.records(
            [episode(1, season: 1), episode(2, season: 1), episode(1, season: 2)],
            mediaID: 1
        )
        #expect(rows.map(\.seasonNumber) == [1, 1, 2])
        #expect(rows.map(\.url) == ["ep/1-1.0", "ep/2-1.0", "ep/1-2.0"])
    }

    @Test func singleSeasonStaysUnnumbered() {
        let rows = MediaUpdateStore.records((1 ... 5).map { episode($0) }, mediaID: 1)
        #expect(Set(rows.map(\.seasonNumber)) == [-1])
    }

    @Test func restartingNumbersSplitIntoSeasons() {
        let rows = MediaUpdateStore.records((Array(1 ... 4) + Array(1 ... 4)).map { episode($0) }, mediaID: 1)
        #expect(rows.map(\.seasonNumber) == [1, 1, 1, 1, 2, 2, 2, 2])
    }

    @Test func otherKindsAreUntouched() {
        let rows = MediaUpdateStore.records([episode(1, season: 1), episode(1, season: 2)], mediaID: 1, kind: .tv)
        #expect(Set(rows.map(\.seasonNumber)) == [-1])
    }
}
