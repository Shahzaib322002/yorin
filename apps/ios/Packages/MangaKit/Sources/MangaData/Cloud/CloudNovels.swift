// swiftlint:disable cyclomatic_complexity function_body_length
import Foundation
import GRDB

// Novels in account sync (`contracts/fixtures/sync/README.md`): library rows `novel:<source>:<url>` with kind
// `novel`, chapter progress rows `ch:<url>` with `{read, locator, progress, position_ms, chapter_number, name,
// read_at}`, and categories of kind `novel`. `position_ms = round(progress * 1,000,000)` only makes the server's
// tie-break on equal times work as for episodes.

extension CloudLocalReader {
    static let novelExternalProviders = ["anilist", "mal", "hardcover", "openlibrary", "isbn"]

    /// Novels in the library, removed from it, or with reading progress.
    func novelLibrary(source: Int64? = nil, url: String? = nil, sinceLocal: Millis? = nil) throws -> [CloudRow] {
        var filters: [String] = []
        var arguments: StatementArguments = []
        if let source, let url {
            filters.append("n.source_id = ? AND n.url = ?")
            arguments += [source, url]
        }
        let key = "n.source_id || char(10) || n.url"
        let sql = """
        SELECT * FROM (
            SELECT n._id, n.source_id, n.url, n.kind, n.title, n.cover_url, n.favorite, n.date_added,
                (SELECT MAX(s.updated_at) FROM novel_sync_changes s WHERE s.entity = 'novel' AND s.key = \(key)
                    AND s.field IN ('favorite', 'categories')) AS stamp
            FROM novel n
            WHERE \((filters + ["1"]).joined(separator: " AND ")) AND (n.favorite = 1
                OR EXISTS (SELECT 1 FROM novel_sync_changes s WHERE s.entity = 'novel' AND s.key = \(key)
                    AND s.field = 'favorite')
                OR EXISTS (SELECT 1 FROM novel_chapter c WHERE c.novel_id = n._id
                    AND (c.read = 1 OR c.progress > 0 OR c.locator IS NOT NULL)))
        ) WHERE ? IS NULL OR COALESCE(stamp, date_added, 0) > ?
        """
        arguments += [sinceLocal, sinceLocal]
        let rows = try Row.fetchAll(db, sql: sql, arguments: arguments)
        guard !rows.isEmpty else { return [] }
        let single: Int64? = source != nil ? rows.first?["_id"] : nil
        let categories = try novelCategories(single)
        let ids = try novelExternalIDs(single)
        return rows.map { row in
            let id: Int64 = row["_id"]
            let source: Int64 = row["source_id"]
            let url: String = row["url"]
            let dateAdded: Millis = row["date_added"] ?? 0
            let stamp: Millis? = row["stamp"]
            var data: [String: CloudJSON] = [
                "title": .string(row["title"] ?? ""),
                "cover": .optional(Self.remoteCover(row["cover_url"])),
                "source_id": .string(String(source)),
                "url": .string(url),
                "novel_kind": .string((NovelKind(rawValue: row["kind"] ?? 0) ?? .web).syncName),
                "favorite": .bool(row["favorite"]),
                "categories": .array((categories[id] ?? []).map(CloudJSON.string)),
                "external_ids": .object(ids[id] ?? [:]),
            ]
            if dateAdded > 0 {
                data["added_at"] = .string(CloudTime.format(dateAdded))
            }
            return CloudRow(
                table: .library,
                itemKey: CloudKeys.novel(source: source, url: url),
                kind: "novel",
                data: data,
                updatedAt: stamp ?? dateAdded
            )
        }
    }

    /// A cover that is a web address; a local file path never syncs.
    private static func remoteCover(_ url: String?) -> String? {
        guard let url = url?.trimmingCharacters(in: .whitespaces), !url.isEmpty else { return nil }
        if url.hasPrefix("/") || url.hasPrefix("~") || url.lowercased().hasPrefix("file:") {
            return nil
        }
        return url
    }

    private func novelCategories(_ novelID: Int64?) throws -> [Int64: [String]] {
        let rows = try Row.fetchAll(db, sql: """
        SELECT nc.novel_id, c.name FROM novel_categories nc JOIN novel_category c ON c._id = nc.category_id
        WHERE ? IS NULL OR nc.novel_id = ? ORDER BY c.sort
        """, arguments: [novelID, novelID])
        var result: [Int64: [String]] = [:]
        for row in rows {
            let key = CloudKeys.category(kind: CloudKeys.novelCategoryKind, name: row["name"])
            result[row["novel_id"], default: []].append(key)
        }
        return result
    }

