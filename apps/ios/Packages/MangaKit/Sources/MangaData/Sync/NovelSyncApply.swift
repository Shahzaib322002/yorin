import Foundation
import GRDB

/// What applying other devices' novel changes did here.
public struct NovelSyncApplyReport: Codable, Hashable, Sendable {
    /// Entries in another device's library that were not on this one.
    public var novelsAdded = 0
    /// Library membership, categories and flags.
    public var novelsChanged = 0
    public var chaptersChanged = 0
    public var categoriesChanged = 0
    public var tracksChanged = 0

    public init() {}

    public var total: Int {
        novelsAdded + novelsChanged + chaptersChanged + categoriesChanged + tracksChanged
    }
}

public struct NovelSyncOutcome: Sendable {
    public var report: NovelSyncApplyReport
    /// This device's novel state after the merge, to publish.
    public var snapshot: NovelSyncSnapshot
}

/// A novel's most recent reading position on any device: the chapter whose locator last changed.
public struct NovelPositionInfo: Hashable, Sendable {
    public var chapterID: Int64
    public var chapterName: String
    public var chapterNumber: Double
    public var progress: Double
    public var read: Bool
    /// When the locator was set, in milliseconds.
    public var updatedAt: Millis
    /// The other device that set it; nil when it was this device or the device is unknown.
    public var device: SyncPositionDevice?
}

public extension AppDatabase {
    /// This device's novel state, as it would be published.
    func novelSyncSnapshot(device: SyncPositionDevice? = nil) async throws -> NovelSyncSnapshot {
        try await writer.read { try NovelSyncLocalState.read($0, device: device).snapshot }
    }

    /// Merges other devices' novel snapshots into the database in one transaction and returns the merged
    /// state to publish. Changes land with the other devices' times (the triggers are suppressed).
    func applyNovelSync(_ remotes: [NovelSyncSnapshot], device: SyncPositionDevice? = nil) async throws
        -> NovelSyncOutcome {
        try await writer.write { db in
            let local = try NovelSyncLocalState.read(db, device: device)
            let merged = NovelSyncMerge.merge([local.snapshot] + remotes)
            try db.execute(sql: "UPDATE sync_flags SET suppress = 1 WHERE id = 1")
            var applier = NovelSyncApplier(db: db, local: local)
            try applier.apply(merged)
            try db.execute(sql: "UPDATE sync_flags SET suppress = 0 WHERE id = 1")
            return try NovelSyncOutcome(
                report: applier.report,
                snapshot: NovelSyncLocalState.read(db, device: device).snapshot
            )
        }
    }

    /// The novel's latest reading position across devices, from the sync change times. The device is set
    /// only when another device set it (for "Continue on iPad · Ch. 48").
    func latestNovelPosition(novelID: Int64) async throws -> NovelPositionInfo? {
        try await writer.read { db in
            guard let row = try Row.fetchOne(db, sql: """
            SELECT c._id, c.name, c.number, c.progress, c.read, s.updated_at,
                d.device_id, d.device_name, d.updated_at AS device_at
            FROM novel_chapter c
            JOIN novel n ON n._id = c.novel_id
            JOIN novel_sync_changes s ON s.entity = 'chapter' AND s.field = 'locator'
                AND s.key = n.source_id || char(10) || n.url || char(10) || c.url
            LEFT JOIN novel_sync_position_devices d ON d.key = s.key
            WHERE c.novel_id = ?
            ORDER BY s.updated_at DESC
            LIMIT 1
            """, arguments: [novelID]) else { return nil }
            let stamp: Millis = row["updated_at"]
            let deviceID: String? = row["device_id"]
            let entry = deviceID.map { id in
                SyncPositionSchema.Entry(
                    device: id.isEmpty ? nil : SyncPositionDevice(id: id, name: row["device_name"]),
                    updatedAt: row["device_at"]
                )
            }
            return NovelPositionInfo(
                chapterID: row["_id"],
                chapterName: row["name"],
                chapterNumber: row["number"],
                progress: row["progress"],
                read: row["read"],
                updatedAt: stamp,
                device: SyncPositionSchema.device(entry: entry, stamp: stamp, local: nil)
            )
        }
    }
}

/// Writes a novel merge result into the database where it differs, with the merged times as the change times.
struct NovelSyncApplier {
    let db: Database
    var local: NovelSyncLocalState
    var report = NovelSyncApplyReport()

