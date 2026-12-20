import Foundation
import GRDB

/// A novel library entry with the counts the library shows.
public struct LibraryNovel: Hashable, Sendable, FetchableRecord, Identifiable {
    public var novel: NovelRecord
    public var unread: Int
    public var readCount: Int
    public var totalChapters: Int
    /// When a chapter of this novel was last read, 0 if never.
    public var lastRead: Millis
    /// Newest `date_fetch` among its chapters.
    public var latestFetch: Millis
    /// Categories it belongs to; empty means the default category.
    public var categoryIDs: [Int64]
    /// Unread chapters fetched after both the last read and the day it was added. A first sync
    /// stores `date_fetch` = 0, so it never counts.
    public var newChapters: Int
    /// 0...1 over the chapter list: read chapters plus the progress of the one in progress.
    public var progress: Double

    public var id: Int64 {
        novel.id ?? 0
    }

    public init(
        novel: NovelRecord,
        unread: Int = 0,
        readCount: Int = 0,
        totalChapters: Int = 0,
        categoryIDs: [Int64] = []
    ) {
        self.novel = novel
        self.unread = unread
        self.readCount = readCount
        self.totalChapters = totalChapters
        lastRead = 0
        latestFetch = 0
        self.categoryIDs = categoryIDs
        newChapters = 0
        progress = 0
    }

    public init(row: Row) throws {
        novel = try NovelRecord(row: row)
        unread = row["unread"] ?? 0
        readCount = row["read_count"] ?? 0
        totalChapters = row["total"] ?? 0
        lastRead = row["last_read"] ?? 0
        latestFetch = row["latest_fetch"] ?? 0
        newChapters = row["new_chapters"] ?? 0
        let partial: Double = row["partial"] ?? 0
        progress = totalChapters > 0 ? min(1, (Double(readCount) + partial) / Double(totalChapters)) : 0
        let ids: String? = row["category_ids"]
        categoryIDs = (ids ?? "").split(separator: ",").compactMap { Int64($0) }
    }
}

/// A Recents row: a novel with the chapter last read.
/// A chapter that turned up in a library update, for the Updates list.
public struct NovelUpdate: Hashable, Sendable, FetchableRecord, Identifiable {
    public var novel: NovelRecord
    public var chapterID: Int64
    public var chapterName: String
    public var chapterNumber: Double
    public var chapterRead: Bool
    public var fetched: Millis

    public var id: Int64 {
        chapterID
    }

    public init(row: Row) throws {
        novel = try NovelRecord(row: row)
        chapterID = row["chapter_id"]
        chapterName = row["chapter_name"]
        chapterNumber = row["chapter_number"]
        chapterRead = row["chapter_read"]
        fetched = row["chapter_fetched"]
    }
}

public struct NovelRecent: Hashable, Sendable, FetchableRecord, Identifiable {
    public var novel: NovelRecord
    public var chapterID: Int64
    public var chapterName: String
    public var chapterProgress: Double
    public var chapterRead: Bool
    public var lastRead: Millis

    public var id: Int64 {
        novel.id ?? 0
    }

    public init(row: Row) throws {
        novel = try NovelRecord(row: row)
        chapterID = row["chapter_id"]
        chapterName = row["chapter_name"]
        chapterProgress = row["chapter_progress"] ?? 0
        chapterRead = row["chapter_read"] ?? false
        lastRead = row["history_last_read"] ?? 0
    }
}

/// One reader progress write: the locator JSON, the progress inside the chapter and whether the
/// chapter counts as read now (which never clears it).
public struct NovelProgress: Hashable, Sendable {
    public var locator: String?
    public var progress: Double
    public var markRead: Bool
    /// Reading time since the previous write, added to the history's total.
    public var readMs: Int64

    public init(locator: String?, progress: Double, markRead: Bool = false, readMs: Int64 = 0) {
        self.locator = locator
        self.progress = progress
        self.markRead = markRead
        self.readMs = readMs
    }
}

// MARK: - Novels

public extension AppDatabase {
    func novel(id: Int64) async throws -> NovelRecord? {
        try await writer.read { try NovelRecord.fetchOne($0, key: id) }
    }

    func novel(sourceID: Int64, url: String) async throws -> NovelRecord? {
        try await writer.read { try Self.novel(sourceID: sourceID, url: url, db: $0) }
    }