    private func novelExternalIDs(_ novelID: Int64?) throws -> [Int64: [String: CloudJSON]] {
        let providers = Self.novelExternalProviders.map { "'\($0)'" }.joined(separator: ", ")
        let rows = try Row.fetchAll(db, sql: """
        SELECT novel_id, provider, value FROM novel_external_id
        WHERE provider IN (\(providers)) AND (? IS NULL OR novel_id = ?)
        """, arguments: [novelID, novelID])
        var result: [Int64: [String: CloudJSON]] = [:]
        for row in rows {
            result[row["novel_id"], default: [:]][row["provider"]] = .string(row["value"])
        }
        return result
    }

    /// Chapters read, started, opened (a history entry), or changed. `read_at` is the history time; a newer
    /// history time makes the row changed too.
    func novelProgress(novelID: Int64? = nil, sinceLocal: Millis? = nil) throws -> [CloudRow] {
        let key = "n.source_id || char(10) || n.url || char(10) || c.url"
        let stamped = "s.entity = 'chapter' AND s.key = \(key) AND s.field IN ('read', 'locator')"
        let rows = try Row.fetchAll(db, sql: """
        SELECT * FROM (
            SELECT n.source_id, n.url AS novel_url, c.url, c.name, c.number, c.read, c.locator, c.progress,
                (SELECT MAX(s.updated_at) FROM novel_sync_changes s WHERE \(stamped)) AS stamp,
                (SELECT h.last_read FROM novel_history h WHERE h.chapter_id = c._id) AS last_read
            FROM novel_chapter c JOIN novel n ON n._id = c.novel_id
            WHERE (? IS NULL OR c.novel_id = ?)
                AND (c.read = 1 OR c.progress > 0 OR c.locator IS NOT NULL
                    OR EXISTS (SELECT 1 FROM novel_sync_changes s WHERE \(stamped))
                    OR EXISTS (SELECT 1 FROM novel_history h WHERE h.chapter_id = c._id AND h.last_read > 0))
        ) WHERE ? IS NULL OR MAX(COALESCE(stamp, 0), COALESCE(last_read, 0)) > ?
        """, arguments: [novelID, novelID, sinceLocal, sinceLocal])
        return rows.map { row in
            let source: Int64 = row["source_id"]
            let stamp: Millis? = row["stamp"]
            let lastRead = (row["last_read"] as Millis?).flatMap { $0 > 0 ? $0 : nil }
            let progress: Double = row["progress"] ?? 0
            let locator: String? = row["locator"]
            var data: [String: CloudJSON] = [
                "read": .bool(row["read"]),
                "locator": .string(locator ?? ""),
                "progress": .number(progress),
                "position_ms": .number(Self.positionMs(progress)),
                "chapter_number": .number(row["number"] ?? -1),
                "name": .string(row["name"] ?? ""),
            ]
            if let lastRead {
                data["read_at"] = .number(Double(lastRead))
            }
            return CloudRow(
                table: .progress,
                itemKey: CloudKeys.novel(source: source, url: row["novel_url"]),
                unitKey: CloudKeys.chapter(url: row["url"]),
                data: data,
                updatedAt: max(stamp ?? 0, lastRead ?? 0)
            )
        }
    }

    /// `round(progress × 1,000,000)`.
    static func positionMs(_ progress: Double) -> Double {
        (min(1, max(0, progress)) * 1_000_000).rounded()
    }

    func novelID(source: Int64, url: String) throws -> Int64? {
        try Int64.fetchOne(db, sql: "SELECT _id FROM novel WHERE source_id = ? AND url = ?", arguments: [source, url])
    }
}

