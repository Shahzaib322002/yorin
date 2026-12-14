import Foundation
import GRDB
import MangaCore

/// What applying pulled rows did here.
public struct CloudApplyReport: Codable, Hashable, Sendable {
    /// Titles that were not on this device.
    public var added = 0
    public var library = 0
    public var progress = 0
    public var categories = 0
    /// Rows that won but wait for their title, chapter or episode to be on this device.
    public var pending = 0

    public init() {}

    public var total: Int {
        added + library + progress + categories
    }

    public static func + (lhs: Self, rhs: Self) -> Self {
        var sum = lhs
        sum.added += rhs.added
        sum.library += rhs.library
        sum.progress += rhs.progress
        sum.categories += rhs.categories
        sum.pending = rhs.pending
        return sum
    }
}

/// How much this device holds, for Settings.
public struct CloudLocalCounts: Codable, Hashable, Sendable {
    public var library = 0
    public var progress = 0
    public var categories = 0

    public init(library: Int = 0, progress: Int = 0, categories: Int = 0) {
        self.library = library
        self.progress = progress
        self.categories = categories
    }
}

public extension AppDatabase {
    /// Local rows the server doesn't have yet: newer than the server's last known copy, and with `since`, changed
    /// after it. Times are on the server's clock (`offset` = server − device). Unknown fields from the server's copy
    /// are kept.
    func cloudChangedRows(since: Millis?, offset: Millis) async throws -> [CloudRow] {
        try await writer.read { db in
            let reader = CloudLocalReader(db: db)
            let sinceLocal = since.map { $0 - offset }
            var rows = try reader.categories().filter { since == nil || $0.updatedAt + offset > since! }
            rows += try reader.mangaLibrary(sinceLocal: sinceLocal)
            rows += try reader.mediaLibrary(sinceLocal: sinceLocal)
            rows += try reader.novelLibrary(sinceLocal: sinceLocal)
            rows += try reader.chapterProgress(sinceLocal: sinceLocal)
            rows += try reader.episodeProgress(sinceLocal: sinceLocal)
            rows += try reader.novelProgress(sinceLocal: sinceLocal)
            let known = try CloudKnownRows.read(db)
            return rows.compactMap { local in
                var row = local
                row.updatedAt += offset
                let copy = known[row.table, row.key]
                if let copy {
                    guard row.updatedAt > copy.updatedAt else { return nil }
                    row.data = copy.data.merging(row.data) { _, mine in mine }
                } else if row.deleted {
                    // A tombstone for something the server never had.
                    return nil
                }
                return row
            }
        }
    }

    /// Remembers rows the server accepted.
    func cloudRecordPushed(_ rows: [CloudRow]) async throws {
        try await writer.write { db in
            for row in rows {
                try CloudKnownRows.store(row, pending: false, db: db)
            }
        }
    }

    /// Applies pulled rows with the contract's merge rule, in one transaction. Rows changed here keep the server's
    /// time (on this device's clock), so they are not pushed back as new changes.
    func cloudApply(_ rows: [CloudRow], offset: Millis) async throws -> CloudApplyReport {
        guard !rows.isEmpty else { return CloudApplyReport() }
        return try await writer.write { db in
            var applier = try CloudApplier(db: db, offset: offset)
            try applier.withSuppressedTracking {
                // Categories first, so library rows find theirs.
                let ordered = rows.filter { $0.table == .categories } + rows.filter { $0.table == .library }
                    + rows.filter { $0.table == .progress }
                for row in ordered {
                    try applier.merge(row)
                }
            }
            applier.report.pending = try CloudKnownRows.pendingCount(db)
            return applier.report
        }
    }

    /// Tries the pulled rows still waiting for their title, chapter or episode.
    func cloudRetryPending(offset: Millis) async throws -> CloudApplyReport {
        try await writer.write { db in
            let pending = try CloudKnownRows.pending(db)
            var applier = try CloudApplier(db: db, offset: offset)
            if !pending.isEmpty {
                try applier.withSuppressedTracking {
                    for row in pending {
                        try applier.merge(row)
                    }
                }
            }
            applier.report.pending = try CloudKnownRows.pendingCount(db)
            return applier.report
        }
    }