    /// The stored novel for a source listing entry, inserting it if new. A known novel keeps its
    /// data, except a missing cover is filled in.
    func networkToLocalNovel(_ novel: NovelRecord) async throws -> NovelRecord {
        try await writer.write { db in
            if var stored = try Self.novel(sourceID: novel.sourceID, url: novel.url, db: db) {
                if stored.coverURL == nil, novel.coverURL != nil {
                    stored.coverURL = novel.coverURL
                    try stored.update(db)
                }
                return stored
            }
            var record = novel
            record.id = nil
            try record.insert(db)
            return record
        }
    }

    /// Applies what a source's details call returned and marks the novel initialized.
    @discardableResult
    func updateNovel(id: Int64, with details: NovelDetails, now: Millis = .now) async throws -> NovelRecord? {
        try await writer.write { db in
            guard var novel = try NovelRecord.fetchOne(db, key: id) else { return nil }
            novel.title = details.title ?? novel.title
            novel.author = details.author ?? novel.author
            novel.artist = details.artist ?? novel.artist
            novel.description = details.description ?? novel.description
            if let genres = details.genres {
                novel.genre = genres.joined(separator: ", ")
            }
            novel.status = details.status ?? novel.status
            novel.coverURL = details.coverURL ?? novel.coverURL
            novel.initialized = true
            novel.lastUpdate = now
            try novel.update(db)
            return novel
        }
    }

    func save(_ novel: NovelRecord) async throws -> NovelRecord {
        try await writer.write { db in
            var novel = novel
            try novel.save(db)
            return novel
        }
    }

    /// Adds to or removes from the library. Adding stamps `date_added`; removing clears categories.
    func setNovelFavorite(novelID: Int64, _ favorite: Bool, categories: [Int64] = [], now: Millis = .now) async throws {
        try await writer.write { db in
            guard var novel = try NovelRecord.fetchOne(db, key: novelID) else { return }
            novel.favorite = favorite
            if favorite {
                novel.dateAdded = now
            }
            try novel.update(db)
            try NovelCategoryLinkRecord.filter(NovelCategoryLinkRecord.CodingKeys.novelID == novelID).deleteAll(db)
            if favorite {
                for categoryID in Set(categories) {
                    var link = NovelCategoryLinkRecord(novelID: novelID, categoryID: categoryID)
                    try link.insert(db)
                }
            }
        }
    }

    /// The library (`kinds` nil = every kind), with chapter counts and progress.
    func novelLibrary(kinds: Set<NovelKind>? = nil) async throws -> [LibraryNovel] {
        try await writer.read { db in
            var sql = """
            SELECT n.*,
                (SELECT COUNT(*) FROM novel_chapter c WHERE c.novel_id = n._id AND c.read = 0) AS unread,
                (SELECT COUNT(*) FROM novel_chapter c WHERE c.novel_id = n._id AND c.read = 1) AS read_count,
                (SELECT COUNT(*) FROM novel_chapter c WHERE c.novel_id = n._id) AS total,
                (SELECT COALESCE(SUM(c.progress), 0) FROM novel_chapter c
                    WHERE c.novel_id = n._id AND c.read = 0) AS partial,
                (SELECT MAX(h.last_read) FROM novel_history h JOIN novel_chapter c ON c._id = h.chapter_id
                    WHERE c.novel_id = n._id) AS last_read,
                (SELECT MAX(c.date_fetch) FROM novel_chapter c WHERE c.novel_id = n._id) AS latest_fetch,
                (SELECT GROUP_CONCAT(k.category_id) FROM novel_categories k WHERE k.novel_id = n._id) AS category_ids,
                (SELECT COUNT(*) FROM novel_chapter c WHERE c.novel_id = n._id AND c.read = 0 AND c.date_fetch > 0
                    AND c.date_fetch > MAX(n.date_added, COALESCE((SELECT MAX(h.last_read) FROM novel_history h
                        JOIN novel_chapter x ON x._id = h.chapter_id WHERE x.novel_id = n._id), 0))
                ) AS new_chapters
            FROM novel n WHERE n.favorite = 1
            """
            var arguments = StatementArguments()
            if let kinds {
                let values = kinds.map(\.rawValue).sorted()
                sql += " AND n.kind IN (\(values.map { _ in "?" }.joined(separator: ",")))"
                arguments = StatementArguments(values)
            }
            sql += " ORDER BY n.title COLLATE NOCASE"
            return try LibraryNovel.fetchAll(db, sql: sql, arguments: arguments)
        }
    }

    // MARK: External ids

