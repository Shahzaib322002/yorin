import Foundation
import GRDB
import MangaCore

/// What applying other devices' changes did here.
public struct SyncApplyReport: Codable, Hashable, Sendable {
    /// Manga in another device's library that were not on this one.
    public var mangaAdded = 0
    /// Library membership, categories, reader settings and edited details.
    public var mangaChanged = 0
    public var chaptersChanged = 0
    public var categoriesChanged = 0
    public var tracksChanged = 0

    public init() {}

    public var total: Int {
        mangaAdded + mangaChanged + chaptersChanged + categoriesChanged + tracksChanged
    }
}

public struct SyncOutcome: Sendable {
    public var report: SyncApplyReport
    /// This device's state after the merge, to publish to the others.
    public var snapshot: SyncSnapshot
}

public extension AppDatabase {
    /// This device's state, as it would be published. `device` labels the reading positions
    /// set here.
    func syncSnapshot(device: SyncPositionDevice? = nil) async throws -> SyncSnapshot {
        try await writer.read { try SyncLocalState.read($0, device: device).snapshot }
    }

    /// Merges other devices' snapshots into the database, in one transaction, and returns the
    /// merged state to publish. Applying the same snapshots again changes nothing. `device` is
    /// this one, for the reading positions set here.
    func applySync(_ remotes: [SyncSnapshot], device: SyncPositionDevice? = nil) async throws -> SyncOutcome {
        try await writer.write { db in
            let local = try SyncLocalState.read(db, device: device)
            let merged = SyncMerge.merge([local.snapshot] + remotes)
            try db.execute(sql: "UPDATE sync_flags SET suppress = 1 WHERE id = 1")
            var applier = SyncApplier(db: db, local: local)
            try applier.apply(merged)
            try db.execute(sql: "UPDATE sync_flags SET suppress = 0 WHERE id = 1")
            return try SyncOutcome(
                report: applier.report,
                snapshot: SyncLocalState.read(db, device: device).snapshot
            )
        }
    }
}

/// Writes a merge result into the database where it differs, with the merged times as the
/// change times, so this device then publishes the same times rather than "now".
struct SyncApplier {
    let db: Database
    var local: SyncLocalState
    var report = SyncApplyReport()

