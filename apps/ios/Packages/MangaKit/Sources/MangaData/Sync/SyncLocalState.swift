import Foundation
import GRDB

/// `sync_changes`, by entity, key and field.
struct SyncStamps {
    private(set) var entries: [String: [String: [String: Millis]]] = [:]

    subscript(entity: String, key: String, field: String) -> Millis {
        entries[entity]?[key]?[field] ?? 0
    }

    mutating func set(_ time: Millis, entity: String, key: String, field: String) {
        entries[entity, default: [:]][key, default: [:]][field] = time
    }

    static func read(_ db: Database) throws -> SyncStamps {
        var stamps = SyncStamps()
        let rows = try Row.fetchCursor(db, sql: "SELECT entity, key, field, updated_at FROM sync_changes")
        while let row = try rows.next() {
            stamps.set(row["updated_at"], entity: row["entity"], key: row["key"], field: row["field"])
        }
        return stamps
    }
}

/// This device's side of a sync: its snapshot, and where each synced thing lives in the
/// database.
struct SyncLocalState {
    var snapshot = SyncSnapshot()
    var mangaIDs: [SyncMangaKey: Int64] = [:]
    var categoryIDs: [String: Int64] = [:]
    var stamps = SyncStamps()
    /// Positions another device set, by chapter key.
    var positions: [String: SyncPositionSchema.Entry] = [:]
    /// This device, for the reading positions set here; nil leaves them unlabelled.
    var device: SyncPositionDevice?

    static func read(_ db: Database, device: SyncPositionDevice? = nil) throws -> SyncLocalState {
        var state = SyncLocalState()
        state.device = device
        state.stamps = try SyncStamps.read(db)
        state.positions = try SyncPositionSchema.read(db)
        state.snapshot.categories = try state.readCategories(db)
        state.snapshot.manga = try state.readManga(db)
        return state
    }

    private mutating func readCategories(_ db: Database) throws -> [SyncCategory] {
        var categories: [SyncCategory] = []
        let rows = try Row.fetchAll(
            db,
            sql: "SELECT _id, name, sort, flags, manga_order, sync_uuid FROM categories WHERE sync_uuid IS NOT NULL"
        )
        for row in rows {
            let id: String = row["sync_uuid"]
            categoryIDs[id] = row["_id"]
            categories.append(SyncCategory(
                id: id,
                name: Stamped(row["name"], at: stamps["category", id, "name"]),
                order: Stamped(row["sort"], at: stamps["category", id, "order"]),
                flags: Stamped(row["flags"], at: stamps["category", id, "flags"]),
                sort: Stamped(SyncCategory.syncedSort(row["manga_order"]), at: stamps["category", id, "sort"]),
                deleted: Stamped(false, at: stamps["category", id, "deleted"])
            ))
        }
        for (id, fields) in stamps.entries["category"] ?? [:] where categoryIDs[id] == nil {
            guard let deleted = fields["deleted"] else { continue }
            categories.append(SyncCategory(id: id, name: Stamped(""), deleted: Stamped(true, at: deleted)))
        }
        return categories.sorted { $0.id < $1.id }
    }