    /// Replaces the given providers' ids; providers not named are kept.
    func setNovelExternalIDs(novelID: Int64, _ ids: [String: String]) async throws {
        try await writer.write { db in
            for (provider, value) in ids {
                try NovelExternalIDRecord(novelID: novelID, provider: provider, value: value)
                    .insert(db, onConflict: .replace)
            }
        }
    }

    func novelExternalIDs(novelID: Int64) async throws -> [String: String] {
        try await writer.read { db in
            let rows = try NovelExternalIDRecord
                .filter(NovelExternalIDRecord.CodingKeys.novelID == novelID)
                .fetchAll(db)
            return Dictionary(rows.map { ($0.provider, $0.value) }, uniquingKeysWith: { first, _ in first })
        }
    }

    internal static func novel(sourceID: Int64, url: String, db: Database) throws -> NovelRecord? {
        try NovelRecord
            .filter(NovelRecord.CodingKeys.sourceID == sourceID && NovelRecord.CodingKeys.url == url)
            .fetchOne(db)
    }
}

// MARK: - Chapters

public extension AppDatabase {
    /// Chapters in source order (the source's first item first).
    func novelChapters(novelID: Int64) async throws -> [NovelChapterRecord] {
        try await writer.read { db in
            try NovelChapterRecord
                .filter(NovelChapterRecord.CodingKeys.novelID == novelID)
                .order(NovelChapterRecord.CodingKeys.sourceOrder)
                .fetchAll(db)
        }
    }

    func novelChapter(id: Int64) async throws -> NovelChapterRecord? {
        try await writer.read { try NovelChapterRecord.fetchOne($0, key: id) }
    }

