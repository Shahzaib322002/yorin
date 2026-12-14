import Foundation
import GRDB

/// Reads this device's library, progress and categories as contract rows (`contracts/fixtures/sync/README.md`).
///
/// A row's `updated_at` is the latest change time of the fields it carries, from the folder sync's change tracking
/// (`sync_changes`, `media_sync_changes`), on this device's clock. Data from before change tracking has no stamps;
/// it falls back to the date added or the last read, so it still syncs, and loses to anything newer.
struct CloudLocalReader {
    let db: Database

    // MARK: Library

    /// Manga in the library, removed from it (a `favorite` change without the flag), or with reading progress.
    func mangaLibrary(source: Int64? = nil, url: String? = nil, sinceLocal: Millis? = nil) throws -> [CloudRow] {
        var filters: [String] = []
        var arguments: StatementArguments = []
        if let source, let url {
            filters.append("m.source = ? AND m.url = ?")
            arguments += [source, url]
        }
        let key = "m.source || char(10) || m.url"
        let sql = """
        SELECT * FROM (
            SELECT m._id, m.source, m.url, m.title, m.thumbnail_url, m.favorite, m.date_added,
                (SELECT MAX(s.updated_at) FROM sync_changes s WHERE s.entity = 'manga' AND s.key = \(key)
                    AND s.field IN ('favorite', 'categories')) AS stamp
            FROM mangas m
            WHERE \((filters + ["1"]).joined(separator: " AND ")) AND (m.favorite = 1
                OR EXISTS (SELECT 1 FROM sync_changes s WHERE s.entity = 'manga' AND s.key = \(key)
                    AND s.field = 'favorite')
                OR EXISTS (SELECT 1 FROM chapters c WHERE c.manga_id = m._id AND (c.read = 1 OR c.last_page_read > 0)))
        ) WHERE ? IS NULL OR COALESCE(stamp, date_added, 0) > ?
        """
        arguments += [sinceLocal, sinceLocal]
        let rows = try Row.fetchAll(db, sql: sql, arguments: arguments)
        guard !rows.isEmpty else { return [] }
        let single = source != nil
        let categories = try mangaCategories(single ? rows.first?["_id"] : nil)
        let ids = try mangaExternalIDs(single ? rows.first?["_id"] : nil)
        return rows.map { row in
            let id: Int64 = row["_id"]
            let source: Int64 = row["source"]
            let url: String = row["url"]
            let dateAdded: Millis = row["date_added"] ?? 0
            let stamp: Millis? = row["stamp"]
            let favorite: Bool = row["favorite"]
            var data: [String: CloudJSON] = [
                "title": .string(row["title"] ?? ""),
                "cover": .optional(row["thumbnail_url"]),
                "source_id": .string(String(source)),
                "url": .string(url),
                "favorite": .bool(favorite),
                "categories": .array((categories[id] ?? []).map(CloudJSON.string)),
                "external_ids": .object(ids[id] ?? [:]),
            ]
            if dateAdded > 0 {
                data["added_at"] = .string(CloudTime.format(dateAdded))
            }
            return CloudRow(
                table: .library,
                itemKey: CloudKeys.manga(source: source, url: url),
                kind: "manga",
                data: data,
                updatedAt: stamp ?? dateAdded
            )
        }
    }

    private func mangaCategories(_ mangaID: Int64?) throws -> [Int64: [String]] {
        let rows = try Row.fetchAll(db, sql: """
        SELECT mc.manga_id, c.name FROM mangas_categories mc JOIN categories c ON c._id = mc.category_id
        WHERE ? IS NULL OR mc.manga_id = ? ORDER BY c.sort
        """, arguments: [mangaID, mangaID])
        var result: [Int64: [String]] = [:]
        for row in rows {
            let key = CloudKeys.category(kind: CloudKeys.mangaCategoryKind, name: row["name"])
            result[row["manga_id"], default: []].append(key)
        }
        return result
    }

    /// MyAnimeList and AniList ids from the manga's tracker entries.
    private func mangaExternalIDs(_ mangaID: Int64?) throws -> [Int64: [String: CloudJSON]] {
        let rows = try Row.fetchAll(db, sql: """
        SELECT manga_id, sync_id, remote_id FROM manga_sync
        WHERE sync_id IN (\(BackupFieldPlan.TrackerID.myAnimeList), \(BackupFieldPlan.TrackerID.aniList))
            AND remote_id > 0 AND (? IS NULL OR manga_id = ?)
        """, arguments: [mangaID, mangaID])
        var result: [Int64: [String: CloudJSON]] = [:]
        for row in rows {
            let syncID: Int = row["sync_id"]
            let remote: Int64 = row["remote_id"]
            result[row["manga_id"], default: [:]][syncID == BackupFieldPlan.TrackerID.aniList ? "anilist" : "mal"] =
                .string(String(remote))
        }
        return result
    }

