import Foundation
import MangaData
import YorinAccount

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

    /// Continue on: the account's now-playing record for the title as a hint, when its episode is here. The position
    /// runs on for a playing video. `offset` is the server clock minus this device's.
    static func hint(
        from record: NowPlayingRecord,
        media: MediaRecord,
        episodes: [MediaEpisodeRecord],
        nowMs: Int64,
        offset: Int64
    ) -> WatchContinueHint? {
        guard record.kind == .media, record.state != .finished,
              let episode = episodes.first(where: {
                  CloudKeys.episode(
                      kind: media.kind,
                      season: $0.seasonNumber,
                      mediaSeason: media.seasonNumber,
                      number: $0.episodeNumber
                  ) == record.unitKey
              }),
              let id = episode.id
        else { return nil }
        let position = ContinueOn.estimatedPosition(record, nowMs: nowMs)
        guard position >= 5000 else { return nil }
        return WatchContinueHint(
            episodeID: id,
            episodeNumber: episode.episodeNumber,
            positionMs: position,
            deviceName: record.deviceName,
            updatedAt: record.at - offset,
            savesPosition: true
        )
    }

    /// The newer of the folder sync's hint and the now-playing one.
    static func newest(_ folder: WatchContinueHint?, _ live: WatchContinueHint?) -> WatchContinueHint? {
        guard let live else { return folder }
        guard let folder else { return live }
        return live.updatedAt > folder.updatedAt ? live : folder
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
    /// From a Continue on record: this device doesn't have the position yet, so continuing saves it first.
    var savesPosition = false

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