    /// Stores the chapter list a source returned, in its order. New chapters get `date_fetch` =
    /// `now`; known ones (same url) keep their read state and locator and take the source's
    /// details; chapters the source dropped are removed unless they carry state or history.
    ///
    /// The first sync of a novel is never "new": its chapters get `date_fetch` = 0.
    ///
    /// - Returns: how many chapters were new (0 on a first sync).
    @discardableResult
    func syncNovelChapters(_ list: [NovelChapterRecord], novelID: Int64, now: Millis = .now) async throws -> Int {
        try await writer.write { db in
            let stored = try NovelChapterRecord.filter(NovelChapterRecord.CodingKeys.novelID == novelID).fetchAll(db)
            var byURL = Dictionary(stored.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
            let firstSync = stored.isEmpty
            var added = 0
            for (order, incoming) in list.enumerated() {
                if var chapter = byURL.removeValue(forKey: incoming.url) {
                    chapter.name = incoming.name
                    chapter.number = incoming.number
                    chapter.volume = incoming.volume
                    chapter.sourceOrder = order
                    chapter.dateUpload = incoming.dateUpload
                    try chapter.update(db)
                } else {
                    var chapter = incoming
                    chapter.id = nil
                    chapter.novelID = novelID
                    chapter.sourceOrder = order
                    chapter.dateFetch = firstSync ? 0 : now
                    try chapter.insert(db)
                    added += firstSync ? 0 : 1
                }
            }
            let withHistory = try Set(Int64.fetchAll(db, sql: """
            SELECT h.chapter_id FROM novel_history h JOIN novel_chapter c ON c._id = h.chapter_id
            WHERE c.novel_id = ?
            """, arguments: [novelID]))
            for gone in byURL.values where !gone.hasState {
                guard let id = gone.id, !withHistory.contains(id) else { continue }
                _ = try NovelChapterRecord.deleteOne(db, key: id)
            }
            return added
        }
    }

    /// Marks chapters read or unread. Unread also clears the locator and progress, so it starts over.
    func setNovelChaptersRead(chapterIDs: [Int64], _ read: Bool) async throws {
        guard !chapterIDs.isEmpty else { return }
        try await writer.write { db in
            let marks = chapterIDs.map { _ in "?" }.joined(separator: ",")
            let reset = read ? "" : ", locator = NULL, progress = 0"
            try db.execute(
                sql: "UPDATE novel_chapter SET read = ?\(reset) WHERE _id IN (\(marks))",
                arguments: StatementArguments([read ? 1 : 0] + chapterIDs.map { Int($0) })
            )
        }
    }

    func setNovelChaptersBookmark(chapterIDs: [Int64], _ bookmark: Bool) async throws {
        guard !chapterIDs.isEmpty else { return }
        try await writer.write { db in
            let marks = chapterIDs.map { _ in "?" }.joined(separator: ",")
            try db.execute(
                sql: "UPDATE novel_chapter SET bookmark = ? WHERE _id IN (\(marks))",
                arguments: StatementArguments([bookmark ? 1 : 0] + chapterIDs.map { Int($0) })
            )
        }
    }

    /// One progress write from the reader: locator and progress, the read mark (which never
    /// clears it), `last_read` and history. Incognito callers skip this entirely.
    func saveNovelProgress(chapterID: Int64, _ progress: NovelProgress, at time: Millis = .now) async throws {
        try await writer.write { db in
            guard var chapter = try NovelChapterRecord.fetchOne(db, key: chapterID) else { return }
            chapter.locator = progress.locator
            chapter.progress = min(1, max(0, progress.progress))
            chapter.read = chapter.read || progress.markRead
            chapter.lastRead = max(chapter.lastRead, time)
            try chapter.update(db)
            try db.execute(
                sql: """
                INSERT INTO novel_history (chapter_id, last_read, read_duration_ms) VALUES (?, ?, ?)
                ON CONFLICT(chapter_id) DO UPDATE SET
                    last_read = MAX(last_read, excluded.last_read),
                    read_duration_ms = read_duration_ms + excluded.read_duration_ms
                """,
                arguments: [chapterID, time, max(0, progress.readMs)]
            )
        }
    }

    /// Flags chapters as saved on this device (the file itself is the app's to write).
    func setNovelChaptersDownloaded(chapterIDs: [Int64], _ downloaded: Bool) async throws {
        guard !chapterIDs.isEmpty else { return }
        try await writer.write { db in
            let marks = chapterIDs.map { _ in "?" }.joined(separator: ",")
            try db.execute(
                sql: "UPDATE novel_chapter SET downloaded = ? WHERE _id IN (\(marks))",
                arguments: StatementArguments([downloaded ? 1 : 0] + chapterIDs.map { Int($0) })
            )
        }
    }

    /// The novels that have at least one downloaded chapter.
    func novelIDsWithDownloads() async throws -> Set<Int64> {
        try await writer.read { db in
            try Set(Int64.fetchAll(db, sql: "SELECT DISTINCT novel_id FROM novel_chapter WHERE downloaded = 1"))
        }
    }

    /// The newest read chapters, one per novel, for Recents.
    func novelRecents(limit: Int = 100) async throws -> [NovelRecent] {
        try await writer.read { db in
            try NovelRecent.fetchAll(db, sql: """
            SELECT n.*, c._id AS chapter_id, c.name AS chapter_name, c.progress AS chapter_progress,
                c.read AS chapter_read, h.last_read AS history_last_read
            FROM novel_history h
            JOIN novel_chapter c ON c._id = h.chapter_id
            JOIN novel n ON n._id = c.novel_id
            WHERE h.last_read = (
                SELECT MAX(h2.last_read) FROM novel_history h2 JOIN novel_chapter c2 ON c2._id = h2.chapter_id
                WHERE c2.novel_id = n._id)
            GROUP BY n._id
            ORDER BY h.last_read DESC
            LIMIT ?
            """, arguments: [limit])
        }
    }

    /// Chapters that library updates found in library novels, newest first. Chapters present at a novel's first
    /// fetch have no fetch date and never appear.
    func novelUpdates(since: Millis = 0, limit: Int = 200) async throws -> [NovelUpdate] {
        try await writer.read { db in
            try NovelUpdate.fetchAll(db, sql: """
            SELECT n.*, c._id AS chapter_id, c.name AS chapter_name, c.number AS chapter_number,
                c.read AS chapter_read, c.date_fetch AS chapter_fetched
            FROM novel_chapter c JOIN novel n ON n._id = c.novel_id
            WHERE n.favorite = 1 AND c.date_fetch > ?
            ORDER BY c.date_fetch DESC, c.source_order DESC
            LIMIT ?
            """, arguments: [since, limit])
        }
    }

    /// Clears the reading history of one novel (read marks stay).
    func removeNovelHistory(novelID: Int64) async throws {
        try await writer.write { db in
            try db.execute(sql: """
            DELETE FROM novel_history WHERE chapter_id IN (SELECT _id FROM novel_chapter WHERE novel_id = ?)
            """, arguments: [novelID])
        }
    }
}

// MARK: - Categories

public extension AppDatabase {
    func novelCategories() async throws -> [NovelCategoryRecord] {
        try await writer.read { try NovelCategoryRecord.order(NovelCategoryRecord.CodingKeys.order).fetchAll($0) }
    }