    /// Anime, movies and TV in the library, removed from it, or with watch progress.
    func mediaLibrary(source: Int64? = nil, url: String? = nil, sinceLocal: Millis? = nil) throws -> [CloudRow] {
        var filters: [String] = []
        var arguments: StatementArguments = []
        if let source, let url {
            filters.append("m.source_id = ? AND m.url = ?")
            arguments += [source, url]
        }
        let key = "m.source_id || char(10) || m.url"
        let sql = """
        SELECT * FROM (
            SELECT m._id, m.kind, m.source_id, m.url, m.title, m.thumbnail_url, m.favorite, m.date_added,
                (SELECT MAX(s.updated_at) FROM media_sync_changes s WHERE s.entity = 'media' AND s.key = \(key)
                    AND s.field IN ('favorite', 'categories')) AS stamp
            FROM media m
            WHERE \((filters + ["1"]).joined(separator: " AND ")) AND (m.favorite = 1
                OR EXISTS (SELECT 1 FROM media_sync_changes s WHERE s.entity = 'media' AND s.key = \(key)
                    AND s.field = 'favorite')
                OR EXISTS (SELECT 1 FROM media_episode e WHERE e.media_id = m._id AND (e.seen = 1 OR e.position_ms > 0)))
        ) WHERE ? IS NULL OR COALESCE(stamp, date_added, 0) > ?
        """
        arguments += [sinceLocal, sinceLocal]
        let rows = try Row.fetchAll(db, sql: sql, arguments: arguments)
        guard !rows.isEmpty else { return [] }
        let single: Int64? = source != nil ? rows.first?["_id"] : nil
        let categories = try mediaCategories(single)
        let ids = try mediaExternalIDs(single)
        return rows.map { row in
            let id: Int64 = row["_id"]
            let source: Int64 = row["source_id"]
            let url: String = row["url"]
            let dateAdded: Millis = row["date_added"] ?? 0
            let stamp: Millis? = row["stamp"]
            let kind = MediaKind(rawValue: row["kind"] ?? 0) ?? .anime
            var data: [String: CloudJSON] = [
                "title": .string(row["title"] ?? ""),
                "cover": .optional(row["thumbnail_url"]),
                "source_id": .string(String(source)),
                "url": .string(url),
                "favorite": .bool(row["favorite"]),
                "categories": .array((categories[id] ?? []).map(CloudJSON.string)),
                "external_ids": .object(ids[id] ?? [:]),
            ]
            if dateAdded > 0 {
                data["added_at"] = .string(CloudTime.format(dateAdded))
            }
            return CloudRow(
                table: .library,
                itemKey: CloudKeys.media(source: source, url: url),
                kind: CloudKeys.kind(kind),
                data: data,
                updatedAt: stamp ?? dateAdded
            )
        }
    }

    private func mediaCategories(_ mediaID: Int64?) throws -> [Int64: [String]] {
        let rows = try Row.fetchAll(db, sql: """
        SELECT mc.media_id, c.name FROM media_categories mc JOIN media_category c ON c._id = mc.category_id
        WHERE ? IS NULL OR mc.media_id = ? ORDER BY c.sort
        """, arguments: [mediaID, mediaID])
        var result: [Int64: [String]] = [:]
        for row in rows {
            let key = CloudKeys.category(kind: CloudKeys.mediaCategoryKind, name: row["name"])
            result[row["media_id"], default: []].append(key)
        }
        return result
    }

    static let externalProviders = ["anilist", "mal", "tmdb", "imdb"]

    private func mediaExternalIDs(_ mediaID: Int64?) throws -> [Int64: [String: CloudJSON]] {
        let providers = Self.externalProviders.map { "'\($0)'" }.joined(separator: ", ")
        let rows = try Row.fetchAll(db, sql: """
        SELECT media_id, provider, value FROM media_external_id
        WHERE provider IN (\(providers)) AND (? IS NULL OR media_id = ?)
        """, arguments: [mediaID, mediaID])
        var result: [Int64: [String: CloudJSON]] = [:]
        for row in rows {
            result[row["media_id"], default: [:]][row["provider"]] = .string(row["value"])
        }
        return result
    }

    // MARK: Progress