extension CloudApplier {
    mutating func applyNovelLibrary(_ row: CloudRow, source: Int64, url: String) throws {
        let key = "\(source)\n\(url)"
        let time = localTime(row)
        var id = try reader.novelID(source: source, url: url)
        if row.deleted {
            guard let id else { return }
            try db.execute(sql: "UPDATE novel SET favorite = 0 WHERE _id = ?", arguments: [id])
            try stamp("novel_sync_changes", "novel", key, "favorite", time)
            report.library += 1
            return
        }
        let favorite = row.data["favorite"]?.bool ?? true
        let title = row.data["title"]?.string ?? ""
        let cover = row.data["cover"]?.string
        if id == nil {
            let sibling = try Int.fetchOne(
                db, sql: "SELECT kind FROM novel WHERE source_id = ? LIMIT 1", arguments: [source]
            ).flatMap(NovelKind.init(rawValue:))
            let kind = NovelBookSources.inferredKind(
                declared: row.data["novel_kind"]?.string,
                sourceID: source,
                url: url,
                siblingKind: sibling
            )
            var record = NovelRecord(
                kind: kind,
                sourceID: source,
                url: url,
                title: title.isEmpty ? url : title
            )
            record.coverURL = cover
            record.favorite = favorite
            record.dateAdded = favorite ? addedAt(row) ?? .now : 0
            if kind == .book, url.hasPrefix("sha256:") {
                record.fileSHA256 = String(url.dropFirst("sha256:".count))
            }
            try record.insert(db)
            id = record.id
            report.added += 1
        } else if let id {
            let current = try Row.fetchOne(
                db, sql: "SELECT favorite, date_added FROM novel WHERE _id = ?", arguments: [id]
            )
            let wasFavorite: Bool = current?["favorite"] ?? false
            let dateAdded: Millis = favorite && !wasFavorite ? addedAt(row) ?? .now : current?["date_added"] ?? 0
            try db.execute(
                sql: "UPDATE novel SET favorite = ?, date_added = ? WHERE _id = ?",
                arguments: [favorite, dateAdded, id]
            )
            if !title.isEmpty {
                try db.execute(sql: "UPDATE novel SET title = ? WHERE _id = ?", arguments: [title, id])
            }
            if let cover, !cover.isEmpty {
                try db.execute(sql: "UPDATE novel SET cover_url = ? WHERE _id = ?", arguments: [cover, id])
            }
            report.library += 1
        }
        guard let id else { return }
        // Ids this device already has are kept.
        for (provider, value) in (row.data["external_ids"]?.object ?? [:]).sorted(by: { $0.key < $1.key })
            where CloudLocalReader.novelExternalProviders.contains(provider) {
            let text = value.string ?? value.int64.map(String.init)
            guard let text, !text.isEmpty else { continue }
            try db.execute(
                sql: "INSERT OR IGNORE INTO novel_external_id (novel_id, provider, value) VALUES (?, ?, ?)",
                arguments: [id, provider, text]
            )
        }
        if favorite, let wanted = try wantedCategories(row, kind: CloudKeys.novelCategoryKind) {
            try db.execute(sql: "DELETE FROM novel_categories WHERE novel_id = ?", arguments: [id])
            for category in Set(wanted).sorted() {
                try db.execute(
                    sql: "INSERT INTO novel_categories (novel_id, category_id) VALUES (?, ?)",
                    arguments: [id, category]
                )
            }
            try stamp("novel_sync_changes", "novel", key, "categories", time)
        }
        try stamp("novel_sync_changes", "novel", key, "favorite", time)
    }

    /// A novel chapter takes the row's `read`, `locator` and `progress` together. Returns false when the row has
    /// to wait (its novel isn't here).
    mutating func applyNovelChapter(_ row: CloudRow, source: Int64, url: String) throws -> Bool {
        guard let novelID = try reader.novelID(source: source, url: url), row.unitKey.hasPrefix("ch:") else {
            return false
        }
        let chapterURL = String(row.unitKey.dropFirst(3))
        var chapterID = try Int64.fetchOne(
            db,
            sql: "SELECT _id FROM novel_chapter WHERE novel_id = ? AND url = ?",
            arguments: [novelID, chapterURL]
        )
        if chapterID == nil {
            guard !row.deleted else { return true }
            // Created from the synced details, as the folder sync does; the source fills in the rest.
            var record = NovelChapterRecord(
                novelID: novelID,
                url: chapterURL,
                name: row.data["name"]?.string ?? chapterURL,
                number: row.data["chapter_number"]?.double ?? -1
            )
            record.sourceOrder = try Int.fetchOne(
                db,
                sql: "SELECT COALESCE(MAX(source_order) + 1, 0) FROM novel_chapter WHERE novel_id = ?",
                arguments: [novelID]
            ) ?? 0
            try record.insert(db)
            chapterID = record.id
        }
        guard let chapterID else { return false }
        let time = localTime(row)
        let read = row.deleted ? false : row.data["read"]?.bool ?? false
        let locator = row.deleted ? nil : row.data["locator"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        let progress = row.deleted ? 0 : min(1, max(0, row.data["progress"]?.double ?? 0))
        let readAt = row.deleted ? 0 : row.data["read_at"]?.int64 ?? 0
        try db.execute(
            sql: """
            UPDATE novel_chapter SET read = ?, locator = ?, progress = ?, last_read = MAX(last_read, ?)
            WHERE _id = ?
            """,
            arguments: [read, locator, progress, max(readAt, locator == nil && progress == 0 ? 0 : time), chapterID]
        )
        if readAt > 0 {
            // Recents and Continue reading: the other device's history time, never moving a later one back.
            try db.execute(
                sql: """
                INSERT INTO novel_history(chapter_id, last_read, read_duration_ms) VALUES (?, ?, 0)
                ON CONFLICT(chapter_id) DO UPDATE SET last_read = MAX(last_read, excluded.last_read)
                """,
                arguments: [chapterID, readAt]
            )
        }
        let key = "\(source)\n\(url)\n\(chapterURL)"
        try stamp("novel_sync_changes", "chapter", key, "read", time)
        try stamp("novel_sync_changes", "chapter", key, "locator", time)
        report.progress += 1
        return true
    }
}

// swiftlint:enable cyclomatic_complexity function_body_length