    /// Library entries, read or watched units and categories on this device.
    func cloudCounts() async throws -> CloudLocalCounts {
        try await writer.read { db in
            try CloudLocalCounts(
                library: Int.fetchOne(db, sql: """
                SELECT (SELECT COUNT(*) FROM mangas WHERE favorite = 1) + (SELECT COUNT(*) FROM media WHERE favorite = 1)
                    + (SELECT COUNT(*) FROM novel WHERE favorite = 1)
                """) ?? 0,
                progress: Int.fetchOne(db, sql: """
                SELECT (SELECT COUNT(*) FROM chapters WHERE read = 1) + (SELECT COUNT(*) FROM media_episode WHERE seen = 1)
                    + (SELECT COUNT(*) FROM novel_chapter WHERE read = 1)
                """) ?? 0,
                categories: Int.fetchOne(db, sql: """
                SELECT (SELECT COUNT(*) FROM categories) + (SELECT COUNT(*) FROM media_category)
                    + (SELECT COUNT(*) FROM novel_category)
                """) ?? 0
            )
        }
    }

    /// Calls `onChange` after every transaction that changed something cloud sync pushes (the change-tracking
    /// tables). Keep the returned object; releasing it stops the observation.
    func observeCloudChanges(_ onChange: @escaping @Sendable () -> Void) -> AnyObject {
        let observation = DatabaseRegionObservation(tracking: [
            Table("sync_changes"), Table("media_sync_changes"), Table("novel_sync_changes"),
            Table("cloud_sync_category_tombstones"),
            // A history time alone (re-reading a chapter already read) is a change too: it carries read_at / seen_at.
            Table("history"), Table("media_history"), Table("novel_history"),
        ])
        return CloudChangeToken(observation.start(in: writer, onError: { _ in }, onChange: { _ in onChange() }))
    }

    /// Signing out: forgets what the server holds. Local data stays.
    func cloudForget() async throws {
        try await writer.write { db in
            try db.execute(sql: "DELETE FROM cloud_sync_rows")
        }
    }
}

/// Holds a database observation; releasing it cancels.
final class CloudChangeToken {
    let cancellable: AnyDatabaseCancellable

    init(_ cancellable: AnyDatabaseCancellable) {
        self.cancellable = cancellable
    }
}

// MARK: - Known server rows

/// `cloud_sync_rows`: the server's last known copy of each row.
enum CloudKnownRows {
    struct Table {
        var rows: [String: CloudRow] = [:]

        subscript(table: CloudTable, key: String) -> CloudRow? {
            rows["\(table.rawValue)\u{1}\(key)"]
        }
    }

    static func read(_ db: Database) throws -> Table {
        var table = Table()
        for row in try Row.fetchAll(db, sql: "SELECT tbl, key, updated_at, deleted, kind, data FROM cloud_sync_rows") {
            if let parsed = parse(row) {
                table.rows["\(parsed.table.rawValue)\u{1}\(parsed.key)"] = parsed
            }
        }
        return table
    }

    static func pending(_ db: Database) throws -> [CloudRow] {
        try Row.fetchAll(
            db,
            sql: "SELECT tbl, key, updated_at, deleted, kind, data FROM cloud_sync_rows WHERE pending = 1"
        ).compactMap(parse)
    }

    static func pendingCount(_ db: Database) throws -> Int {
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM cloud_sync_rows WHERE pending = 1") ?? 0
    }

    static func data(_ table: CloudTable, key: String, db: Database) throws -> [String: CloudJSON]? {
        guard let text = try String.fetchOne(
            db,
            sql: "SELECT data FROM cloud_sync_rows WHERE tbl = ? AND key = ?",
            arguments: [table.rawValue, key]
        ) else { return nil }
        return try? JSONDecoder().decode([String: CloudJSON].self, from: Data(text.utf8))
    }