    private mutating func readManga(_ db: Database) throws -> [SyncManga] {
        let rows = try Row.fetchAll(db, sql: """
        SELECT m._id, m.source, m.url, m.title, m.author, m.artist, m.genre, m.status, m.thumbnail_url,
            m.favorite, m.date_added, m.viewer, m.chapter_flags, m.filtered_scanlators,
            s.name AS source_name
        FROM mangas m LEFT JOIN sources s ON s._id = m.source
        WHERE m.favorite = 1
            OR EXISTS (SELECT 1 FROM chapters c JOIN history h ON h.history_chapter_id = c._id WHERE c.manga_id = m._id)
            OR (m.source || char(10) || m.url) IN (SELECT key FROM sync_changes WHERE entity = 'manga')
        """)
        let custom = try Dictionary(
            MangaCustomInfo.fetchAll(db).map { ($0.mangaID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var memberships: [Int64: [String]] = [:]
        for row in try Row.fetchAll(db, sql: """
        SELECT mc.manga_id, c.sync_uuid FROM mangas_categories mc JOIN categories c ON c._id = mc.category_id
        WHERE c.sync_uuid IS NOT NULL
        """) {
            memberships[row["manga_id"], default: []].append(row["sync_uuid"])
        }
        let tracks = try Dictionary(grouping: TrackRecord.fetchAll(db), by: \.mangaID)
        let chapters = try readChapters(db)
        let trackTombstones = trackTombstones()

        var manga: [SyncManga] = []
        for row in rows {
            let id: Int64 = row["_id"]
            let info = custom[id]
            var entry = entry(row, sourceDetails: info)
            mangaIDs[entry.key] = id
            let stored = entry.key.stored
            entry.categories = Stamped((memberships[id] ?? []).sorted(), at: stamps["manga", stored, "categories"])
            entry.customInfo = Stamped(info.map(Self.customInfo), at: stamps["manga", stored, "custom"])
            entry.tracks = self.tracks(tracks[id] ?? [], removed: trackTombstones[stored] ?? [:], key: stored)
            entry.chapters = chapters[id] ?? []
            manga.append(entry)
        }
        return manga.sorted { $0.key < $1.key }
    }

    /// A manga's details and its own settings. The details are the source's: edits travel
    /// separately, as `customInfo`.
    private func entry(_ row: Row, sourceDetails info: MangaCustomInfo?) -> SyncManga {
        let key = SyncMangaKey(source: row["source"], url: row["url"])
        let stored = key.stored
        var entry = SyncManga(key: key)
        if let info {
            entry.title = info.sourceTitle
            entry.author = info.sourceAuthor
            entry.artist = info.sourceArtist
            entry.genre = info.sourceGenre
            entry.status = info.sourceStatus
        } else {
            entry.title = row["title"]
            entry.author = row["author"]
            entry.artist = row["artist"]
            entry.genre = row["genre"]
            entry.status = row["status"]
        }
        entry.thumbnailURL = row["thumbnail_url"]
        entry.sourceName = row["source_name"]
        entry.library = Stamped(
            SyncLibraryState(favorite: row["favorite"], dateAdded: row["date_added"] ?? 0),
            at: stamps["manga", stored, "favorite"]
        )
        entry.viewerFlags = Stamped(row["viewer"], at: stamps["manga", stored, "viewer"])
        entry.chapterFlags = Stamped(row["chapter_flags"], at: stamps["manga", stored, "chapterFlags"])
        entry.excludedScanlators = Stamped(
            ScanlatorFilter.decode(row["filtered_scanlators"]).sorted(),
            at: stamps["manga", stored, SyncSchema.scanlatorsField]
        )
        return entry
    }

    /// Tracker entries, and the ones removed here (by tracker) as tombstones.
    private func tracks(_ records: [TrackRecord], removed: [Int: Millis], key: String) -> [SyncTrack] {
        var tracks = records.map { track(from: $0, key: key) }
        let present = Set(tracks.map(\.syncID))
        for (syncID, deleted) in removed where !present.contains(syncID) {
            tracks.append(SyncTrack(
                syncID: syncID,
                link: Stamped(SyncTrackLink(mediaID: 0, title: "")),
                deleted: Stamped(true, at: deleted)
            ))
        }
        return tracks.sorted { $0.syncID < $1.syncID }
    }

    static func customInfo(_ info: MangaCustomInfo) -> SyncCustomInfo {
        SyncCustomInfo(
            title: info.title,
            author: info.author,
            artist: info.artist,
            description: info.description,
            genre: info.genre,
            status: info.status
        )
    }

    private func track(from record: TrackRecord, key: String) -> SyncTrack {
        let stored = "\(key)\n\(record.syncID)"
        return SyncTrack(
            syncID: record.syncID,
            link: Stamped(
                SyncTrackLink(
                    mediaID: record.mediaID,
                    libraryID: record.libraryID,
                    title: record.title,
                    url: record.trackingURL,
                    totalChapters: record.totalChapters,
                    isPrivate: record.isPrivate
                ),
                at: stamps["track", stored, "link"]
            ),
            status: Stamped(record.status, at: stamps["track", stored, "status"]),
            score: Stamped(record.score, at: stamps["track", stored, "score"]),
            progress: Stamped(record.lastChapterRead, at: stamps["track", stored, "progress"]),
            deleted: Stamped(false, at: stamps["track", stored, "deleted"])
        )
    }

    /// Tracker entries removed here, by manga key and tracker.
    private func trackTombstones() -> [String: [Int: Millis]] {
        var result: [String: [Int: Millis]] = [:]
        for (key, fields) in stamps.entries["track"] ?? [:] {
            guard let deleted = fields["deleted"], let split = key.lastIndex(of: "\n"),
                  let syncID = Int(key[key.index(after: split)...]) else { continue }
            result[String(key[..<split]), default: [:]][syncID] = deleted
        }
        return result
    }

    /// A chapter's fetch time if it arrived as an update (after the manga was added), the only
    /// kind Recents shows. Only chapters already published for their state carry it, which
    /// keeps the files small: new chapters nobody has opened yet are not synced, and each
    /// device finds those itself on its next library update.
    static func updateFetchTime(fetched: Millis, added: Millis) -> Millis? {
        fetched > added ? fetched : nil
    }

    /// Chapters with any state worth syncing: read, bookmarked, started, in history, or
    /// changed (an explicit "unread" is a change too).
    private func readChapters(_ db: Database) throws -> [Int64: [SyncChapter]] {
        let rows = try Row.fetchCursor(db, sql: """
        SELECT c.manga_id, c.url, c.name, c.chapter_number, c.scanlator, c.date_upload, c.source_order,
            c.date_fetch, m.date_added,
            c.read, c.bookmark, c.last_page_read, m.source, m.url AS manga_url,
            h.history_last_read, h.history_time_read
        FROM chapters c
        JOIN mangas m ON m._id = c.manga_id
        LEFT JOIN history h ON h.history_chapter_id = c._id
        WHERE c.read = 1 OR c.bookmark = 1 OR c.last_page_read > 0 OR h.history_id IS NOT NULL
            OR EXISTS (SELECT 1 FROM sync_changes s WHERE s.entity = 'chapter'
                AND s.key = m.source || char(10) || m.url || char(10) || c.url)
        """)
        var result: [Int64: [SyncChapter]] = [:]
        while let row = try rows.next() {
            let url: String = row["url"]
            let source: Int64 = row["source"]
            let mangaURL: String = row["manga_url"]
            let key = "\(source)\n\(mangaURL)\n\(url)"
            var chapter = SyncChapter(url: url)
            chapter.info = SyncChapterInfo(
                name: row["name"],
                number: row["chapter_number"],
                scanlator: row["scanlator"],
                dateUpload: row["date_upload"],
                sourceOrder: row["source_order"],
                dateFetch: Self.updateFetchTime(fetched: row["date_fetch"], added: row["date_added"])
            )
            chapter.read = Stamped(row["read"], at: stamps["chapter", key, "read"])
            chapter.bookmark = Stamped(row["bookmark"], at: stamps["chapter", key, "bookmark"])
            chapter.lastPageRead = Stamped(row["last_page_read"], at: stamps["chapter", key, "lastPage"])
            chapter.lastPageDevice = SyncPositionSchema.device(
                entry: positions[key],
                stamp: chapter.lastPageRead.updatedAt,
                local: device
            )
            chapter.lastRead = row["history_last_read"] ?? 0
            chapter.timeRead = row["history_time_read"] ?? 0
            chapter.historyCleared = stamps["chapter", key, "historyCleared"]
            result[row["manga_id"], default: []].append(chapter)
        }
        return result.mapValues { $0.sorted { $0.url < $1.url } }
    }
}