    mutating func apply(_ result: SyncMergeResult) throws {
        try applyAliases(result.categoryAliases)
        for category in result.snapshot.categories {
            try apply(category)
        }
        let localManga = Dictionary(local.snapshot.manga.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        for manga in result.snapshot.manga {
            try apply(manga, local: localManga[manga.key])
        }
    }

    private func stamp(_ time: Millis, _ entity: String, _ key: String, _ field: String) throws {
        guard time > 0, time > local.stamps[entity, key, field] else { return }
        try db.execute(
            sql: """
            INSERT INTO sync_changes(entity, key, field, updated_at) VALUES (?, ?, ?, ?)
            ON CONFLICT(entity, key, field) DO UPDATE SET updated_at = MAX(updated_at, excluded.updated_at)
            """,
            arguments: [entity, key, field, time]
        )
    }

    // MARK: Categories

    /// A category another device made under the same name takes over this one's ID.
    private mutating func applyAliases(_ aliases: [String: String]) throws {
        for (alias, canonical) in aliases.sorted(by: { $0.key < $1.key }) {
            guard let id = local.categoryIDs[alias], local.categoryIDs[canonical] == nil else { continue }
            try db.execute(sql: "UPDATE categories SET sync_uuid = ? WHERE _id = ?", arguments: [canonical, id])
            try db.execute(
                sql: "DELETE FROM sync_changes WHERE entity = 'category' AND key = ?",
                arguments: [canonical]
            )
            try db.execute(
                sql: "UPDATE sync_changes SET key = ? WHERE entity = 'category' AND key = ?",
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
                try db.execute(sql: "DELETE FROM categories WHERE _id = ?", arguments: [rowID])
                local.categoryIDs[id] = nil
                report.categoriesChanged += 1
            }
            try stamp(category.deleted.updatedAt, "category", id, "deleted")
            return
        }
        if let rowID = local.categoryIDs[id] {
            let row = try Row.fetchOne(
                db,
                sql: "SELECT name, sort, flags, manga_order FROM categories WHERE _id = ?",
                arguments: [rowID]
            )
            let name: String? = row?["name"]
            let order: Int? = row?["sort"]
            let flags: Int? = row?["flags"]
            let mangaOrder: String = row?["manga_order"] ?? ""
            // A manual order stays unless another device picked a sort since.
            let sortChanged = SyncCategory.syncedSort(mangaOrder) != category.sort.value
            if name != category.name.value || order != category.order.value || flags != category.flags.value
                || sortChanged {
                try db.execute(
                    sql: "UPDATE categories SET name = ?, sort = ?, flags = ?, manga_order = ? WHERE _id = ?",
                    arguments: [
                        category.name.value, category.order.value, category.flags.value,
                        sortChanged ? category.sort.value : mangaOrder, rowID,
                    ]
                )
                report.categoriesChanged += 1
            }
        } else {
            try db.execute(
                sql: "INSERT INTO categories (name, sort, flags, manga_order, sync_uuid) VALUES (?, ?, ?, ?, ?)",
                arguments: [category.name.value, category.order.value, category.flags.value, category.sort.value, id]
            )
            local.categoryIDs[id] = db.lastInsertedRowID
            report.categoriesChanged += 1
        }
        try stamp(category.name.updatedAt, "category", id, "name")
        try stamp(category.order.updatedAt, "category", id, "order")
        try stamp(category.flags.updatedAt, "category", id, "flags")
        try stamp(category.sort.updatedAt, "category", id, "sort")
        try stamp(category.deleted.updatedAt, "category", id, "deleted")
    }

    // MARK: Manga

    private mutating func apply(_ manga: SyncManga, local entry: SyncManga?) throws {
        let key = manga.key.stored
        guard let (mangaID, everything) = try localID(for: manga) else { return }
        guard everything else {
            try applyChapters(manga.chapters, mangaID: mangaID, key: key)
            return
        }
        var changed = false
        let library = manga.library.value
        if entry?.library.value != library || entry?.viewerFlags.value != manga.viewerFlags.value
            || entry?.chapterFlags.value != manga.chapterFlags.value {
            try db.execute(
                sql: "UPDATE mangas SET favorite = ?, date_added = ?, viewer = ?, chapter_flags = ? WHERE _id = ?",
                arguments: [
                    library.favorite, library.dateAdded, manga.viewerFlags.value, manga.chapterFlags.value, mangaID,
                ]
            )
            changed = entry != nil
        }
        try stamp(manga.library.updatedAt, "manga", key, "favorite")
        try stamp(manga.viewerFlags.updatedAt, "manga", key, "viewer")
        try stamp(manga.chapterFlags.updatedAt, "manga", key, "chapterFlags")
        if try applyExcludedScanlators(manga, local: entry, mangaID: mangaID), entry != nil {
            changed = true
        }

        if try applyCategories(manga.categories.value, mangaID: mangaID), entry != nil {
            changed = true
        }
        try stamp(manga.categories.updatedAt, "manga", key, "categories")

        if entry.flatMap(\.customInfo.value) != manga.customInfo.value {
            try applyCustomInfo(manga.customInfo.value, mangaID: mangaID)
            changed = entry != nil
        }
        try stamp(manga.customInfo.updatedAt, "manga", key, "custom")
        if changed {
            report.mangaChanged += 1
        }

        for track in manga.tracks {
            try apply(track, mangaID: mangaID, key: key, local: entry?.tracks.first { $0.syncID == track.syncID })
        }
        try applyChapters(manga.chapters, mangaID: mangaID, key: key)
    }

    /// The manga's row here, and whether to take everything about it or only reading state.
    /// A manga missing here is created only if another device has it in its library.
    private mutating func localID(for manga: SyncManga) throws -> (Int64, Bool)? {
        if let id = local.mangaIDs[manga.key] {
            return (id, true)
        }
        if let id = try Int64.fetchOne(
            db,
            sql: "SELECT _id FROM mangas WHERE source = ? AND url = ?",
            arguments: [manga.key.source, manga.key.url]
        ) {
            // Here but not published (not in the library, never read): only reading state is
            // taken, unless another device has it in its library.
            return (id, manga.library.value.favorite)
        }
        guard manga.library.value.favorite, let id = try insertStub(manga) else { return nil }
        report.mangaAdded += 1
        return (id, true)
    }

    private func insertStub(_ manga: SyncManga) throws -> Int64? {
        var record = MangaRecord(source: manga.key.source, manga: SManga(
            url: manga.key.url,
            title: manga.title.isEmpty ? manga.key.url : manga.title,
            artist: manga.artist,
            author: manga.author,
            genre: manga.genre,
            status: MangaStatus(rawValue: manga.status) ?? .unknown,
            thumbnailURL: manga.thumbnailURL,
            // Details and chapters come from the source when the manga is opened or updated.
            initialized: false
        ))
        record.favorite = manga.library.value.favorite
        record.dateAdded = manga.library.value.dateAdded
        record.viewerFlags = manga.viewerFlags.value
        record.chapterFlags = manga.chapterFlags.value
        record.excludedScanlators = Set(manga.excludedScanlators.value)
        try record.insert(db)
        if let name = manga.sourceName, !name.isEmpty {
            try db.execute(
                sql: "INSERT OR IGNORE INTO sources (_id, name, lang) VALUES (?, ?, '')",
                arguments: [manga.key.source, name]
            )
        }
        return record.id
    }

    /// Takes the hidden scanlators (last change wins, as merged); returns whether they changed.
    private func applyExcludedScanlators(_ manga: SyncManga, local entry: SyncManga?, mangaID: Int64) throws -> Bool {
        let wanted = manga.excludedScanlators
        var changed = false
        if entry?.excludedScanlators.value != wanted.value {
            try db.execute(
                sql: "UPDATE mangas SET filtered_scanlators = ? WHERE _id = ?",
                arguments: [ScanlatorFilter.encode(Set(wanted.value)), mangaID]
            )
            changed = true
        }
        try stamp(wanted.updatedAt, "manga", manga.key.stored, SyncSchema.scanlatorsField)
        return changed
    }

    /// Returns whether the manga's categories changed.
    private func applyCategories(_ ids: [String], mangaID: Int64) throws -> Bool {
        let wanted = Set(ids.compactMap { local.categoryIDs[$0] })
        let current = try Set(Int64.fetchAll(
            db,
            sql: "SELECT category_id FROM mangas_categories WHERE manga_id = ?",
            arguments: [mangaID]
        ))
        guard wanted != current else { return false }
        try db.execute(sql: "DELETE FROM mangas_categories WHERE manga_id = ?", arguments: [mangaID])
        for categoryID in wanted.sorted() {
            try db.execute(
                sql: "INSERT INTO mangas_categories (manga_id, category_id) VALUES (?, ?)",
                arguments: [mangaID, categoryID]
            )
        }
        return true
    }

    private func applyCustomInfo(_ edits: SyncCustomInfo?, mangaID: Int64) throws {
        guard var manga = try MangaRecord.fetchOne(db, key: mangaID) else { return }
        let existing = try MangaCustomInfo.fetchOne(db, key: mangaID)
        existing?.restoreSource(to: &manga)
        if let edits {
            var info = existing ?? MangaCustomInfo(mangaID: mangaID, source: manga, edit: MangaInfoEdit())
            info.title = edits.title
            info.author = edits.author
            info.artist = edits.artist
            info.description = edits.description
            info.genre = edits.genre
            info.status = edits.status
            try info.save(db)
            info.applyEdits(to: &manga)
        } else {
            try existing?.delete(db)
        }
        try manga.update(db)
    }

    // MARK: Tracking

    private mutating func apply(_ track: SyncTrack, mangaID: Int64, key: String, local entry: SyncTrack?) throws {
        let trackKey = "\(key)\n\(track.syncID)"
        if track.deleted.value {
            try db.execute(
                sql: "DELETE FROM manga_sync WHERE manga_id = ? AND sync_id = ?",
                arguments: [mangaID, track.syncID]
            )
            if db.changesCount > 0 {
                report.tracksChanged += 1
            }
        } else if entry == nil || entry?.deleted.value == true || entry?.link.value != track.link.value
            || entry?.status.value != track.status.value || entry?.score.value != track.score.value
            || entry?.progress.value != track.progress.value {
            let link = track.link.value
            var record = try TrackRecord
                .filter(TrackRecord.CodingKeys.mangaID == mangaID && TrackRecord.CodingKeys.syncID == track.syncID)
                .fetchOne(db)
                ?? TrackRecord(mangaID: mangaID, syncID: track.syncID, mediaID: link.mediaID, title: link.title)
            record.mediaID = link.mediaID
            record.libraryID = link.libraryID
            record.title = link.title
            record.trackingURL = link.url
            record.totalChapters = link.totalChapters
            record.isPrivate = link.isPrivate
            record.status = track.status.value
            record.score = track.score.value
            record.lastChapterRead = track.progress.value
            try record.save(db)
            report.tracksChanged += 1
        }
        try stamp(track.link.updatedAt, "track", trackKey, "link")
        try stamp(track.status.updatedAt, "track", trackKey, "status")
        try stamp(track.score.updatedAt, "track", trackKey, "score")
        try stamp(track.progress.updatedAt, "track", trackKey, "progress")
        try stamp(track.deleted.updatedAt, "track", trackKey, "deleted")
    }

    // MARK: Chapters

    /// A chapter not on this device yet is created from its synced details (as a backup restore
    /// does), so its read state and history arrive now. Chapters from older sync files, which
    /// carry no details, are skipped until a refresh from the source adds them.
    private mutating func applyChapters(_ chapters: [SyncChapter], mangaID: Int64, key: String) throws {
        guard !chapters.isEmpty else { return }
        let dateAdded = try Millis.fetchOne(
            db,
            sql: "SELECT date_added FROM mangas WHERE _id = ?",
            arguments: [mangaID]
        ) ?? 0
        try createMissingChapters(chapters, mangaID: mangaID, dateAdded: dateAdded)
        let rows = try Row.fetchAll(db, sql: """
        SELECT c._id, c.url, c.read, c.bookmark, c.last_page_read, c.date_fetch, h.history_id,
            h.history_last_read, h.history_time_read
        FROM chapters c LEFT JOIN history h ON h.history_chapter_id = c._id
        WHERE c.manga_id = ?
        """, arguments: [mangaID])
        var byURL: [String: Row] = [:]
        for row in rows {
            let url: String = row["url"]
            byURL[url] = byURL[url] ?? row
        }
        for chapter in chapters {
            guard let row = byURL[chapter.url] else { continue }
            let id: Int64 = row["_id"]
            var changed = false
            let read: Bool = row["read"]
            let bookmark: Bool = row["bookmark"]
            let lastPage: Int = row["last_page_read"]
            if read != chapter.read.value || bookmark != chapter.bookmark.value
                || lastPage != chapter.lastPageRead.value {
                try db.execute(
                    sql: "UPDATE chapters SET read = ?, bookmark = ?, last_page_read = ? WHERE _id = ?",
                    arguments: [chapter.read.value, chapter.bookmark.value, chapter.lastPageRead.value, id]
                )
                changed = true
            }
            if try applyHistory(chapter, row: row, chapterID: id) {
                changed = true
            }
            try adoptFetchTime(chapter, row: row, chapterID: id, dateAdded: dateAdded)
            if changed {
                report.chaptersChanged += 1
            }
            let chapterKey = "\(key)\n\(chapter.url)"
            try recordPositionDevice(chapter, key: chapterKey)
            try stamp(chapter.read.updatedAt, "chapter", chapterKey, "read")
            try stamp(chapter.bookmark.updatedAt, "chapter", chapterKey, "bookmark")
            try stamp(chapter.lastPageRead.updatedAt, "chapter", chapterKey, "lastPage")
            try stamp(chapter.historyCleared, "chapter", chapterKey, "historyCleared")
        }
    }

    /// Another device's newer position: remember which device, so this one can say so.
    private func recordPositionDevice(_ chapter: SyncChapter, key: String) throws {
        guard chapter.lastPageRead.updatedAt > local.stamps["chapter", key, "lastPage"] else { return }
        try SyncPositionSchema.record(chapter.lastPageDevice, key: key, at: chapter.lastPageRead.updatedAt, db: db)
    }

    private mutating func createMissingChapters(_ chapters: [SyncChapter], mangaID: Int64, dateAdded: Millis) throws {
        let existing = try Set(String.fetchAll(
            db,
            sql: "SELECT url FROM chapters WHERE manga_id = ?",
            arguments: [mangaID]
        ))
        for chapter in chapters where !existing.contains(chapter.url) {
            guard let info = chapter.info else { continue }
            var record = ChapterRecord(
                mangaID: mangaID,
                chapter: SChapter(
                    url: chapter.url,
                    name: info.name,
                    dateUpload: info.dateUpload,
                    chapterNumber: Float(info.number),
                    scanlator: info.scanlator
                ),
                sourceOrder: info.sourceOrder
            )
            // When another device fetched it as an update, so Recents' updates match; else
            // "when added", so synced chapters don't show up as new in Updates.
            record.dateFetch = info.dateFetch ?? dateAdded
            try record.insert(db)
        }
    }

    /// A chapter here only as "came with the manga" (synced, restored or fetched with it) takes
    /// another device's update fetch time, so updates history converges. A real fetch time
    /// here is kept. Not a reading-state change, so not counted in the report.
    private func adoptFetchTime(_ chapter: SyncChapter, row: Row, chapterID: Int64, dateAdded: Millis) throws {
        let local: Millis = row["date_fetch"]
        guard let remote = chapter.info?.dateFetch, remote > dateAdded, local <= dateAdded else { return }
        try db.execute(sql: "UPDATE chapters SET date_fetch = ? WHERE _id = ?", arguments: [remote, chapterID])
    }

    /// Returns whether the chapter's history changed.
    private func applyHistory(_ chapter: SyncChapter, row: Row, chapterID: Int64) throws -> Bool {
        let historyID: Int64? = row["history_id"]
        guard chapter.hasHistory else {
            guard historyID != nil else { return false }
            try db.execute(sql: "DELETE FROM history WHERE history_chapter_id = ?", arguments: [chapterID])
            return true
        }
        let lastRead: Millis = row["history_last_read"] ?? 0
        let timeRead: Millis = row["history_time_read"] ?? 0
        guard historyID == nil || lastRead != chapter.lastRead || timeRead != chapter.timeRead else { return false }
        try db.execute(
            sql: """
            INSERT INTO history (history_chapter_id, history_last_read, history_time_read) VALUES (?, ?, ?)
            ON CONFLICT(history_chapter_id) DO UPDATE SET
                history_last_read = excluded.history_last_read,
                history_time_read = excluded.history_time_read
            """,
            arguments: [chapterID, chapter.lastRead, chapter.timeRead]
        )
        return true
    }
}