    private static func parse(_ row: Row) -> CloudRow? {
        guard let table = CloudTable(rawValue: row["tbl"]) else { return nil }
        let key: String = row["key"]
        let text: String = row["data"] ?? "{}"
        let data = (try? JSONDecoder().decode([String: CloudJSON].self, from: Data(text.utf8))) ?? [:]
        var parsed = CloudRow(
            table: table,
            kind: row["kind"],
            data: data,
            updatedAt: row["updated_at"],
            deleted: row["deleted"]
        )
        switch table {
        case .library: parsed.itemKey = key
        case .categories: parsed.categoryKey = key
        case .progress:
            guard let split = key.firstIndex(of: "\n") else { return nil }
            parsed.itemKey = String(key[..<split])
            parsed.unitKey = String(key[key.index(after: split)...])
        }
        return parsed
    }

    static func store(_ row: CloudRow, pending: Bool, db: Database) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try String(decoding: encoder.encode(row.data), as: UTF8.self)
        try db.execute(
            sql: """
            INSERT INTO cloud_sync_rows(tbl, key, updated_at, deleted, kind, data, pending) VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(tbl, key) DO UPDATE SET updated_at = excluded.updated_at, deleted = excluded.deleted,
                kind = excluded.kind, data = excluded.data, pending = excluded.pending
            """,
            arguments: [row.table.rawValue, row.key, row.updatedAt, row.deleted, row.kind, data, pending]
        )
    }
}

// MARK: - Applying

/// Writes pulled rows that win the merge into the app's tables.
struct CloudApplier {
    let db: Database
    let offset: Millis
    let reader: CloudLocalReader
    var report = CloudApplyReport()
    /// This device's category rows by key, kept current as rows are applied.
    private var categories: [String: CloudRow]

