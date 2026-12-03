import Foundation
import GRDB

/// What applying other devices' media changes did here.
public struct MediaSyncApplyReport: Codable, Hashable, Sendable {
    /// Entries in another device's library that were not on this one.
    public var mediaAdded = 0
    /// Library membership, categories and flags.
    public var mediaChanged = 0
    public var episodesChanged = 0
    public var categoriesChanged = 0
    public var tracksChanged = 0

    public init() {}

    public var total: Int {
        mediaAdded + mediaChanged + episodesChanged + categoriesChanged + tracksChanged
    }
}

public struct MediaSyncOutcome: Sendable {
    public var report: MediaSyncApplyReport
    /// This device's media state after the merge, to publish.
    public var snapshot: MediaSyncSnapshot
}

/// An entry's most recent watch position on any device: the episode whose position last changed.
public struct WatchPositionInfo: Hashable, Sendable {
    public var episodeID: Int64
    public var episodeName: String
    public var episodeNumber: Double
    public var positionMs: Int64
    public var durationMs: Int64
    public var seen: Bool
    /// When the position was set, in milliseconds.
    public var updatedAt: Millis
    /// The other device that set it; nil when it was this device or the device is unknown.
    public var device: SyncPositionDevice?

    public init(
        episodeID: Int64,
        episodeName: String,
        episodeNumber: Double,
        positionMs: Int64,
        durationMs: Int64,
        seen: Bool,
        updatedAt: Millis,
        device: SyncPositionDevice?
    ) {
        self.episodeID = episodeID
        self.episodeName = episodeName
        self.episodeNumber = episodeNumber
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.seen = seen
        self.updatedAt = updatedAt
        self.device = device
    }
}

public extension AppDatabase {
    /// This device's media state, as it would be published.
    func mediaSyncSnapshot(device: SyncPositionDevice? = nil) async throws -> MediaSyncSnapshot {
        try await writer.read { try MediaSyncLocalState.read($0, device: device).snapshot }
    }

    /// Merges other devices' media snapshots into the database in one transaction and returns the
    /// merged state to publish. Changes land with the other devices' times (the triggers are
    /// suppressed), so they are not published again as new local changes.
    func applyMediaSync(_ remotes: [MediaSyncSnapshot], device: SyncPositionDevice? = nil) async throws
        -> MediaSyncOutcome {
        try await writer.write { db in
            let local = try MediaSyncLocalState.read(db, device: device)
            let merged = MediaSyncMerge.merge([local.snapshot] + remotes)
            try db.execute(sql: "UPDATE sync_flags SET suppress = 1 WHERE id = 1")
            var applier = MediaSyncApplier(db: db, local: local)
            try applier.apply(merged)
            try db.execute(sql: "UPDATE sync_flags SET suppress = 0 WHERE id = 1")
            return try MediaSyncOutcome(
                report: applier.report,
                snapshot: MediaSyncLocalState.read(db, device: device).snapshot
            )
        }
    }

    /// The entry's latest watch position across devices, from the sync change times. The device
    /// is set only when another device set it (for "Continue at 12:31 · iPad").
    func latestWatchPosition(mediaID: Int64) async throws -> WatchPositionInfo? {
        try await writer.read { db in
            guard let row = try Row.fetchOne(db, sql: """
            SELECT e._id, e.name, e.episode_number, e.position_ms, e.duration_ms, e.seen, s.updated_at,
                d.device_id, d.device_name, d.updated_at AS device_at
            FROM media_episode e
            JOIN media m ON m._id = e.media_id
            JOIN media_sync_changes s ON s.entity = 'episode' AND s.field = 'position'
                AND s.key = m.source_id || char(10) || m.url || char(10) || e.url
            LEFT JOIN media_sync_position_devices d ON d.key = s.key
            WHERE e.media_id = ?
            ORDER BY s.updated_at DESC
            LIMIT 1
            """, arguments: [mediaID]) else { return nil }
            let stamp: Millis = row["updated_at"]
            let deviceID: String? = row["device_id"]
            let entry = deviceID.map { id in
                SyncPositionSchema.Entry(
                    device: id.isEmpty ? nil : SyncPositionDevice(id: id, name: row["device_name"]),
                    updatedAt: row["device_at"]
                )
            }
            return WatchPositionInfo(
                episodeID: row["_id"],
                episodeName: row["name"],
                episodeNumber: row["episode_number"],
                positionMs: row["position_ms"],
                durationMs: row["duration_ms"],
                seen: row["seen"],
                updatedAt: stamp,
                device: SyncPositionSchema.device(entry: entry, stamp: stamp, local: nil)
            )
        }
    }
}

/// Writes a media merge result into the database where it differs, with the merged times as the
/// change times.
struct MediaSyncApplier {
    let db: Database
    var local: MediaSyncLocalState
    var report = MediaSyncApplyReport()

