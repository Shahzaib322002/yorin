import Foundation
import GRDB

/// This device's side of a media sync: its media snapshot, and where each synced thing lives in
/// the database. The media twin of `SyncLocalState`.
struct MediaSyncLocalState {
    var snapshot = MediaSyncSnapshot()
    var mediaIDs: [MediaSyncKey: Int64] = [:]
    var categoryIDs: [String: Int64] = [:]
    var stamps = SyncStamps()
    /// Positions another device set, by episode key.
    var positions: [String: SyncPositionSchema.Entry] = [:]
    /// This device, for the positions set here; nil leaves them unlabelled.
    var device: SyncPositionDevice?

    static func read(_ db: Database, device: SyncPositionDevice? = nil) throws -> MediaSyncLocalState {
        var state = MediaSyncLocalState()
        state.device = device
        state.stamps = try readStamps(db)
        state.positions = try readPositions(db)
        state.snapshot.categories = try state.readCategories(db)
        state.snapshot.media = try state.readMedia(db)
        return state
    }

    static func readStamps(_ db: Database) throws -> SyncStamps {
        var stamps = SyncStamps()
        let rows = try Row.fetchCursor(db, sql: "SELECT entity, key, field, updated_at FROM media_sync_changes")
        while let row = try rows.next() {
            stamps.set(row["updated_at"], entity: row["entity"], key: row["key"], field: row["field"])
        }
        return stamps
    }

    static func readPositions(_ db: Database) throws -> [String: SyncPositionSchema.Entry] {
        var entries: [String: SyncPositionSchema.Entry] = [:]
        for row in try Row.fetchAll(
            db,
            sql: "SELECT key, device_id, device_name, updated_at FROM media_sync_position_devices"
        ) {
            let id: String = row["device_id"]
            entries[row["key"]] = SyncPositionSchema.Entry(
                device: id.isEmpty ? nil : SyncPositionDevice(id: id, name: row["device_name"]),
                updatedAt: row["updated_at"]
            )
        }
        return entries
    }

    private mutating func readCategories(_ db: Database) throws -> [SyncCategory] {
        var categories: [SyncCategory] = []
        for row in try Row.fetchAll(db, sql: "SELECT _id, name, sort, flags, sync_uuid FROM media_category") {
            let id: String = row["sync_uuid"]
            categoryIDs[id] = row["_id"]
            categories.append(SyncCategory(
                id: id,
                name: Stamped(row["name"], at: stamps["category", id, "name"]),
                order: Stamped(row["sort"], at: stamps["category", id, "order"]),
                flags: Stamped(row["flags"], at: stamps["category", id, "flags"]),
                deleted: Stamped(false, at: stamps["category", id, "deleted"])
            ))
        }
        for (id, fields) in stamps.entries["category"] ?? [:] where categoryIDs[id] == nil {
            guard let deleted = fields["deleted"] else { continue }
            categories.append(SyncCategory(id: id, name: Stamped(""), deleted: Stamped(true, at: deleted)))
        }
        return categories.sorted { $0.id < $1.id }
    }

    private mutating func readMedia(_ db: Database) throws -> [MediaSyncEntry] {
        let rows = try Row.fetchAll(db, sql: """
        SELECT m._id, m.source_id, m.url, m.kind, m.title, m.thumbnail_url, m.background_url, m.year,
            m.favorite, m.date_added, m.episode_flags, m.viewer_flags
        FROM media m
        WHERE m.favorite = 1
            OR EXISTS (SELECT 1 FROM media_episode e JOIN media_history h ON h.episode_id = e._id
                WHERE e.media_id = m._id)
            OR (m.source_id || char(10) || m.url) IN (SELECT key FROM media_sync_changes WHERE entity = 'media')
        """)
        var memberships: [Int64: [String]] = [:]
        for row in try Row.fetchAll(db, sql: """
        SELECT mc.media_id, c.sync_uuid FROM media_categories mc JOIN media_category c ON c._id = mc.category_id
        """) {
            memberships[row["media_id"], default: []].append(row["sync_uuid"])
        }
        var externalIDs: [Int64: [String: String]] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT media_id, provider, value FROM media_external_id") {
            externalIDs[row["media_id"], default: [:]][row["provider"]] = row["value"]
        }
        let tracks = try Dictionary(grouping: MediaTrackRecord.fetchAll(db), by: \.mediaID)
        let episodes = try readEpisodes(db)
        let tombstones = trackTombstones()