    /// Chapters read, started, opened (a history entry), or marked unread after being read. `read_at` is the history
    /// time, and a newer history time (re-reading a chapter already read) makes the row changed too.
    func chapterProgress(mangaID: Int64? = nil, sinceLocal: Millis? = nil) throws -> [CloudRow] {
        let key = "m.source || char(10) || m.url || char(10) || c.url"
        let stamped = "s.entity = 'chapter' AND s.key = \(key) AND s.field IN ('read', 'lastPage')"
        let rows = try Row.fetchAll(db, sql: """
        SELECT * FROM (
            SELECT m.source, m.url AS manga_url, c.url, c.name, c.read, c.last_page_read, c.chapter_number,
                (SELECT MAX(s.updated_at) FROM sync_changes s WHERE \(stamped)) AS stamp,
                (SELECT h.history_last_read FROM history h WHERE h.history_chapter_id = c._id) AS last_read
            FROM chapters c JOIN mangas m ON m._id = c.manga_id
            WHERE (? IS NULL OR c.manga_id = ?)
                AND (c.read = 1 OR c.last_page_read > 0 OR EXISTS (SELECT 1 FROM sync_changes s WHERE \(stamped))
                    OR EXISTS (SELECT 1 FROM history h WHERE h.history_chapter_id = c._id AND h.history_last_read > 0))
        ) WHERE ? IS NULL OR MAX(COALESCE(stamp, 0), COALESCE(last_read, 0)) > ?
        """, arguments: [mangaID, mangaID, sinceLocal, sinceLocal])
        return rows.map { row in
            let source: Int64 = row["source"]
            let stamp: Millis? = row["stamp"]
            let lastRead = (row["last_read"] as Millis?).flatMap { $0 > 0 ? $0 : nil }
            var data: [String: CloudJSON] = [
                "read": .bool(row["read"]),
                "last_page": .number(Double(row["last_page_read"] as Int? ?? 0)),
                "chapter_number": .number(row["chapter_number"] ?? -1),
                "name": .string(row["name"] ?? ""),
            ]
            if let lastRead {
                data["read_at"] = .number(Double(lastRead))
            }
            return CloudRow(
                table: .progress,
                itemKey: CloudKeys.manga(source: source, url: row["manga_url"]),
                unitKey: CloudKeys.chapter(url: row["url"]),
                data: data,
                updatedAt: max(stamp ?? 0, lastRead ?? 0)
            )
        }
    }

    /// Episodes watched, started, opened (a history entry), or marked unwatched; one row per episode key (sub, dub and
    /// mirrors share one), from the one changed last. `seen_at` is the history time, and a newer one makes the row
    /// changed too.
    func episodeProgress(mediaID: Int64? = nil, sinceLocal: Millis? = nil) throws -> [CloudRow] {
        let key = "m.source_id || char(10) || m.url || char(10) || e.url"
        let stamped = "s.entity = 'episode' AND s.key = \(key) AND s.field IN ('seen', 'position')"
        let rows = try Row.fetchAll(db, sql: """
        SELECT * FROM (
            SELECT m.kind, m.source_id, m.url AS media_url, m.season_number AS media_season, e.url, e.name, e.seen,
                e.position_ms, e.duration_ms, e.episode_number, e.season_number,
                (SELECT MAX(s.updated_at) FROM media_sync_changes s WHERE \(stamped)) AS stamp,
                (SELECT h.last_seen FROM media_history h WHERE h.episode_id = e._id) AS last_seen
            FROM media_episode e JOIN media m ON m._id = e.media_id
            WHERE (? IS NULL OR e.media_id = ?)
                AND (e.seen = 1 OR e.position_ms > 0 OR EXISTS (SELECT 1 FROM media_sync_changes s WHERE \(stamped))
                    OR EXISTS (SELECT 1 FROM media_history h WHERE h.episode_id = e._id AND h.last_seen > 0))
        ) WHERE ? IS NULL OR MAX(COALESCE(stamp, 0), COALESCE(last_seen, 0)) > ?
        """, arguments: [mediaID, mediaID, sinceLocal, sinceLocal])
        var best: [String: CloudRow] = [:]
        var order: [String] = []
        for row in rows {
            let kind = MediaKind(rawValue: row["kind"] ?? 0) ?? .anime
            let season: Double = row["season_number"] ?? -1
            let number: Double = row["episode_number"] ?? -1
            guard let unit = CloudKeys.episode(
                kind: kind,
                season: season,
                mediaSeason: row["media_season"] ?? -1,
                number: number
            ) else { continue }
            let source: Int64 = row["source_id"]
            let stamp: Millis? = row["stamp"]
            let lastSeen = (row["last_seen"] as Millis?).flatMap { $0 > 0 ? $0 : nil }
            let resolvedSeason = kind == .movie ? 0 : Int(unit.split(separator: ":")[1]) ?? 1
            var data: [String: CloudJSON] = [
                "watched": .bool(row["seen"]),
                "position_ms": .number(Double(row["position_ms"] as Int64? ?? 0)),
                "duration_ms": .number(Double(row["duration_ms"] as Int64? ?? 0)),
                "episode_number": .number(kind == .movie ? 1 : number),
                "season": .number(Double(resolvedSeason)),
                "name": .string(row["name"] ?? ""),
            ]
            if let lastSeen {
                data["seen_at"] = .number(Double(lastSeen))
            }
            let candidate = CloudRow(
                table: .progress,
                itemKey: CloudKeys.media(source: source, url: row["media_url"]),
                unitKey: unit,
                data: data,
                updatedAt: max(stamp ?? 0, lastSeen ?? 0)
            )
            if let current = best[candidate.key] {
                if candidate.updatedAt > current.updatedAt
                    || (candidate.updatedAt == current.updatedAt && candidate.positionMs > current.positionMs) {
                    best[candidate.key] = candidate
                }
            } else {
                best[candidate.key] = candidate
                order.append(candidate.key)
            }
        }
        return order.compactMap { best[$0] }
    }