    init(db: Database, offset: Millis) throws {
        self.db = db
        self.offset = offset
        reader = CloudLocalReader(db: db)
        categories = try Dictionary(reader.categories().map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func withSuppressedTracking(_ body: () throws -> Void) throws {
        try db.execute(sql: "UPDATE sync_flags SET suppress = 1 WHERE id = 1")
        try body()
        try db.execute(sql: "UPDATE sync_flags SET suppress = 0 WHERE id = 1")
    }

    mutating func merge(_ incoming: CloudRow) throws {
        var local = try reader.local(for: incoming, categories: categories)
        local?.updatedAt += offset
        var pending = false
        var known = incoming
        if CloudMerge.incomingWins(local: local, incoming: incoming) {
            pending = try !apply(incoming)
            // The history time just written counts as a local change (on the sending device's clock); remembering
            // the copy at that time too keeps the row from being pushed straight back.
            if !pending, let historyTime = Self.historyTime(incoming) {
                known.updatedAt = max(incoming.updatedAt, historyTime + offset)
            }
        }
        try CloudKnownRows.store(known, pending: pending, db: db)
    }

    /// A progress row's `read_at` / `seen_at`.
    static func historyTime(_ row: CloudRow) -> Millis? {
        guard row.table == .progress, !row.deleted,
              let time = (row.data["read_at"] ?? row.data["seen_at"])?.int64, time > 0 else { return nil }
        return time
    }

    /// The server's time on this device's clock, for the change stamps.
    func localTime(_ row: CloudRow) -> Millis {
        max(1, row.updatedAt - offset)
    }

    /// Returns false when the row has to wait (its title, chapter or episode isn't here).
    private mutating func apply(_ row: CloudRow) throws -> Bool {
        switch row.table {
        case .categories:
            try applyCategory(row)
            return true
        case .library:
            if let novel = CloudKeys.parseNovel(row.itemKey) {
                try applyNovelLibrary(row, source: novel.source, url: novel.url)
                return true
            }
            guard let item = CloudKeys.parseItem(row.itemKey) else { return true }
            if item.manga {
                try applyMangaLibrary(row, source: item.source, url: item.url)
            } else {
                try applyMediaLibrary(row, source: item.source, url: item.url)
            }
            return true
        case .progress:
            if let novel = CloudKeys.parseNovel(row.itemKey) {
                return try applyNovelChapter(row, source: novel.source, url: novel.url)
            }
            guard let item = CloudKeys.parseItem(row.itemKey) else { return true }
            return item.manga
                ? try applyChapter(row, source: item.source, url: item.url)
                : try applyEpisode(row, source: item.source, url: item.url)
        }
    }

    func stamp(_ changes: String, _ entity: String, _ key: String, _ field: String, _ time: Millis) throws {
        try db.execute(
            sql: """
            INSERT INTO \(changes)(entity, key, field, updated_at) VALUES (?, ?, ?, ?)
            ON CONFLICT(entity, key, field) DO UPDATE SET updated_at = MAX(updated_at, excluded.updated_at)
            """,
            arguments: [entity, key, field, time]
        )
    }

    // MARK: Categories

    private mutating func applyCategory(_ row: CloudRow) throws {
        guard let (kind, name) = CloudKeys.parseCategory(row.categoryKey) else { return }
        // An unknown kind (a newer build's) is skipped, never applied to another kind's categories.
        guard let (table, changes) = Self.categoryTables(kind) else { return }
        let time = localTime(row)
        let matches = try Row.fetchAll(db, sql: "SELECT _id, name, sync_uuid FROM \(table)")
            .filter { ($0["name"] as String).lowercased() == name }
        if row.deleted {
            for match in matches {
                try db.execute(sql: "DELETE FROM \(table) WHERE _id = ?", arguments: [match["_id"] as Int64])
                if let uuid: String = match["sync_uuid"] {
                    try stamp(changes, "category", uuid, "deleted", time)
                }
            }
            if !matches.isEmpty {
                report.categories += 1
            }
            categories[row.categoryKey] = nil
            return
        }
        let displayName = row.data["name"]?.string ?? name
        let order = Int(row.data["order"]?.double ?? 0)
        if let match = matches.first {
            let id: Int64 = match["_id"]
            try db.execute(
                sql: "UPDATE \(table) SET name = ?, sort = ? WHERE _id = ?",
                arguments: [displayName, order, id]
            )
            if let uuid: String = match["sync_uuid"] {
                try stamp(changes, "category", uuid, "name", time)
                try stamp(changes, "category", uuid, "order", time)
            }
        } else {
            try db.execute(sql: Self.insertCategory(table), arguments: [displayName, order])
            let id = db.lastInsertedRowID
            if let uuid = try String
                .fetchOne(db, sql: "SELECT sync_uuid FROM \(table) WHERE _id = ?", arguments: [id]) {
                try stamp(changes, "category", uuid, "name", time)
                try stamp(changes, "category", uuid, "order", time)
            }
        }
        try db.execute(
            sql: "DELETE FROM cloud_sync_category_tombstones WHERE kind = ? AND lower(name) = ? AND updated_at <= ?",
            arguments: [kind, name, time]
        )
        report.categories += 1
        var applied = row
        applied.updatedAt = time
        categories[row.categoryKey] = applied
    }

    /// The local category for a key, created (from the server's copy when known) if missing.
    private func categoryID(_ key: String, kind: String) throws -> Int64? {
        guard let (_, name) = CloudKeys.parseCategory(key),
              let (table, _) = Self.categoryTables(kind) else { return nil }
        if let id = try Row.fetchAll(db, sql: "SELECT _id, name FROM \(table)")
            .first(where: { ($0["name"] as String).lowercased() == name })
            .map({ $0["_id"] as Int64 }) {
            return id
        }
        let known = try CloudKnownRows.data(.categories, key: key, db: db)
        let displayName = known?["name"]?.string ?? name
        let order = try known?["order"]?.double.map(Int.init)
            ?? (Int.fetchOne(db, sql: "SELECT COALESCE(MAX(sort), -1) + 1 FROM \(table)") ?? 0)
        try db.execute(sql: Self.insertCategory(table), arguments: [displayName, order])
        return db.lastInsertedRowID
    }

    /// The table and change-tracking table of a category kind; nil for a kind this build doesn't know.
    private static func categoryTables(_ kind: String) -> (table: String, changes: String)? {
        switch kind {
        case CloudKeys.mangaCategoryKind: ("categories", "sync_changes")
        case CloudKeys.mediaCategoryKind: ("media_category", "media_sync_changes")
        case CloudKeys.novelCategoryKind: ("novel_category", "novel_sync_changes")
        default: nil
        }
    }

    private static func insertCategory(_ table: String) -> String {
        table == "categories"
            ? "INSERT INTO categories (name, sort, flags, manga_order) VALUES (?, ?, 0, '')"
            : "INSERT INTO \(table) (name, sort) VALUES (?, ?)"
    }

    func wantedCategories(_ row: CloudRow, kind: String) throws -> [Int64]? {
        guard let keys = row.data["categories"]?.array else { return nil }
        return try keys.compactMap(\.string).compactMap { try categoryID($0, kind: kind) }
    }

    // MARK: Library

    func addedAt(_ row: CloudRow) -> Millis? {
        if let text = row.data["added_at"]?.string {
            return CloudTime.parse(text)
        }
        return row.data["added_at"]?.int64
    }

    private mutating func applyMangaLibrary(_ row: CloudRow, source: Int64, url: String) throws {
        let key = "\(source)\n\(url)"
        let time = localTime(row)
        var id = try reader.mangaID(source: source, url: url)
        if row.deleted {
            guard let id else { return }
            try db.execute(sql: "UPDATE mangas SET favorite = 0 WHERE _id = ?", arguments: [id])
            try stamp("sync_changes", "manga", key, "favorite", time)
            report.library += 1
            return
        }
        let favorite = row.data["favorite"]?.bool ?? true
        let title = row.data["title"]?.string ?? ""
        let cover = row.data["cover"]?.string
        if id == nil {
            var record = MangaRecord(source: source, manga: SManga(
                url: url,
                title: title.isEmpty ? url : title,
                thumbnailURL: cover,
                // Details and chapters come from the source when the title is opened or updated.
                initialized: false
            ))
            record.favorite = favorite
            record.dateAdded = favorite ? addedAt(row) ?? .now : 0
            try record.insert(db)
            id = record.id
            report.added += 1
        } else if let id {
            let current = try Row.fetchOne(
                db,
                sql: """
                SELECT favorite, date_added, EXISTS (SELECT 1 FROM manga_custom_info WHERE manga_id = ?) AS edited
                FROM mangas WHERE _id = ?
                """,
                arguments: [id, id]
            )
            let wasFavorite: Bool = current?["favorite"] ?? false
            let edited: Bool = current?["edited"] ?? false
            let dateAdded: Millis = favorite && !wasFavorite ? addedAt(row) ?? .now : current?["date_added"] ?? 0
            try db.execute(
                sql: "UPDATE mangas SET favorite = ?, date_added = ? WHERE _id = ?",
                arguments: [favorite, dateAdded, id]
            )
            // The user's own edits to the title stay.
            if !title.isEmpty, !edited {
                try db.execute(sql: "UPDATE mangas SET title = ? WHERE _id = ?", arguments: [title, id])
            }
            if let cover, !cover.isEmpty {
                try db.execute(sql: "UPDATE mangas SET thumbnail_url = ? WHERE _id = ?", arguments: [cover, id])
            }
            report.library += 1
        }
        guard let id else { return }
        if favorite, let wanted = try wantedCategories(row, kind: CloudKeys.mangaCategoryKind) {
            try db.execute(sql: "DELETE FROM mangas_categories WHERE manga_id = ?", arguments: [id])
            for category in Set(wanted).sorted() {
                try db.execute(
                    sql: "INSERT INTO mangas_categories (manga_id, category_id) VALUES (?, ?)",
                    arguments: [id, category]
                )
            }
            try stamp("sync_changes", "manga", key, "categories", time)
        }
        try stamp("sync_changes", "manga", key, "favorite", time)
    }

    private mutating func applyMediaLibrary(_ row: CloudRow, source: Int64, url: String) throws {
        let key = "\(source)\n\(url)"
        let time = localTime(row)
        var id = try reader.mediaID(source: source, url: url)
        if row.deleted {
            guard let id else { return }
            try db.execute(sql: "UPDATE media SET favorite = 0 WHERE _id = ?", arguments: [id])
            try stamp("media_sync_changes", "media", key, "favorite", time)
            report.library += 1
            return
        }
        let favorite = row.data["favorite"]?.bool ?? true
        let title = row.data["title"]?.string ?? ""
        let cover = row.data["cover"]?.string
        if id == nil {
            var record = MediaRecord(
                kind: CloudKeys.mediaKind(row.kind),
                sourceID: source,
                url: url,
                title: title.isEmpty ? url : title
            )
            record.thumbnailURL = cover
            record.favorite = favorite
            record.dateAdded = favorite ? addedAt(row) ?? .now : 0
            try record.insert(db)
            id = record.id
            report.added += 1
        } else if let id {
            let current = try Row.fetchOne(
                db,
                sql: "SELECT favorite, date_added FROM media WHERE _id = ?",
                arguments: [id]
            )
            let wasFavorite: Bool = current?["favorite"] ?? false
            let dateAdded: Millis = favorite && !wasFavorite ? addedAt(row) ?? .now : current?["date_added"] ?? 0
            try db.execute(
                sql: "UPDATE media SET favorite = ?, date_added = ? WHERE _id = ?",
                arguments: [favorite, dateAdded, id]
            )
            if !title.isEmpty {
                try db.execute(sql: "UPDATE media SET title = ? WHERE _id = ?", arguments: [title, id])
            }
            if let cover, !cover.isEmpty {
                try db.execute(sql: "UPDATE media SET thumbnail_url = ? WHERE _id = ?", arguments: [cover, id])
            }
            report.library += 1
        }
        guard let id else { return }
        // Ids this device already has are kept.
        for (provider, value) in (row.data["external_ids"]?.object ?? [:]).sorted(by: { $0.key < $1.key })
            where CloudLocalReader.externalProviders.contains(provider) {
            let text = value.string ?? value.int64.map(String.init)
            guard let text, !text.isEmpty else { continue }
            try db.execute(
                sql: "INSERT OR IGNORE INTO media_external_id (media_id, provider, value) VALUES (?, ?, ?)",
                arguments: [id, provider, text]
            )
        }
        if favorite, let wanted = try wantedCategories(row, kind: CloudKeys.mediaCategoryKind) {
            try db.execute(sql: "DELETE FROM media_categories WHERE media_id = ?", arguments: [id])
            for category in Set(wanted).sorted() {
                try db.execute(
                    sql: "INSERT INTO media_categories (media_id, category_id) VALUES (?, ?)",
                    arguments: [id, category]
                )
            }
            try stamp("media_sync_changes", "media", key, "categories", time)
        }
        try stamp("media_sync_changes", "media", key, "favorite", time)
    }

    // MARK: Progress

    private mutating func applyChapter(_ row: CloudRow, source: Int64, url: String) throws -> Bool {
        guard let mangaID = try reader.mangaID(source: source, url: url),
              row.unitKey.hasPrefix("ch:") else { return false }
        let chapterURL = String(row.unitKey.dropFirst(3))
        var chapterID = try Int64.fetchOne(
            db,
            sql: "SELECT _id FROM chapters WHERE manga_id = ? AND url = ?",
            arguments: [mangaID, chapterURL]
        )
        if chapterID == nil {
            guard !row.deleted else { return true }
            // Created from the synced details, as the folder sync does; the source fills in the rest.
            let dateAdded = try Millis.fetchOne(
                db,
                sql: "SELECT date_added FROM mangas WHERE _id = ?",
                arguments: [mangaID]
            )
            var record = ChapterRecord(
                mangaID: mangaID,
                chapter: SChapter(
                    url: chapterURL,
                    name: row.data["name"]?.string ?? chapterURL,
                    chapterNumber: Float(row.data["chapter_number"]?.double ?? -1)
                ),
                sourceOrder: 0
            )
            record.dateFetch = dateAdded ?? 0
            try record.insert(db)
            chapterID = record.id
        }
        guard let chapterID else { return false }
        let read = row.deleted ? false : row.data["read"]?.bool ?? false
        let lastPage = row.deleted ? 0 : Int(row.data["last_page"]?.double ?? 0)
        try db.execute(
            sql: "UPDATE chapters SET read = ?, last_page_read = ? WHERE _id = ?",
            arguments: [read, lastPage, chapterID]
        )
        if !row.deleted, let readAt = row.data["read_at"]?.int64, readAt > 0 {
            // Recents and Continue reading: the other device's history time, never moving a later one back.
            try db.execute(
                sql: """
                INSERT INTO history(history_chapter_id, history_last_read, history_time_read) VALUES (?, ?, 0)
                ON CONFLICT(history_chapter_id) DO UPDATE
                SET history_last_read = MAX(COALESCE(history_last_read, 0), excluded.history_last_read)
                """,
                arguments: [chapterID, readAt]
            )
        }
        let key = "\(source)\n\(url)\n\(chapterURL)"
        let time = localTime(row)
        try stamp("sync_changes", "chapter", key, "read", time)
        try stamp("sync_changes", "chapter", key, "lastPage", time)
        report.progress += 1
        return true
    }

    private mutating func applyEpisode(_ row: CloudRow, source: Int64, url: String) throws -> Bool {
        guard let mediaID = try reader.mediaID(source: source, url: url) else { return false }
        let media = try Row.fetchOne(
            db,
            sql: "SELECT kind, season_number FROM media WHERE _id = ?",
            arguments: [mediaID]
        )
        let kind = MediaKind(rawValue: media?["kind"] ?? 0) ?? .anime
        let mediaSeason: Double = media?["season_number"] ?? -1
        let episodes = try Row.fetchAll(
            db,
            sql: "SELECT _id, url, episode_number, season_number, duration_ms FROM media_episode WHERE media_id = ?",
            arguments: [mediaID]
        ).filter {
            CloudKeys.episode(
                kind: kind,
                season: $0["season_number"] ?? -1,
                mediaSeason: mediaSeason,
                number: $0["episode_number"] ?? -1
            ) == row.unitKey
        }
        guard !episodes.isEmpty else { return row.deleted }
        let watched = row.deleted ? false : row.data["watched"]?.bool ?? false
        let position = row.deleted ? 0 : row.positionMs
        let duration = row.data["duration_ms"]?.int64 ?? 0
        let time = localTime(row)
        for episode in episodes {
            let localDuration: Int64 = episode["duration_ms"] ?? 0
            try db.execute(
                sql: "UPDATE media_episode SET seen = ?, position_ms = ?, duration_ms = ? WHERE _id = ?",
                arguments: [watched, position, max(localDuration, duration), episode["_id"] as Int64]
            )
            let key = "\(source)\n\(url)\n\(episode["url"] as String)"
            try stamp("media_sync_changes", "episode", key, "seen", time)
            try stamp("media_sync_changes", "episode", key, "position", time)
        }
        if !row.deleted, let seenAt = row.data["seen_at"]?.int64, seenAt > 0 {
            // Recents and Continue watching: one history entry per episode key (the one already in history, else the
            // first copy), never moving a later time back.
            let ids = episodes.map { $0["_id"] as Int64 }
            let placeholders = ids.map { _ in "?" }.joined(separator: ",")
            let existing = try Int64.fetchOne(
                db,
                sql: "SELECT episode_id FROM media_history WHERE episode_id IN (\(placeholders)) ORDER BY last_seen DESC",
                arguments: StatementArguments(ids)
            )
            try db.execute(
                sql: """
                INSERT INTO media_history(episode_id, last_seen) VALUES (?, ?)
                ON CONFLICT(episode_id) DO UPDATE SET last_seen = MAX(last_seen, excluded.last_seen)
                """,
                arguments: [existing ?? ids[0], seenAt]
            )
        }
        report.progress += 1
        return true
    }
}