    mutating func apply(_ result: MediaSyncMergeResult) throws {
        try applyAliases(result.categoryAliases)
        for category in result.snapshot.categories {
            try apply(category)
        }
        let localMedia = Dictionary(local.snapshot.media.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in result.snapshot.media {
            try apply(entry, local: localMedia[entry.key])
        }
    }

    private func stamp(_ time: Millis, _ entity: String, _ key: String, _ field: String) throws {
        guard time > 0, time > local.stamps[entity, key, field] else { return }
        try db.execute(
            sql: """
            INSERT INTO media_sync_changes(entity, key, field, updated_at) VALUES (?, ?, ?, ?)
            ON CONFLICT(entity, key, field) DO UPDATE SET updated_at = MAX(updated_at, excluded.updated_at)
            """,
            arguments: [entity, key, field, time]
        )
    }

    // MARK: Categories

    private mutating func applyAliases(_ aliases: [String: String]) throws {
        for (alias, canonical) in aliases.sorted(by: { $0.key < $1.key }) {
            guard let id = local.categoryIDs[alias], local.categoryIDs[canonical] == nil else { continue }
            try db.execute(sql: "UPDATE media_category SET sync_uuid = ? WHERE _id = ?", arguments: [canonical, id])
            try db.execute(
                sql: "DELETE FROM media_sync_changes WHERE entity = 'category' AND key = ?",
                arguments: [canonical]
            )
            try db.execute(
                sql: "UPDATE media_sync_changes SET key = ? WHERE entity = 'category' AND key = ?",
                arguments: [canonical, alias]
            )
            local.categoryIDs[canonical] = id
            local.categoryIDs[alias] = nil
        }
    }

    private mutating func apply(_ category: SyncCategory) throws {
        let id = category.id
        if category.deleted.value {
            if let rowID = local.categoryIDs[id] {
                try db.execute(sql: "DELETE FROM media_category WHERE _id = ?", arguments: [rowID])
                local.categoryIDs[id] = nil
                report.categoriesChanged += 1
            }
            try stamp(category.deleted.updatedAt, "category", id, "deleted")
            return
        }
        if let rowID = local.categoryIDs[id] {
            let row = try Row.fetchOne(
                db,
                sql: "SELECT name, sort, flags FROM media_category WHERE _id = ?",
                arguments: [
                    rowID,
                ]
            )
            let name: String? = row?["name"]
            let order: Int? = row?["sort"]
            let flags: Int? = row?["flags"]
            if name != category.name.value || order != category.order.value || flags != category.flags.value {
                try db.execute(
                    sql: "UPDATE media_category SET name = ?, sort = ?, flags = ? WHERE _id = ?",
                    arguments: [category.name.value, category.order.value, category.flags.value, rowID]
                )
                report.categoriesChanged += 1
            }
        } else {
            try db.execute(
                sql: "INSERT INTO media_category (name, sort, flags, sync_uuid) VALUES (?, ?, ?, ?)",
                arguments: [category.name.value, category.order.value, category.flags.value, id]
            )
            local.categoryIDs[id] = db.lastInsertedRowID
            report.categoriesChanged += 1
        }
        try stamp(category.name.updatedAt, "category", id, "name")
        try stamp(category.order.updatedAt, "category", id, "order")
        try stamp(category.flags.updatedAt, "category", id, "flags")
        try stamp(category.deleted.updatedAt, "category", id, "deleted")
    }

    // MARK: Entries

    private mutating func apply(_ entry: MediaSyncEntry, local current: MediaSyncEntry?) throws {
        let key = entry.key.stored
        guard let (mediaID, everything) = try localID(for: entry) else { return }
        guard everything else {
            try applyEpisodes(entry.episodes, mediaID: mediaID, key: key)
            return
        }
        var changed = false
        let library = entry.library.value
        if current?.library.value != library || current?.episodeFlags.value != entry.episodeFlags.value
            || current?.viewerFlags.value != entry.viewerFlags.value {
            try db.execute(
                sql: "UPDATE media SET favorite = ?, date_added = ?, episode_flags = ?, viewer_flags = ? WHERE _id = ?",
                arguments: [
                    library.favorite, library.dateAdded, entry.episodeFlags.value, entry.viewerFlags.value, mediaID,
                ]
            )
            changed = current != nil
        }
        try stamp(entry.library.updatedAt, "media", key, "favorite")
        try stamp(entry.episodeFlags.updatedAt, "media", key, "episodeFlags")
        try stamp(entry.viewerFlags.updatedAt, "media", key, "viewerFlags")
        if try applyCategories(entry.categories.value, mediaID: mediaID), current != nil {
            changed = true
        }
        try stamp(entry.categories.updatedAt, "media", key, "categories")
        try applyExternalIDs(entry.externalIDs, mediaID: mediaID)
        if changed {
            report.mediaChanged += 1
        }
        for track in entry.tracks {
            try apply(
                track,
                mediaID: mediaID,
                key: key,
                local: current?.tracks.first { $0.trackerID == track.trackerID }
            )
        }
        try applyEpisodes(entry.episodes, mediaID: mediaID, key: key)
    }

    /// The entry's row here, and whether to take everything about it or only watch state. An
    /// entry missing here is created only if another device has it in its library.
    private mutating func localID(for entry: MediaSyncEntry) throws -> (Int64, Bool)? {
        if let id = local.mediaIDs[entry.key] {
            return (id, true)
        }
        if let id = try Int64.fetchOne(
            db,
            sql: "SELECT _id FROM media WHERE source_id = ? AND url = ?",
            arguments: [entry.key.source, entry.key.url]
        ) {
            return (id, entry.library.value.favorite)
        }
        guard entry.library.value.favorite else { return nil }
        var record = MediaRecord(
            kind: MediaKind(rawValue: entry.kind) ?? .anime,
            sourceID: entry.key.source,
            url: entry.key.url,
            title: entry.title.isEmpty ? entry.key.url : entry.title
        )
        record.thumbnailURL = entry.thumbnailURL
        record.backgroundURL = entry.backgroundURL
        record.year = entry.year
        record.favorite = true
        record.dateAdded = entry.library.value.dateAdded
        record.episodeFlags = entry.episodeFlags.value
        record.viewerFlags = entry.viewerFlags.value
        try record.insert(db)
        guard let id = record.id else { return nil }
        report.mediaAdded += 1
        return (id, true)
    }

    /// Adds external ids this device doesn't know yet; ids it has are kept.
    private func applyExternalIDs(_ ids: [String: String], mediaID: Int64) throws {
        for (provider, value) in ids.sorted(by: { $0.key < $1.key }) where !value.isEmpty {
            try db.execute(
                sql: "INSERT OR IGNORE INTO media_external_id (media_id, provider, value) VALUES (?, ?, ?)",
                arguments: [mediaID, provider, value]
            )
        }
    }

    private func applyCategories(_ ids: [String], mediaID: Int64) throws -> Bool {
        let wanted = Set(ids.compactMap { local.categoryIDs[$0] })
        let current = try Set(Int64.fetchAll(
            db,
            sql: "SELECT category_id FROM media_categories WHERE media_id = ?",
            arguments: [mediaID]
        ))
        guard wanted != current else { return false }
        try db.execute(sql: "DELETE FROM media_categories WHERE media_id = ?", arguments: [mediaID])
        for categoryID in wanted.sorted() {
            try db.execute(
                sql: "INSERT INTO media_categories (media_id, category_id) VALUES (?, ?)",
                arguments: [mediaID, categoryID]
            )
        }
        return true
    }

    // MARK: Tracking

    private mutating func apply(
        _ track: MediaSyncTrack,
        mediaID: Int64,
        key: String,
        local entry: MediaSyncTrack?
    ) throws {
        let trackKey = "\(key)\n\(track.trackerID)"
        if track.deleted.value {
            try db.execute(
                sql: "DELETE FROM media_track WHERE media_id = ? AND tracker_id = ?",
                arguments: [mediaID, track.trackerID]
            )
            if db.changesCount > 0 {
                report.tracksChanged += 1
            }
        } else if entry == nil || entry?.deleted.value == true || entry?.link.value != track.link.value
            || entry?.status.value != track.status.value || entry?.score.value != track.score.value
            || entry?.progress.value != track.progress.value || entry?.dates.value != track.dates.value {
            let link = track.link.value
            let dates = track.dates.value
            var record = MediaTrackRecord(mediaID: mediaID, trackerID: track.trackerID, remoteID: link.remoteID)
            record.libraryID = link.libraryID
            record.title = link.title
            record.remoteURL = link.url
            record.totalEpisodes = link.totalEpisodes
            record.isPrivate = link.isPrivate
            record.status = track.status.value
            record.score = track.score.value
            record.lastEpisodeSeen = track.progress.value
            record.startDate = Millis(dates.first ?? 0)
            record.finishDate = Millis(dates.count > 1 ? dates[1] : 0)
            // One record per tracker: the table replaces an existing one.
            try record.insert(db)
            report.tracksChanged += 1
        }
        try stamp(track.link.updatedAt, "track", trackKey, "link")
        try stamp(track.status.updatedAt, "track", trackKey, "status")
        try stamp(track.score.updatedAt, "track", trackKey, "score")
        try stamp(track.progress.updatedAt, "track", trackKey, "progress")
        try stamp(track.dates.updatedAt, "track", trackKey, "dates")
        try stamp(track.deleted.updatedAt, "track", trackKey, "deleted")
    }

    // MARK: Episodes

    /// An episode not here yet is created from its synced details, so its state and history
    /// arrive now (`date_fetch` = 0: it never shows as new in Updates).
    private mutating func applyEpisodes(_ episodes: [MediaSyncEpisode], mediaID: Int64, key: String) throws {
        guard !episodes.isEmpty else { return }
        try createMissingEpisodes(episodes, mediaID: mediaID)
        let rows = try Row.fetchAll(db, sql: """
        SELECT e._id, e.url, e.seen, e.bookmark, e.position_ms, e.duration_ms, h._id AS history_id,
            h.last_seen, h.watch_duration_ms
        FROM media_episode e LEFT JOIN media_history h ON h.episode_id = e._id
        WHERE e.media_id = ?
        """, arguments: [mediaID])
        var byURL: [String: Row] = [:]
        for row in rows {
            let url: String = row["url"]
            byURL[url] = byURL[url] ?? row
        }
        for episode in episodes {
            guard let row = byURL[episode.url] else { continue }
            let id: Int64 = row["_id"]
            var changed = false
            let seen: Bool = row["seen"]
            let bookmark: Bool = row["bookmark"]
            let position: Int64 = row["position_ms"]
            let duration: Int64 = row["duration_ms"]
            let wantedDuration = max(duration, episode.durationMs)
            if seen != episode.seen.value || bookmark != episode.bookmark.value
                || position != Int64(episode.position.value) || duration != wantedDuration {
                try db.execute(
                    sql: """
                    UPDATE media_episode SET seen = ?, bookmark = ?, position_ms = ?, duration_ms = ? WHERE _id = ?
                    """,
                    arguments: [episode.seen.value, episode.bookmark.value, episode.position.value, wantedDuration, id]
                )
                changed = seen != episode.seen.value || bookmark != episode.bookmark.value
                    || position != Int64(episode.position.value)
            }
            if try applyHistory(episode, row: row, episodeID: id) {
                changed = true
            }
            if changed {
                report.episodesChanged += 1
            }
            let episodeKey = "\(key)\n\(episode.url)"
            try recordPositionDevice(episode, key: episodeKey)
            try stamp(episode.seen.updatedAt, "episode", episodeKey, "seen")
            try stamp(episode.bookmark.updatedAt, "episode", episodeKey, "bookmark")
            try stamp(episode.position.updatedAt, "episode", episodeKey, "position")
            try stamp(episode.historyCleared, "episode", episodeKey, "historyCleared")
        }
    }

    /// Another device's newer position: remember which device, so this one can say so.
    private func recordPositionDevice(_ episode: MediaSyncEpisode, key: String) throws {
        guard episode.position.updatedAt > local.stamps["episode", key, "position"] else { return }
        let device = episode.positionDevice
        try db.execute(
            sql: """
            INSERT INTO media_sync_position_devices(key, device_id, device_name, updated_at) VALUES (?, ?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET device_id = excluded.device_id, device_name = excluded.device_name,
                updated_at = excluded.updated_at
            """,
            arguments: [key, device?.id ?? "", device?.name ?? "", episode.position.updatedAt]
        )
    }

    private func createMissingEpisodes(_ episodes: [MediaSyncEpisode], mediaID: Int64) throws {
        let existing = try Set(String.fetchAll(
            db,
            sql: "SELECT url FROM media_episode WHERE media_id = ?",
            arguments: [mediaID]
        ))
        for episode in episodes where !existing.contains(episode.url) {
            guard let info = episode.info else { continue }
            var record = MediaEpisodeRecord(
                mediaID: mediaID,
                url: episode.url,
                name: info.name,
                episodeNumber: info.number,
                sourceOrder: info.sourceOrder
            )
            record.seasonNumber = info.season
            record.dateUpload = info.dateUpload
            try record.insert(db)
        }
    }

    private func applyHistory(_ episode: MediaSyncEpisode, row: Row, episodeID: Int64) throws -> Bool {
        let historyID: Int64? = row["history_id"]
        guard episode.hasHistory else {
            guard historyID != nil else { return false }
            try db.execute(sql: "DELETE FROM media_history WHERE episode_id = ?", arguments: [episodeID])
            return true
        }
        let lastSeen: Millis = row["last_seen"] ?? 0
        let watchMs: Millis = row["watch_duration_ms"] ?? 0
        guard historyID == nil || lastSeen != episode.lastSeen || watchMs != episode.watchMs else { return false }
        try db.execute(
            sql: """
            INSERT INTO media_history (episode_id, last_seen, watch_duration_ms) VALUES (?, ?, ?)
            ON CONFLICT(episode_id) DO UPDATE SET
                last_seen = excluded.last_seen,
                watch_duration_ms = excluded.watch_duration_ms
            """,
            arguments: [episodeID, episode.lastSeen, episode.watchMs]
        )
        return true
    }
}
