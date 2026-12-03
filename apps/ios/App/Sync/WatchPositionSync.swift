import Foundation
import MangaData

/// Watch positions across devices, the media side of `ReadingPositionSync`. The player's progress
/// writes already stamp the position for sync; this decides when another device's position is
/// worth offering on the detail page: "Continue at 12:31 · iPad".
enum WatchPositionSync {
    /// The detail page's hook: the latest position when another device set it, in an episode not
    /// finished, past its first seconds.
    @MainActor
    static func hint(mediaID: Int64, app: AppModel) async -> WatchContinueHint? {
        let position = try? await app.database.latestWatchPosition(mediaID: mediaID)
        return hint(for: position, installID: app.sync.installID)
    }

    static func hint(for position: WatchPositionInfo?, installID: String) -> WatchContinueHint? {
        guard let position, let device = position.device, device.id != installID,
              !position.seen, position.positionMs >= 5000 else { return nil }
        return WatchContinueHint(
            episodeID: position.episodeID,
            episodeNumber: position.episodeNumber,
            positionMs: position.positionMs,
            deviceName: device.name.isEmpty ? "another device" : device.name,
            updatedAt: position.updatedAt
        )
    }
}

/// Another device's watch position, as the media detail page offers it.
struct WatchContinueHint: Equatable {
    let episodeID: Int64
    let episodeNumber: Double
    let positionMs: Int64
    let deviceName: String
    /// Milliseconds.
    let updatedAt: Millis

    /// "Continue at 12:31 · iPad".
    var text: String {
        "Continue at \(Self.clock(positionMs)) · \(deviceName)"
    }

    /// "12:31", "1:02:05".
    static func clock(_ ms: Int64) -> String {
        let total = max(0, ms / 1000)
        let hours = total / 3600
        let minutes = total % 3600 / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }
}