        var media: [MediaSyncEntry] = []
        for row in rows {
            let id: Int64 = row["_id"]
            let key = MediaSyncKey(source: row["source_id"], url: row["url"])
            let stored = key.stored
            mediaIDs[key] = id
            var entry = MediaSyncEntry(key: key)
            entry.kind = row["kind"]
            entry.title = row["title"]
            entry.thumbnailURL = row["thumbnail_url"]
            entry.backgroundURL = row["background_url"]
            entry.year = row["year"]
            entry.externalIDs = externalIDs[id] ?? [:]
            entry.library = Stamped(
                SyncLibraryState(favorite: row["favorite"], dateAdded: row["date_added"]),
                at: stamps["media", stored, "favorite"]
            )
            entry.episodeFlags = Stamped(row["episode_flags"], at: stamps["media", stored, "episodeFlags"])
            entry.viewerFlags = Stamped(row["viewer_flags"], at: stamps["media", stored, "viewerFlags"])
            entry.categories = Stamped((memberships[id] ?? []).sorted(), at: stamps["media", stored, "categories"])
            entry.tracks = self.tracks(tracks[id] ?? [], removed: tombstones[stored] ?? [:], key: stored)
            entry.episodes = episodes[id] ?? []
            media.append(entry)
        }
        return media.sorted { $0.key < $1.key }
    }

    private func tracks(_ records: [MediaTrackRecord], removed: [Int: Millis], key: String) -> [MediaSyncTrack] {
        var tracks = records.map { record in
            let stored = "\(key)\n\(record.trackerID)"
            return MediaSyncTrack(
                trackerID: record.trackerID,
                link: Stamped(
                    MediaSyncTrackLink(
                        remoteID: record.remoteID,
                        libraryID: record.libraryID,
                        title: record.title,
                        url: record.remoteURL,
                        totalEpisodes: record.totalEpisodes,
                        isPrivate: record.isPrivate
                    ),
                    at: stamps["track", stored, "link"]
                ),
                status: Stamped(record.status, at: stamps["track", stored, "status"]),
                score: Stamped(record.score, at: stamps["track", stored, "score"]),
                progress: Stamped(record.lastEpisodeSeen, at: stamps["track", stored, "progress"]),
                dates: Stamped([Int(record.startDate), Int(record.finishDate)], at: stamps["track", stored, "dates"]),
                deleted: Stamped(false, at: stamps["track", stored, "deleted"])
            )
        }
        let present = Set(tracks.map(\.trackerID))
        for (trackerID, deleted) in removed where !present.contains(trackerID) {
            tracks.append(MediaSyncTrack(
                trackerID: trackerID,
                link: Stamped(MediaSyncTrackLink(remoteID: 0, title: "")),
                deleted: Stamped(true, at: deleted)
            ))
        }
        return tracks.sorted { $0.trackerID < $1.trackerID }
    }

    /// Tracker entries removed here, by media key and tracker.
    private func trackTombstones() -> [String: [Int: Millis]] {
        var result: [String: [Int: Millis]] = [:]
        for (key, fields) in stamps.entries["track"] ?? [:] {
            guard let deleted = fields["deleted"], let split = key.lastIndex(of: "\n"),
                  let trackerID = Int(key[key.index(after: split)...]) else { continue }
            result[String(key[..<split]), default: [:]][trackerID] = deleted
        }
        return result
    }

    /// Episodes with any state worth syncing: seen, bookmarked, started, in history, or changed
    /// (an explicit "unseen" is a change too). Episodes nobody touched are not synced; each
    /// device lists those from the source itself.
    private func readEpisodes(_ db: Database) throws -> [Int64: [MediaSyncEpisode]] {
        let rows = try Row.fetchCursor(db, sql: """
        SELECT e.media_id, e.url, e.name, e.episode_number, e.season_number, e.source_order, e.date_upload,
            e.seen, e.bookmark, e.position_ms, e.duration_ms, m.source_id, m.url AS media_url,
            h.last_seen, h.watch_duration_ms
        FROM media_episode e
        JOIN media m ON m._id = e.media_id
        LEFT JOIN media_history h ON h.episode_id = e._id
        WHERE e.seen = 1 OR e.bookmark = 1 OR e.position_ms > 0 OR h._id IS NOT NULL
            OR EXISTS (SELECT 1 FROM media_sync_changes s WHERE s.entity = 'episode'
                AND s.key = m.source_id || char(10) || m.url || char(10) || e.url)
        """)
        var result: [Int64: [MediaSyncEpisode]] = [:]
        while let row = try rows.next() {
            let url: String = row["url"]
            let source: Int64 = row["source_id"]
            let mediaURL: String = row["media_url"]
            let key = "\(source)\n\(mediaURL)\n\(url)"
            var episode = MediaSyncEpisode(url: url)
            episode.info = MediaSyncEpisodeInfo(
                name: row["name"],
                number: row["episode_number"],
                season: row["season_number"],
                sourceOrder: row["source_order"],
                dateUpload: row["date_upload"]
            )
            episode.seen = Stamped(row["seen"], at: stamps["episode", key, "seen"])
            episode.bookmark = Stamped(row["bookmark"], at: stamps["episode", key, "bookmark"])
            let position: Int64 = row["position_ms"]
            episode.position = Stamped(Int(position), at: stamps["episode", key, "position"])
            episode.positionDevice = SyncPositionSchema.device(
                entry: positions[key],
                stamp: episode.position.updatedAt,
                local: device
            )
            episode.durationMs = row["duration_ms"]
            episode.lastSeen = row["last_seen"] ?? 0
            episode.watchMs = row["watch_duration_ms"] ?? 0
            episode.historyCleared = stamps["episode", key, "historyCleared"]
            result[row["media_id"], default: []].append(episode)
        }
        return result.mapValues { $0.sorted { $0.url < $1.url } }
    }
}