    func createNovelCategory(named name: String) async throws -> NovelCategoryRecord {
        try await writer.write { db in
            let last = try Int.fetchOne(db, sql: "SELECT MAX(sort) FROM novel_category") ?? -1
            var category = NovelCategoryRecord(name: name, order: last + 1)
            try category.insert(db)
            return category
        }
    }

    func renameNovelCategory(id: Int64, to name: String) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE novel_category SET name = ? WHERE _id = ?", arguments: [name, id])
        }
    }

    func deleteNovelCategory(id: Int64) async throws {
        try await writer.write { db in
            _ = try NovelCategoryRecord.deleteOne(db, key: id)
        }
    }

    /// Sets the order of all categories to the given id order.
    func reorderNovelCategories(_ ids: [Int64]) async throws {
        try await writer.write { db in
            for (order, id) in ids.enumerated() {
                try db.execute(sql: "UPDATE novel_category SET sort = ? WHERE _id = ?", arguments: [order, id])
            }
        }
    }

    /// Replaces a novel's categories.
    func setNovelCategories(novelID: Int64, _ categoryIDs: [Int64]) async throws {
        try await writer.write { db in
            try NovelCategoryLinkRecord.filter(NovelCategoryLinkRecord.CodingKeys.novelID == novelID).deleteAll(db)
            for categoryID in Set(categoryIDs) {
                var link = NovelCategoryLinkRecord(novelID: novelID, categoryID: categoryID)
                try link.insert(db)
            }
        }
    }

    func novelCategoryIDs(novelID: Int64) async throws -> [Int64] {
        try await writer.read { db in
            try Int64.fetchAll(
                db,
                sql: "SELECT category_id FROM novel_categories WHERE novel_id = ? ORDER BY category_id",
                arguments: [novelID]
            )
        }
    }
}

// MARK: - Tracks

public extension AppDatabase {
    func novelTracks(novelID: Int64) async throws -> [NovelTrackRecord] {
        try await writer.read { db in
            try NovelTrackRecord
                .filter(NovelTrackRecord.CodingKeys.novelID == novelID)
                .order(NovelTrackRecord.CodingKeys.trackerID)
                .fetchAll(db)
        }
    }

    /// Inserts or replaces the novel's record for that tracker (one per tracker).
    @discardableResult
    func saveNovelTrack(_ track: NovelTrackRecord) async throws -> NovelTrackRecord {
        try await writer.write { db in
            var track = track
            track.id = nil
            try track.insert(db)
            return track
        }
    }

    func deleteNovelTrack(novelID: Int64, trackerID: Int) async throws {
        try await writer.write { db in
            typealias Columns = NovelTrackRecord.CodingKeys
            _ = try NovelTrackRecord
                .filter(Columns.novelID == novelID && Columns.trackerID == trackerID)
                .deleteAll(db)
        }
    }
}

// MARK: - Plugin repositories

public extension AppDatabase {
    func novelSourceRepos() async throws -> [NovelSourceRepoRecord] {
        try await writer.read {
            try NovelSourceRepoRecord
                .order(NovelSourceRepoRecord.CodingKeys.position, NovelSourceRepoRecord.CodingKeys.addedAt)
                .fetchAll($0)
        }
    }

    /// Adds a repository, or updates the name and kind of the one with the same url (keeping its position).
    @discardableResult
    func saveNovelSourceRepo(_ repo: NovelSourceRepoRecord) async throws -> NovelSourceRepoRecord {
        try await writer.write { db in
            if var stored = try NovelSourceRepoRecord
                .filter(NovelSourceRepoRecord.CodingKeys.url == repo.url).fetchOne(db) {
                stored.name = repo.name
                stored.kind = repo.kind
                try stored.update(db)
                return stored
            }
            var record = repo
            record.id = nil
            record.position = try (Int.fetchOne(db, sql: "SELECT MAX(position) FROM novel_source_repo") ?? -1) + 1
            try record.insert(db)
            return record
        }
    }

    func removeNovelSourceRepo(url: String) async throws {
        try await writer.write { db in
            _ = try NovelSourceRepoRecord.filter(NovelSourceRepoRecord.CodingKeys.url == url).deleteAll(db)
        }
    }

    /// Sets the order of all repositories to the given url order.
    func reorderNovelSourceRepos(_ urls: [String]) async throws {
        try await writer.write { db in
            for (position, url) in urls.enumerated() {
                try db.execute(
                    sql: "UPDATE novel_source_repo SET position = ? WHERE url = ?",
                    arguments: [position, url]
                )
            }
        }
    }
}