    mutating func apply(_ result: NovelSyncMergeResult) throws {
        try applyAliases(result.categoryAliases)
        for category in result.snapshot.categories {
            try apply(category)
        }
        let localNovels = Dictionary(
            local.snapshot.novels.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first }
        )
        for entry in result.snapshot.novels {
            try apply(entry, local: localNovels[entry.key])
        }
    }

    private func stamp(_ time: Millis, _ entity: String, _ key: String, _ field: String) throws {
        guard time > 0, time > local.stamps[entity, key, field] else { return }
        try db.execute(
            sql: """
            INSERT INTO novel_sync_changes(entity, key, field, updated_at) VALUES (?, ?, ?, ?)
            ON CONFLICT(entity, key, field) DO UPDATE SET updated_at = MAX(updated_at, excluded.updated_at)
            """,
            arguments: [entity, key, field, time]
        )
    }

    // MARK: Categories

    private mutating func applyAliases(_ aliases: [String: String]) throws {
        for (alias, canonical) in aliases.sorted(by: { $0.key < $1.key }) {
            guard let id = local.categoryIDs[alias], local.categoryIDs[canonical] == nil else { continue }
            try db.execute(sql: "UPDATE novel_category SET sync_uuid = ? WHERE _id = ?", arguments: [canonical, id])
            try db.execute(
                sql: "DELETE FROM novel_sync_changes WHERE entity = 'category' AND key = ?",
                arguments: [canonical]
            )
            try db.execute(
                sql: "UPDATE novel_sync_changes SET key = ? WHERE entity = 'category' AND key = ?",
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
                try db.execute(sql: "DELETE FROM novel_category WHERE _id = ?", arguments: [rowID])
                local.categoryIDs[id] = nil
                report.categoriesChanged += 1
            }
            try stamp(category.deleted.updatedAt, "category", id, "deleted")
            return
        }
        if let rowID = local.categoryIDs[id] {
            let row = try Row.fetchOne(
                db,
                sql: "SELECT name, sort, flags FROM novel_category WHERE _id = ?",
                arguments: [rowID]
            )
            let name: String? = row?["name"]
            let order: Int? = row?["sort"]
            let flags: Int? = row?["flags"]
            if name != category.name.value || order != category.order.value || flags != category.flags.value {
                try db.execute(
                    sql: "UPDATE novel_category SET name = ?, sort = ?, flags = ? WHERE _id = ?",
                    arguments: [category.name.value, category.order.value, category.flags.value, rowID]
                )
                report.categoriesChanged += 1
            }
        } else {
            try db.execute(
                sql: "INSERT INTO novel_category (name, sort, flags, sync_uuid) VALUES (?, ?, ?, ?)",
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

    private mutating func apply(_ entry: NovelSyncEntry, local current: NovelSyncEntry?) throws {
        let key = entry.key.stored
        guard let (novelID, everything) = try localID(for: entry) else { return }
        guard everything else {
            try applyChapters(entry.chapters, novelID: novelID, key: key)
            return
        }
        var changed = false
        let library = entry.library.value
        if current?.library.value != library || current?.chapterFlags.value != entry.chapterFlags.value
            || current?.viewerFlags.value != entry.viewerFlags.value {
            try db.execute(
                sql: "UPDATE novel SET favorite = ?, date_added = ?, chapter_flags = ?, viewer_flags = ? WHERE _id = ?",
                arguments: [
                    library.favorite, library.dateAdded, entry.chapterFlags.value, entry.viewerFlags.value, novelID,
                ]
            )
            changed = current != nil
        }
        try stamp(entry.library.updatedAt, "novel", key, "favorite")
        try stamp(entry.chapterFlags.updatedAt, "novel", key, "chapterFlags")
        try stamp(entry.viewerFlags.updatedAt, "novel", key, "viewerFlags")
        if try applyCategories(entry.categories.value, novelID: novelID), current != nil {
            changed = true
        }
        try stamp(entry.categories.updatedAt, "novel", key, "categories")
        try applyExternalIDs(entry.externalIDs, novelID: novelID)
        if changed {
            report.novelsChanged += 1
        }
        for track in entry.tracks {
            try apply(
                track,
                novelID: novelID,
                key: key,
                local: current?.tracks.first { $0.trackerID == track.trackerID }
            )
        }
        try applyChapters(entry.chapters, novelID: novelID, key: key)
    }

    /// The entry's row here, and whether to take everything about it or only read state. An entry missing
    /// here is created only if another device has it in its library.
    private mutating func localID(for entry: NovelSyncEntry) throws -> (Int64, Bool)? {
        if let id = local.novelIDs[entry.key] {
            return (id, true)
        }
        if let id = try Int64.fetchOne(
            db,
            sql: "SELECT _id FROM novel WHERE source_id = ? AND url = ?",
            arguments: [entry.key.source, entry.key.url]
        ) {
            return (id, entry.library.value.favorite)
        }
        guard entry.library.value.favorite else { return nil }
        let kind = NovelKind(rawValue: entry.kind) ?? .web
        var record = NovelRecord(
            kind: kind,
            sourceID: entry.key.source,
            url: entry.key.url,
            title: entry.title.isEmpty ? entry.key.url : entry.title
        )
        record.author = entry.author
        record.coverURL = entry.thumbnailURL
        record.favorite = true
        record.dateAdded = entry.library.value.dateAdded
        record.chapterFlags = entry.chapterFlags.value
        record.viewerFlags = entry.viewerFlags.value
        if kind == .book, entry.key.url.hasPrefix("sha256:") {
            record.fileSHA256 = String(entry.key.url.dropFirst("sha256:".count))
        }
        try record.insert(db)
        guard let id = record.id else { return nil }
        report.novelsAdded += 1
        return (id, true)
    }

    /// Adds external ids this device doesn't know yet; ids it has are kept.
    private func applyExternalIDs(_ ids: [String: String], novelID: Int64) throws {
        for (provider, value) in ids.sorted(by: { $0.key < $1.key }) where !value.isEmpty {
            try db.execute(
                sql: "INSERT OR IGNORE INTO novel_external_id (novel_id, provider, value) VALUES (?, ?, ?)",
                arguments: [novelID, provider, value]
            )
        }
    }

    private func applyCategories(_ ids: [String], novelID: Int64) throws -> Bool {
        let wanted = Set(ids.compactMap { local.categoryIDs[$0] })
        let current = try Set(Int64.fetchAll(
            db,
            sql: "SELECT category_id FROM novel_categories WHERE novel_id = ?",
            arguments: [novelID]
        ))
        guard wanted != current else { return false }
        try db.execute(sql: "DELETE FROM novel_categories WHERE novel_id = ?", arguments: [novelID])
        for categoryID in wanted.sorted() {
            try db.execute(
                sql: "INSERT INTO novel_categories (novel_id, category_id) VALUES (?, ?)",
                arguments: [novelID, categoryID]
            )
        }
        return true
    }

    // MARK: Tracking

    private mutating func apply(
        _ track: MediaSyncTrack,
        novelID: Int64,
        key: String,
        local entry: MediaSyncTrack?
    ) throws {
        let trackKey = "\(key)\n\(track.trackerID)"
        if track.deleted.value {
            try db.execute(
                sql: "DELETE FROM novel_track WHERE novel_id = ? AND tracker_id = ?",
                arguments: [novelID, track.trackerID]
            )
            if db.changesCount > 0 {
                report.tracksChanged += 1
            }
        } else if entry == nil || entry?.deleted.value == true || entry?.link.value != track.link.value
            || entry?.status.value != track.status.value || entry?.score.value != track.score.value
            || entry?.progress.value != track.progress.value || entry?.dates.value != track.dates.value {
            let link = track.link.value
            let dates = track.dates.value
            var record = NovelTrackRecord(novelID: novelID, trackerID: track.trackerID, remoteID: link.remoteID)
            record.libraryID = link.libraryID
            record.title = link.title
            record.remoteURL = link.url
            record.totalChapters = link.totalEpisodes
            record.isPrivate = link.isPrivate
            record.status = track.status.value
            record.score = track.score.value
            record.lastChapterRead = track.progress.value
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

    // MARK: Chapters

    /// A chapter not here yet is created from its synced details, so its state and history arrive now
    /// (`date_fetch` = 0: it never shows as new in Updates), at the end of the list until the source's
    /// next refresh orders it.
    private mutating func applyChapters(_ chapters: [NovelSyncChapter], novelID: Int64, key: String) throws {
        guard !chapters.isEmpty else { return }
        try createMissingChapters(chapters, novelID: novelID)
        let rows = try Row.fetchAll(db, sql: """
        SELECT c._id, c.url, c.read, c.bookmark, c.locator, c.progress, h._id AS history_id,
            h.last_read, h.read_duration_ms
        FROM novel_chapter c LEFT JOIN novel_history h ON h.chapter_id = c._id
        WHERE c.novel_id = ?
        """, arguments: [novelID])
        var byURL: [String: Row] = [:]
        for row in rows {
            let url: String = row["url"]
            byURL[url] = byURL[url] ?? row
        }
        for chapter in chapters {
            guard let row = byURL[chapter.url] else { continue }
            let id: Int64 = row["_id"]
            let chapterKey = "\(key)\n\(chapter.url)"
            var changed = false
            let read: Bool = row["read"]
            let bookmark: Bool = row["bookmark"]
            let storedLocator: String? = row["locator"]
            let progress: Double = row["progress"]
            let wanted = chapter.locator.value
            let wantedLocator = wanted.locator.isEmpty ? nil : wanted.locator
            let locatorDiffers = storedLocator != wantedLocator || progress != wanted.progress
            if read != chapter.read.value || bookmark != chapter.bookmark.value || locatorDiffers {
                // The locator's time is the chapter's `last_read`: it decides which locator wins in a backup.
                let lastRead = locatorDiffers ? chapter.locator.updatedAt : 0
                try db.execute(
                    sql: """
                    UPDATE novel_chapter SET read = ?, bookmark = ?, locator = ?, progress = ?,
                        last_read = MAX(last_read, ?) WHERE _id = ?
                    """,
                    arguments: [
                        chapter.read.value, chapter.bookmark.value, wantedLocator, wanted.progress, lastRead, id,
                    ]
                )
                changed = true
            }
            if try applyHistory(chapter, row: row, chapterID: id) {
                changed = true
            }
            if changed {
                report.chaptersChanged += 1
            }
            try recordLocatorDevice(chapter, key: chapterKey)
            try stamp(chapter.read.updatedAt, "chapter", chapterKey, "read")
            try stamp(chapter.bookmark.updatedAt, "chapter", chapterKey, "bookmark")
            try stamp(chapter.locator.updatedAt, "chapter", chapterKey, "locator")
            try stamp(chapter.historyCleared, "chapter", chapterKey, "historyCleared")
        }
    }

    /// Another device's newer locator: remember which device, so this one can say so.
    private func recordLocatorDevice(_ chapter: NovelSyncChapter, key: String) throws {
        guard chapter.locator.updatedAt > local.stamps["chapter", key, "locator"] else { return }
        let device = chapter.locatorDevice
        try db.execute(
            sql: """
            INSERT INTO novel_sync_position_devices(key, device_id, device_name, updated_at) VALUES (?, ?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET device_id = excluded.device_id, device_name = excluded.device_name,
                updated_at = excluded.updated_at
            """,
            arguments: [key, device?.id ?? "", device?.name ?? "", chapter.locator.updatedAt]
        )
    }

    private func createMissingChapters(_ chapters: [NovelSyncChapter], novelID: Int64) throws {
        let existing = try Set(String.fetchAll(
            db,
            sql: "SELECT url FROM novel_chapter WHERE novel_id = ?",
            arguments: [novelID]
        ))
        for chapter in chapters where !existing.contains(chapter.url) {
            guard let info = chapter.info else { continue }
            var record = NovelChapterRecord(
                novelID: novelID,
                url: chapter.url,
                name: info.name,
                number: info.number,
                volume: AppDatabase.novelVolumeNumber(info.volume)
            )
            record.sourceOrder = try Int.fetchOne(
                db,
                sql: "SELECT COALESCE(MAX(source_order) + 1, 0) FROM novel_chapter WHERE novel_id = ?",
                arguments: [novelID]
            ) ?? 0
            record.dateUpload = info.dateUpload
            try record.insert(db)
        }
    }

    private func applyHistory(_ chapter: NovelSyncChapter, row: Row, chapterID: Int64) throws -> Bool {
        let historyID: Int64? = row["history_id"]
        guard chapter.hasHistory else {
            guard historyID != nil else { return false }
            try db.execute(sql: "DELETE FROM novel_history WHERE chapter_id = ?", arguments: [chapterID])
            return true
        }
        let lastRead: Millis = row["last_read"] ?? 0
        let readMs: Millis = row["read_duration_ms"] ?? 0
        guard historyID == nil || lastRead != chapter.lastRead || readMs != chapter.readMs else { return false }
        try db.execute(
            sql: """
            INSERT INTO novel_history (chapter_id, last_read, read_duration_ms) VALUES (?, ?, ?)
            ON CONFLICT(chapter_id) DO UPDATE SET
                last_read = excluded.last_read,
                read_duration_ms = excluded.read_duration_ms
            """,
            arguments: [chapterID, chapter.lastRead, chapter.readMs]
        )
        return true
    }
}
