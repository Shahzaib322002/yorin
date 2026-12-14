import Foundation
import GRDB

/// This device's side of a novel sync: its novel snapshot, and where each synced thing lives in the
/// database. The novel twin of `MediaSyncLocalState`.
struct NovelSyncLocalState {
    var snapshot = NovelSyncSnapshot()
    var novelIDs: [NovelSyncKey: Int64] = [:]
    var categoryIDs: [String: Int64] = [:]
    var stamps = SyncStamps()
    /// Locators another device set, by chapter key.
    var positions: [String: SyncPositionSchema.Entry] = [:]
    /// This device, for the locators set here; nil leaves them unlabelled.
    var device: SyncPositionDevice?

    static func read(_ db: Database, device: SyncPositionDevice? = nil) throws -> NovelSyncLocalState {
        var state = NovelSyncLocalState()
        state.device = device
        state.stamps = try readStamps(db)
        state.positions = try readPositions(db)
        state.snapshot.categories = try state.readCategories(db)
        state.snapshot.novels = try state.readNovels(db)
        return state
    }

    static func readStamps(_ db: Database) throws -> SyncStamps {
        var stamps = SyncStamps()
        let rows = try Row.fetchCursor(db, sql: "SELECT entity, key, field, updated_at FROM novel_sync_changes")
        while let row = try rows.next() {
            stamps.set(row["updated_at"], entity: row["entity"], key: row["key"], field: row["field"])
        }
        return stamps
    }

