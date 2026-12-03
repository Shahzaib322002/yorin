import Foundation
import MangaData
import Testing
@testable import Tachiyomi

/// "Continue at 12:31 · iPad": when another device's watch position is offered.
struct WatchPositionSyncTests {
    private func position(device: SyncPositionDevice?, ms: Int64 = 751_000, seen: Bool = false) -> WatchPositionInfo {
        WatchPositionInfo(
            episodeID: 5,
            episodeName: "Episode 5",
            episodeNumber: 5,
            positionMs: ms,
            durationMs: 1_440_000,
            seen: seen,
            updatedAt: 1000,
            device: device
        )
    }

    @Test func anotherDevicesPositionIsOffered() throws {
        let hint = try #require(WatchPositionSync.hint(
            for: position(device: SyncPositionDevice(id: "T", name: "iPad")),
            installID: "P"
        ))
        #expect(hint.text == "Continue at 12:31 · iPad")
        #expect(hint.episodeID == 5)
    }

    @Test func ownFinishedOrBarelyStartedPositionsAreNot() {
        let tablet = SyncPositionDevice(id: "T", name: "iPad")
        #expect(WatchPositionSync.hint(for: position(device: nil), installID: "P") == nil)
        #expect(WatchPositionSync.hint(for: position(device: tablet), installID: "T") == nil)
        #expect(WatchPositionSync.hint(for: position(device: tablet, seen: true), installID: "P") == nil)
        #expect(WatchPositionSync.hint(for: position(device: tablet, ms: 2000), installID: "P") == nil)
    }

    @Test func longEpisodesShowHours() {
        #expect(WatchContinueHint.clock(3_725_000) == "1:02:05")
        #expect(WatchContinueHint.clock(59000) == "0:59")
    }
}
