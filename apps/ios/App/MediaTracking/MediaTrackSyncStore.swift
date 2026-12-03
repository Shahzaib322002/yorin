import Foundation
import MangaData

/// What the anime tracking remembers per linked entry beyond `media_track` (whose columns match Aniyomi's and
/// Android's): when each side last changed, the last failure, whether the show still airs, and the retry queue.
/// Kept as one small JSON value in the preferences so it survives restarts.
struct MediaTrackSyncData: Codable, Equatable, Sendable {
    struct Meta: Codable, Equatable, Sendable {
        /// When the local row last changed here.
        var localUpdatedAt: Millis = 0
        /// The tracker's `updatedAt` when last seen.
        var remoteUpdatedAt: Millis = 0
        /// When the two sides last agreed.
        var lastSyncedAt: Millis = 0
        /// The last push's failure, nil once one succeeds.
        var failure: String?
        var needsLogin = false
        /// Whether the show still airs (from the tracker), nil when unknown.
        var airing: Bool?
    }

    var meta: [String: Meta] = [:]
    var queue = MediaTrackRetryQueue()
    /// Media the first-play "Track on …?" prompt was dismissed for.
    var promptDismissed: Set<Int64> = []
    /// The tracker progress a catch-up offer was dismissed at, per media.
    var catchUpDismissed: [String: Int] = [:]

    static func key(mediaID: Int64, trackerID: Int) -> String {
        "\(mediaID):\(trackerID)"
    }
}

/// Loads and saves `MediaTrackSyncData` in the preferences (not backed up, as Android); `defaults` nil keeps it in
/// memory (tests).
@MainActor
final class MediaTrackSyncStore {
    static let key = "media_tracking_sync"

    private(set) var data: MediaTrackSyncData
    private let defaults: UserDefaults?

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        data = defaults?.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(MediaTrackSyncData.self, from: $0) } ?? MediaTrackSyncData()
    }

    func meta(mediaID: Int64, trackerID: Int) -> MediaTrackSyncData.Meta {
        data.meta[MediaTrackSyncData.key(mediaID: mediaID, trackerID: trackerID)] ?? .init()
    }

    func update(mediaID: Int64, trackerID: Int, _ change: (inout MediaTrackSyncData.Meta) -> Void) {
        let key = MediaTrackSyncData.key(mediaID: mediaID, trackerID: trackerID)
        var meta = data.meta[key] ?? .init()
        change(&meta)
        data.meta[key] = meta
        save()
    }

    func removeMeta(mediaID: Int64, trackerID: Int) {
        data.meta[MediaTrackSyncData.key(mediaID: mediaID, trackerID: trackerID)] = nil
        data.queue.remove(mediaID: mediaID, trackerID: trackerID)
        save()
    }

    func changeQueue(_ change: (inout MediaTrackRetryQueue) -> Void) {
        change(&data.queue)
        save()
    }

    func dismissPrompt(mediaID: Int64) {
        data.promptDismissed.insert(mediaID)
        save()
    }

    func dismissCatchUp(mediaID: Int64, progress: Int) {
        data.catchUpDismissed[String(mediaID)] = progress
        save()
    }

    func catchUpDismissed(mediaID: Int64) -> Int? {
        data.catchUpDismissed[String(mediaID)]
    }

    private func save() {
        guard let defaults, let encoded = try? JSONEncoder().encode(data) else { return }
        defaults.set(encoded, forKey: Self.key)
    }
}
