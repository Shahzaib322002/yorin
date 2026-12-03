import Foundation

/// The merge of several devices' media snapshots, with the manga merge's rules: per field the
/// latest change wins (ties broken the same way everywhere), so the result does not depend on the
/// order the snapshots come in and merging a result again changes nothing.
public struct MediaSyncMergeResult: Hashable, Sendable {
    public var snapshot: MediaSyncSnapshot
    /// Media categories made separately on two devices under the same name are one category.
    public var categoryAliases: [String: String]
}

public enum MediaSyncMerge {
    public static func merge(_ snapshots: [MediaSyncSnapshot]) -> MediaSyncMergeResult {
        let (categories, aliases) = SyncMerge.mergeCategories(snapshots.flatMap(\.categories))
        var media: [MediaSyncKey: MediaSyncEntry] = [:]
        for entry in snapshots.flatMap(\.media) {
            media[entry.key] = media[entry.key].map { merge($0, entry) } ?? normalized(entry)
        }
        let merged = media.values
            .map { entry in
                var entry = entry
                entry.categories.value = Set(entry.categories.value.map { aliases[$0] ?? $0 }).sorted()
                return entry
            }
            .sorted { $0.key < $1.key }
        return MediaSyncMergeResult(
            snapshot: MediaSyncSnapshot(categories: categories, media: merged),
            categoryAliases: aliases
        )
    }

    static func merge(_ lhs: MediaSyncEntry, _ rhs: MediaSyncEntry) -> MediaSyncEntry {
        // Details from whichever side last changed its library state (the larger title on a tie).
        let rhsDetails = rhs.library.updatedAt > lhs.library.updatedAt
            || (rhs.library.updatedAt == lhs.library.updatedAt && rhs.title > lhs.title)
        var result = rhsDetails ? rhs : lhs
        let other = rhsDetails ? lhs : rhs
        result.externalIDs = result.externalIDs.merging(other.externalIDs) { mine, _ in mine }
        result.library = lhs.library.merged(with: rhs.library)
        result.episodeFlags = lhs.episodeFlags.merged(with: rhs.episodeFlags)
        result.viewerFlags = lhs.viewerFlags.merged(with: rhs.viewerFlags)
        result.categories = lhs.categories.merged(with: rhs.categories)
        result.tracks = mergeTracks(lhs.tracks + rhs.tracks)
        result.episodes = mergeEpisodes(lhs.episodes + rhs.episodes)
        return result
    }

    static func normalized(_ entry: MediaSyncEntry) -> MediaSyncEntry {
        var entry = entry
        entry.tracks = mergeTracks(entry.tracks)
        entry.episodes = mergeEpisodes(entry.episodes)
        return entry
    }

    static func mergeTracks(_ all: [MediaSyncTrack]) -> [MediaSyncTrack] {
        var byTracker: [Int: MediaSyncTrack] = [:]
        for track in all {
            guard let existing = byTracker[track.trackerID] else {
                byTracker[track.trackerID] = track
                continue
            }
            byTracker[track.trackerID] = MediaSyncTrack(
                trackerID: track.trackerID,
                link: existing.link.merged(with: track.link),
                status: existing.status.merged(with: track.status),
                score: existing.score.merged(with: track.score),
                progress: existing.progress.merged(with: track.progress),
                dates: existing.dates.merged(with: track.dates),
                deleted: existing.deleted.merged(with: track.deleted)
            )
        }
        return byTracker.values.sorted { $0.trackerID < $1.trackerID }
    }

    static func mergeEpisodes(_ all: [MediaSyncEpisode]) -> [MediaSyncEpisode] {
        var byURL: [String: MediaSyncEpisode] = [:]
        for episode in all {
            guard var existing = byURL[episode.url] else {
                byURL[episode.url] = episode
                continue
            }
            existing.info = existing.info ?? episode.info
            existing.seen = existing.seen.merged(with: episode.seen)
            existing.bookmark = existing.bookmark.merged(with: episode.bookmark)
            let position = existing.position.merged(with: episode.position)
            existing.positionDevice = positionDevice(existing, episode, merged: position)
            existing.position = position
            existing.durationMs = max(existing.durationMs, episode.durationMs)
            existing.lastSeen = max(existing.lastSeen, episode.lastSeen)
            // Watch time per device only grows; the largest is the best estimate without counting
            // the same watching twice.
            existing.watchMs = max(existing.watchMs, episode.watchMs)
            existing.historyCleared = max(existing.historyCleared, episode.historyCleared)
            byURL[episode.url] = existing
        }
        return byURL.values.sorted { $0.url < $1.url }
    }

    /// The device behind the merged position: the one whose position won. On a tie a known device
    /// beats an unknown one and the smaller ID breaks a clash, so every device picks the same.
    static func positionDevice(
        _ lhs: MediaSyncEpisode,
        _ rhs: MediaSyncEpisode,
        merged: Stamped<Int>
    ) -> SyncPositionDevice? {
        let left = lhs.position
        let right = rhs.position
        if left.updatedAt != right.updatedAt {
            return left.updatedAt > right.updatedAt ? lhs.positionDevice : rhs.positionDevice
        }
        if left.value != right.value {
            return merged.value == left.value ? lhs.positionDevice : rhs.positionDevice
        }
        switch (lhs.positionDevice, rhs.positionDevice) {
        case let (first?, second?): return first.id <= second.id ? first : second
        case let (first?, nil): return first
        case let (nil, second?): return second
        case (nil, nil): return nil
        }
    }
}