    // MARK: Categories

    /// Manga and media categories, and tombstones for names deleted or renamed here.
    func categories() throws -> [CloudRow] {
        var rows: [String: CloudRow] = [:]
        func add(_ row: CloudRow) {
            if let current = rows[row.key] {
                // A live category beats a tombstone of the same name; between two, the later change.
                if current.deleted == row.deleted {
                    if row.updatedAt > current.updatedAt {
                        rows[row.key] = row
                    }
                } else {
                    var live = current.deleted ? row : current
                    live.updatedAt = max(current.updatedAt, row.updatedAt)
                    rows[row.key] = live
                }
            } else {
                rows[row.key] = row
            }
        }
        for (table, changes, kind) in [
            ("categories", "sync_changes", CloudKeys.mangaCategoryKind),
            ("media_category", "media_sync_changes", CloudKeys.mediaCategoryKind),
            ("novel_category", "novel_sync_changes", CloudKeys.novelCategoryKind),
        ] {
            let live = try Row.fetchAll(db, sql: """
            SELECT c.name, c.sort,
                (SELECT MAX(s.updated_at) FROM \(changes) s WHERE s.entity = 'category' AND s.key = c.sync_uuid
                    AND s.field IN ('name', 'order')) AS stamp
            FROM \(table) c
            """)
            for row in live {
                let name: String = row["name"]
                add(CloudRow(
                    table: .categories,
                    categoryKey: CloudKeys.category(kind: kind, name: name),
                    data: [
                        "name": .string(name),
                        "order": .number(Double(row["sort"] as Int? ?? 0)),
                        "kind": .string(kind),
                    ],
                    updatedAt: row["stamp"] ?? 0
                ))
            }
        }
        for row in try Row.fetchAll(db, sql: "SELECT kind, name, updated_at FROM cloud_sync_category_tombstones") {
            let kind: String = row["kind"]
            let name: String = row["name"]
            add(CloudRow(
                table: .categories,
                categoryKey: CloudKeys.category(kind: kind, name: name),
                data: ["name": .string(name), "kind": .string(kind)],
                updatedAt: row["updated_at"],
                deleted: true
            ))
        }
        return rows.values.sorted { $0.categoryKey < $1.categoryKey }
    }

    // MARK: One row

    /// This device's version of the row `incoming` names, on this device's clock; nil when there is none.
    func local(for incoming: CloudRow, categories: [String: CloudRow]) throws -> CloudRow? {
        switch incoming.table {
        case .categories:
            return categories[incoming.categoryKey]
        case .library:
            if let novel = CloudKeys.parseNovel(incoming.itemKey) {
                return try novelLibrary(source: novel.source, url: novel.url).first
            }
            guard let item = CloudKeys.parseItem(incoming.itemKey) else { return nil }
            return item.manga
                ? try mangaLibrary(source: item.source, url: item.url).first
                : try mediaLibrary(source: item.source, url: item.url).first
        case .progress:
            if let novel = CloudKeys.parseNovel(incoming.itemKey) {
                guard let id = try novelID(source: novel.source, url: novel.url) else { return nil }
                return try novelProgress(novelID: id).first { $0.unitKey == incoming.unitKey }
            }
            guard let item = CloudKeys.parseItem(incoming.itemKey) else { return nil }
            if item.manga {
                guard let id = try mangaID(source: item.source, url: item.url) else { return nil }
                return try chapterProgress(mangaID: id).first { $0.unitKey == incoming.unitKey }
            }
            guard let id = try mediaID(source: item.source, url: item.url) else { return nil }
            return try episodeProgress(mediaID: id).first { $0.unitKey == incoming.unitKey }
        }
    }

    func mangaID(source: Int64, url: String) throws -> Int64? {
        try Int64.fetchOne(db, sql: "SELECT _id FROM mangas WHERE source = ? AND url = ?", arguments: [source, url])
    }

    func mediaID(source: Int64, url: String) throws -> Int64? {
        try Int64.fetchOne(db, sql: "SELECT _id FROM media WHERE source_id = ? AND url = ?", arguments: [source, url])
    }
}