    static func readPositions(_ db: Database) throws -> [String: SyncPositionSchema.Entry] {
        var entries: [String: SyncPositionSchema.Entry] = [:]
        for row in try Row.fetchAll(
            db,
            sql: "SELECT key, device_id, device_name, updated_at FROM novel_sync_position_devices"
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
        for row in try Row.fetchAll(db, sql: "SELECT _id, name, sort, flags, sync_uuid FROM novel_category") {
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

    /// A cover that is a web address; a local file path never syncs.
    private static func remoteCover(_ url: String?) -> String? {
        guard let url = url?.trimmingCharacters(in: .whitespaces), !url.isEmpty else { return nil }
        if url.hasPrefix("/") || url.hasPrefix("~") || url.lowercased().hasPrefix("file:") {
            return nil
        }
        return url
    }

    private mutating func readNovels(_ db: Database) throws -> [NovelSyncEntry] {
        let rows = try Row.fetchAll(db, sql: """
        SELECT n._id, n.source_id, n.url, n.kind, n.title, n.author, n.cover_url,
            n.favorite, n.date_added, n.chapter_flags, n.viewer_flags
        FROM novel n
        WHERE n.favorite = 1
            OR EXISTS (SELECT 1 FROM novel_chapter c JOIN novel_history h ON h.chapter_id = c._id
                WHERE c.novel_id = n._id)
            OR (n.source_id || char(10) || n.url) IN (SELECT key FROM novel_sync_changes WHERE entity = 'novel')
        """)
        var memberships: [Int64: [String]] = [:]
        for row in try Row.fetchAll(db, sql: """
        SELECT nc.novel_id, c.sync_uuid FROM novel_categories nc JOIN novel_category c ON c._id = nc.category_id
        """) {
            memberships[row["novel_id"], default: []].append(row["sync_uuid"])
        }
        var externalIDs: [Int64: [String: String]] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT novel_id, provider, value FROM novel_external_id") {
            externalIDs[row["novel_id"], default: [:]][row["provider"]] = row["value"]
        }
        let tracks = try Dictionary(grouping: NovelTrackRecord.fetchAll(db), by: \.novelID)
        let chapters = try readChapters(db)
        let tombstones = trackTombstones()

        var novels: [NovelSyncEntry] = []
        for row in rows {
            let id: Int64 = row["_id"]
            let key = NovelSyncKey(source: row["source_id"], url: row["url"])
            let stored = key.stored
            novelIDs[key] = id
            var entry = NovelSyncEntry(key: key)
            entry.kind = row["kind"]
            entry.title = row["title"]
            let author: String? = row["author"]
            entry.author = author.flatMap { $0.isEmpty ? nil : $0 }
            entry.thumbnailURL = Self.remoteCover(row["cover_url"])
            entry.externalIDs = externalIDs[id] ?? [:]
            entry.library = Stamped(
                SyncLibraryState(favorite: row["favorite"], dateAdded: row["date_added"]),
                at: stamps["novel", stored, "favorite"]
            )
            entry.chapterFlags = Stamped(row["chapter_flags"], at: stamps["novel", stored, "chapterFlags"])
            entry.viewerFlags = Stamped(row["viewer_flags"], at: stamps["novel", stored, "viewerFlags"])
            entry.categories = Stamped((memberships[id] ?? []).sorted(), at: stamps["novel", stored, "categories"])
            entry.tracks = self.tracks(tracks[id] ?? [], removed: tombstones[stored] ?? [:], key: stored)
            entry.chapters = chapters[id] ?? []
            novels.append(entry)
        }
        return novels.sorted { $0.key < $1.key }
    }

    private func tracks(_ records: [NovelTrackRecord], removed: [Int: Millis], key: String) -> [MediaSyncTrack] {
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
                        totalEpisodes: record.totalChapters,
                        isPrivate: record.isPrivate
                    ),
                    at: stamps["track", stored, "link"]
                ),
                status: Stamped(record.status, at: stamps["track", stored, "status"]),
                score: Stamped(record.score, at: stamps["track", stored, "score"]),
                progress: Stamped(record.lastChapterRead, at: stamps["track", stored, "progress"]),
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

    /// Tracker entries removed here, by novel key and tracker.
    private func trackTombstones() -> [String: [Int: Millis]] {
        var result: [String: [Int: Millis]] = [:]
        for (key, fields) in stamps.entries["track"] ?? [:] {
            guard let deleted = fields["deleted"], let split = key.lastIndex(of: "\n"),
                  let trackerID = Int(key[key.index(after: split)...]) else { continue }
            result[String(key[..<split]), default: [:]][trackerID] = deleted
        }
        return result
    }

    /// Chapters with any state worth syncing: read, bookmarked, started, in history, or changed.
    /// Chapters nobody touched are not synced; each device lists those from the source itself.
    private func readChapters(_ db: Database) throws -> [Int64: [NovelSyncChapter]] {
        let rows = try Row.fetchCursor(db, sql: """
        SELECT c.novel_id, c.url, c.name, c.number, c.volume, c.date_upload, c.read, c.bookmark, c.locator,
            c.progress, n.source_id, n.url AS novel_url, h.last_read, h.read_duration_ms
        FROM novel_chapter c
        JOIN novel n ON n._id = c.novel_id
        LEFT JOIN novel_history h ON h.chapter_id = c._id
        WHERE c.read = 1 OR c.bookmark = 1 OR c.locator IS NOT NULL OR c.progress > 0 OR h._id IS NOT NULL
            OR EXISTS (SELECT 1 FROM novel_sync_changes s WHERE s.entity = 'chapter'
                AND s.key = n.source_id || char(10) || n.url || char(10) || c.url)
        """)
        var result: [Int64: [NovelSyncChapter]] = [:]
        while let row = try rows.next() {
            let url: String = row["url"]
            let source: Int64 = row["source_id"]
            let novelURL: String = row["novel_url"]
            let key = "\(source)\n\(novelURL)\n\(url)"
            var chapter = NovelSyncChapter(url: url)
            chapter.info = NovelSyncChapterInfo(
                name: row["name"],
                number: row["number"],
                volume: AppDatabase.novelVolumeName(row["volume"]),
                dateUpload: row["date_upload"]
            )
            chapter.read = Stamped(row["read"], at: stamps["chapter", key, "read"])
            chapter.bookmark = Stamped(row["bookmark"], at: stamps["chapter", key, "bookmark"])
            let locator: String? = row["locator"]
            chapter.locator = Stamped(
                NovelSyncLocator(locator: locator ?? "", progress: row["progress"]),
                at: stamps["chapter", key, "locator"]
            )
            chapter.locatorDevice = SyncPositionSchema.device(
                entry: positions[key],
                stamp: chapter.locator.updatedAt,
                local: device
            )
            chapter.lastRead = row["last_read"] ?? 0
            chapter.readMs = row["read_duration_ms"] ?? 0
            chapter.historyCleared = stamps["chapter", key, "historyCleared"]
            result[row["novel_id"], default: []].append(chapter)
        }
        return result.mapValues { $0.sorted { $0.url < $1.url } }
    }
}
