import Foundation
import GRDB
import MangaCore

/// The app's database. Mirrors J2K's `DatabaseHelper`: one object with the queries the screens
/// and jobs need, grouped by table in extensions.
public final class AppDatabase: Sendable {
    public let writer: any DatabaseWriter

    public init(_ writer: any DatabaseWriter) throws {
        self.writer = writer
        try Schema.migrator().migrate(writer)
    }

    /// The database file in Application Support.
    public static func onDisk(at url: URL? = nil) throws -> AppDatabase {
        let url = try url ?? FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("tachiyomi.sqlite")
        var configuration = Configuration()
        configuration.label = "Tachiyomi"
        return try AppDatabase(DatabasePool(path: url.path, configuration: configuration))
    }

    public static func inMemory() throws -> AppDatabase {
        try AppDatabase(DatabaseQueue())
    }
}

// MARK: - Manga

public extension AppDatabase {
    func manga(id: Int64) async throws -> MangaRecord? {
        try await writer.read { try MangaRecord.fetchOne($0, key: id) }
    }

    func manga(url: String, source: Int64) async throws -> MangaRecord? {
        try await writer.read { db in
            try MangaRecord
                .filter(MangaRecord.CodingKeys.url == url && MangaRecord.CodingKeys.source == source)
                .fetchOne(db)
        }
    }

    /// The stored manga for a source listing entry, inserting it if new. Mirrors J2K's
    /// `networkToLocalManga`: a known manga keeps its data, except a missing thumbnail is filled in.
    func networkToLocalManga(_ manga: SManga, source: Int64) async throws -> MangaRecord {
        try await writer.write { db in
            if var stored = try MangaRecord
                .filter(MangaRecord.CodingKeys.url == manga.url && MangaRecord.CodingKeys.source == source)
                .fetchOne(db) {
                if !stored.favorite, stored.thumbnailURL == nil, let thumbnail = manga.thumbnailURL {
                    stored.thumbnailURL = thumbnail
                    try stored.update(db)
                }
                return stored
            }
            var record = MangaRecord(source: source, manga: manga)
            try record.insert(db)
            return record
        }
    }

    func save(_ manga: MangaRecord) async throws -> MangaRecord {
        try await writer.write { db in
            var manga = manga
            try manga.save(db)
            return manga
        }
    }

    /// Stores details a source returned.
    func updateDetails(mangaID: Int64, from network: SManga) async throws -> MangaRecord? {
        try await writer.write { db in
            guard var manga = try MangaRecord.fetchOne(db, key: mangaID) else { return nil }
            // The user's edits stay on top of whatever the source now says.
            let custom = try MangaCustomInfo.fetchOne(db, key: mangaID)
            custom?.restoreSource(to: &manga)
            manga.apply(network)
            manga.initialized = true
            if var info = custom {
                info.recordSource(from: manga)
                try info.update(db)
                info.applyEdits(to: &manga)
            }
            try manga.update(db)
            return manga
        }
    }

    /// Adds to or removes from the library. Adding stamps `date_added`; removing clears categories.
    func setFavorite(mangaID: Int64, _ favorite: Bool, categories: [Int64] = []) async throws {
        try await writer.write { db in
            guard var manga = try MangaRecord.fetchOne(db, key: mangaID) else { return }
            manga.favorite = favorite
            if favorite {
                manga.dateAdded = .now
            }
            try manga.update(db)
            try MangaCategoryRecord.filter(MangaCategoryRecord.CodingKeys.mangaID == mangaID).deleteAll(db)
            if favorite {
                for categoryID in categories where categoryID != CategoryRecord.defaultID {
                    var link = MangaCategoryRecord(mangaID: mangaID, categoryID: categoryID)
                    try link.insert(db)
                }
            }
        }
    }
}

// MARK: - Library

/// A library entry with the counts J2K's library shows. Mirrors `LibraryManga`.
public struct LibraryManga: Hashable, Sendable, FetchableRecord, Identifiable {
    public var manga: MangaRecord
    public var unread: Int
    public var read: Int
    public var bookmarks: Int
    public var totalChapters: Int
    /// When a chapter of this manga was last read, 0 if never.
    public var lastRead: Millis
    /// Newest `date_fetch` among its chapters.
    public var latestFetch: Millis
    /// Categories it belongs to; empty means the default category.
    public var categoryIDs: [Int64]

    public var id: Int64 {
        manga.id ?? 0
    }

    public init(row: Row) throws {
        manga = try MangaRecord(row: row)
        unread = row["unread"] ?? 0
        read = row["read_count"] ?? 0
        bookmarks = row["bookmarks"] ?? 0
        totalChapters = row["total"] ?? 0
        lastRead = row["last_read"] ?? 0
        latestFetch = row["latest_fetch"] ?? 0
        let ids: String? = row["category_ids"]
        categoryIDs = (ids ?? "").split(separator: ",").compactMap { Int64($0) }
    }
}

public extension AppDatabase {
    static let librarySQL = """
    SELECT mangas.*,
        (SELECT COUNT(*) FROM chapters c WHERE c.manga_id = mangas._id AND c.read = 0
            AND \(ScanlatorFilter.visibleSQL(chapter: "c", manga: "mangas"))) AS unread,
        (SELECT COUNT(*) FROM chapters c WHERE c.manga_id = mangas._id AND c.read = 1) AS read_count,
        (SELECT COUNT(*) FROM chapters c WHERE c.manga_id = mangas._id AND c.bookmark = 1) AS bookmarks,
        (SELECT COUNT(*) FROM chapters c WHERE c.manga_id = mangas._id) AS total,
        (SELECT MAX(h.history_last_read) FROM history h JOIN chapters c ON c._id = h.history_chapter_id
            WHERE c.manga_id = mangas._id) AS last_read,
        (SELECT MAX(c.date_fetch) FROM chapters c WHERE c.manga_id = mangas._id) AS latest_fetch,
        (SELECT GROUP_CONCAT(mc.category_id) FROM mangas_categories mc WHERE mc.manga_id = mangas._id) AS category_ids
    FROM mangas
    WHERE mangas.favorite = 1
    ORDER BY mangas.title COLLATE NOCASE
    """

    func library() async throws -> [LibraryManga] {
        try await writer.read { try LibraryManga.fetchAll($0, sql: Self.librarySQL) }
    }

    /// The library, re-emitted whenever a table it reads from changes.
    func observeLibrary() -> AsyncValueObservation<[LibraryManga]> {
        ValueObservation
            .tracking { try LibraryManga.fetchAll($0, sql: Self.librarySQL) }
            .values(in: writer)
    }
}

// MARK: - Categories

public extension AppDatabase {
    func categories() async throws -> [CategoryRecord] {
        try await writer.read { try CategoryRecord.order(CategoryRecord.CodingKeys.order).fetchAll($0) }
    }

    func observeCategories() -> AsyncValueObservation<[CategoryRecord]> {
        ValueObservation
            .tracking { try CategoryRecord.order(CategoryRecord.CodingKeys.order).fetchAll($0) }
            .values(in: writer)
    }

    @discardableResult
    func createCategory(named name: String) async throws -> CategoryRecord {
        try await writer.write { db in
            let last = try Int.fetchOne(db, sql: "SELECT MAX(sort) FROM categories") ?? -1
            var category = CategoryRecord(name: name, order: last + 1)
            try category.insert(db)
            return category
        }
    }

    func renameCategory(id: Int64, to name: String) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE categories SET name = ? WHERE _id = ?", arguments: [name, id])
        }
    }

    func deleteCategory(id: Int64) async throws {
        _ = try await writer.write { try CategoryRecord.deleteOne($0, key: id) }
    }

    /// Stores a category's own manga sort: J2K's one-letter sort code in `manga_order`.
    func setCategorySort(id: Int64, code: String) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE categories SET manga_order = ? WHERE _id = ?", arguments: [code, id])
        }
    }

    /// Drops every category's own sort code so all follow the library sort again. Manual
    /// orders (manga IDs) are kept.
    func clearCategorySorts() async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE categories SET manga_order = '' WHERE length(manga_order) = 1")
        }
    }

    /// Stores the order of categories as given.
    func reorderCategories(_ ids: [Int64]) async throws {
        try await writer.write { db in
            for (order, id) in ids.enumerated() {
                try db.execute(sql: "UPDATE categories SET sort = ? WHERE _id = ?", arguments: [order, id])
            }
        }
    }

    func categoryIDs(mangaID: Int64) async throws -> [Int64] {
        try await writer.read { db in
            try Int64.fetchAll(
                db,
                sql: "SELECT category_id FROM mangas_categories WHERE manga_id = ?",
                arguments: [mangaID]
            )
        }
    }

    /// Replaces the categories of each manga with `categoryIDs` (empty = the default category).
    func setCategories(mangaIDs: [Int64], categoryIDs: [Int64]) async throws {
        try await writer.write { db in
            for mangaID in mangaIDs {
                try MangaCategoryRecord.filter(MangaCategoryRecord.CodingKeys.mangaID == mangaID).deleteAll(db)
                for categoryID in categoryIDs where categoryID != CategoryRecord.defaultID {
                    var link = MangaCategoryRecord(mangaID: mangaID, categoryID: categoryID)
                    try link.insert(db)
                }
            }
        }
    }
}

// MARK: - Chapters

/// What a chapter sync changed. Mirrors the pair `syncChaptersWithSource` returns.
public struct ChapterSyncResult: Sendable, Hashable {
    /// Chapters that are new to the user (re-added chapters and auto-read duplicates excluded).
    public var added: [ChapterRecord]
    public var removed: [ChapterRecord]
}

public enum ChapterSyncError: Error, Equatable, LocalizedError {
    case noChapters

    public var errorDescription: String? {
        "No chapters found"
    }
}

/// The comparison half of J2K's `syncChaptersWithSource`, without the database: which chapters
/// to add, change and delete, numbers recognised and re-uploads detected.
struct ChapterSyncPlan {
    var toAdd: [ChapterRecord] = []
    var toChange: [ChapterRecord] = []
    var toDelete: [ChapterRecord] = []
    private var reAddedURLs = Set<String>()
    private var duplicateReadURLs = Set<String>()

    init(
        sourceChapters: [SChapter],
        stored: [ChapterRecord],
        manga: MangaRecord,
        markDuplicateReadAsRead: Bool,
        now: Millis
    ) {
        let incoming = Self.records(from: sourceChapters, manga: manga)
        let byURL = Dictionary(stored.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        for chapter in incoming {
            if var existing = byURL[chapter.url] {
                if Self.differs(existing, chapter) {
                    existing.scanlator = chapter.scanlator
                    existing.name = chapter.name
                    existing.dateUpload = chapter.dateUpload
                    existing.chapterNumber = chapter.chapterNumber
                    existing.sourceOrder = chapter.sourceOrder
                    toChange.append(existing)
                }
            } else {
                toAdd.append(chapter)
            }
        }
        let incomingURLs = Set(incoming.map(\.url))
        toDelete = stored.filter { !incomingURLs.contains($0.url) }

        if markDuplicateReadAsRead {
            let readNumbers = Set(stored.filter { $0.read && $0.isRecognizedNumber }.map(\.chapterNumber))
            for index in toAdd.indices
                where toAdd[index].isRecognizedNumber && readNumbers.contains(toAdd[index].chapterNumber) {
                toAdd[index].read = true
                duplicateReadURLs.insert(toAdd[index].url)
            }
        }
        if !isEmpty {
            assignFetchDates(now: now)
        }
    }

    var isEmpty: Bool {
        toAdd.isEmpty && toChange.isEmpty && toDelete.isEmpty
    }

    var result: ChapterSyncResult {
        ChapterSyncResult(
            added: toAdd.filter { !reAddedURLs.contains($0.url) && !duplicateReadURLs.contains($0.url) },
            removed: toDelete.filter { chapter in !toAdd.contains { $0.url == chapter.url } }
        )
    }

    /// Fetch dates go up from the oldest new chapter, so sorting by fetch date keeps source order.
    /// A chapter replacing a deleted one with the same number keeps its read state and fetch date.
    private mutating func assignFetchDates(now: Millis) {
        let deletedNumbers = Set(toDelete.map(\.chapterNumber))
        let deletedReadNumbers = Set(toDelete.filter(\.read).map(\.chapterNumber))
        var fetchTime = now
        for index in toAdd.indices.reversed() {
            toAdd[index].dateFetch = fetchTime
            fetchTime += 1
            let number = toAdd[index].chapterNumber
            guard toAdd[index].isRecognizedNumber, deletedNumbers.contains(number) else { continue }
            if deletedReadNumbers.contains(number) {
                toAdd[index].read = true
            }
            if let original = toDelete.filter({ $0.chapterNumber == number }).min(by: { $0.dateFetch < $1.dateFetch }) {
                toAdd[index].dateFetch = original.dateFetch
            }
            reAddedURLs.insert(toAdd[index].url)
        }
    }

    private static func records(from chapters: [SChapter], manga: MangaRecord) -> [ChapterRecord] {
        var seen = Set<String>()
        let mangaID = manga.id ?? 0
        return chapters
            .filter { seen.insert($0.url).inserted }
            .enumerated()
            .map { index, chapter in
                var record = ChapterRecord(mangaID: mangaID, chapter: chapter, sourceOrder: index)
                record.name = ChapterSanitizer.sanitize(chapter.name, mangaTitle: manga.title)
                record.chapterNumber = Double(ChapterRecognition.parseChapterNumber(
                    name: record.name,
                    mangaTitle: manga.title,
                    current: chapter.chapterNumber
                ))
                return record
            }
    }

    private static func differs(_ stored: ChapterRecord, _ incoming: ChapterRecord) -> Bool {
        stored.scanlator != incoming.scanlator || stored.name != incoming.name
            || stored.dateUpload != incoming.dateUpload || stored.chapterNumber != incoming.chapterNumber
            || stored.sourceOrder != incoming.sourceOrder
    }
}

public extension AppDatabase {
    /// Chapters of a manga in source order (newest first).
    func chapters(mangaID: Int64) async throws -> [ChapterRecord] {
        try await writer.read { db in
            try ChapterRecord
                .filter(ChapterRecord.CodingKeys.mangaID == mangaID)
                .order(ChapterRecord.CodingKeys.sourceOrder)
                .fetchAll(db)
        }
    }

    func observeChapters(mangaID: Int64) -> AsyncValueObservation<[ChapterRecord]> {
        ValueObservation
            .tracking { db in
                try ChapterRecord
                    .filter(ChapterRecord.CodingKeys.mangaID == mangaID)
                    .order(ChapterRecord.CodingKeys.sourceOrder)
                    .fetchAll(db)
            }
            .values(in: writer)
    }

    /// Merges the chapter list a source returned into the database. Port of J2K's
    /// `syncChaptersWithSource`: new chapters are inserted, changed ones updated, missing ones
    /// deleted, numbers recognised, and chapters a source re-uploads keep their read state and
    /// fetch date.
    ///
    /// - Parameter markDuplicateReadAsRead: J2K's "mark duplicate read chapters as read" for new
    ///   chapters whose number was already read.
    @discardableResult
    func syncChapters(
        _ sourceChapters: [SChapter],
        manga: MangaRecord,
        markDuplicateReadAsRead: Bool = false,
        now: Millis = .now
    ) async throws -> ChapterSyncResult {
        guard !sourceChapters.isEmpty else { throw ChapterSyncError.noChapters }
        guard let mangaID = manga.id else { return ChapterSyncResult(added: [], removed: []) }

        return try await writer.write { db in
            let dbChapters = try ChapterRecord.filter(ChapterRecord.CodingKeys.mangaID == mangaID).fetchAll(db)
            var plan = ChapterSyncPlan(
                sourceChapters: sourceChapters,
                stored: dbChapters,
                manga: manga,
                markDuplicateReadAsRead: markDuplicateReadAsRead,
                now: now
            )

            var stored = manga
            if plan.isEmpty {
                let newest = dbChapters.map(\.dateUpload).max() ?? 0
                if newest != 0, newest != manga.lastUpdate {
                    stored.lastUpdate = newest
                    try stored.update(db)
                }
                return ChapterSyncResult(added: [], removed: [])
            }

            for chapter in plan.toDelete {
                _ = try chapter.delete(db)
            }
            for index in plan.toAdd.indices {
                try plan.toAdd[index].insert(db)
            }
            for chapter in plan.toChange {
                try chapter.update(db)
            }

            let newest = try Millis.fetchOne(
                db,
                sql: "SELECT MAX(date_upload) FROM chapters WHERE manga_id = ?",
                arguments: [mangaID]
            ) ?? 0
            if newest != 0 {
                stored.lastUpdate = newest
            } else if !plan.toAdd.isEmpty {
                stored.lastUpdate = now
            }
            try stored.update(db)
            return plan.result
        }
    }

    /// Marks chapters read or unread. Unread chapters lose their progress, as in J2K. With
    /// `finishedAt`, chapters marked read are logged as finished then (once per chapter).
    func setRead(chapterIDs: [Int64], _ read: Bool, finishedAt: Millis? = nil) async throws {
        try await writer.write { db in
            for id in chapterIDs {
                if read {
                    try db.execute(sql: "UPDATE chapters SET read = 1 WHERE _id = ?", arguments: [id])
                } else {
                    try db.execute(
                        sql: "UPDATE chapters SET read = 0, last_page_read = 0, pages_left = 0 WHERE _id = ?",
                        arguments: [id]
                    )
                }
            }
            if read, let finishedAt {
                try HabitsSchema.logFinishes(db, chapterIDs: chapterIDs, at: finishedAt)
            }
        }
    }

    func setBookmark(chapterIDs: [Int64], _ bookmark: Bool) async throws {
        try await writer.write { db in
            for id in chapterIDs {
                try db.execute(sql: "UPDATE chapters SET bookmark = ? WHERE _id = ?", arguments: [bookmark, id])
            }
        }
    }

    /// Saves reader progress for a chapter. With `finishedAt`, a chapter read to its end is
    /// logged as finished then, unless it already was; returns whether it was newly logged.
    @discardableResult
    func setProgress(
        chapterID: Int64,
        lastPageRead: Int,
        pagesLeft: Int,
        read: Bool,
        finishedAt: Millis? = nil
    ) async throws -> Bool {
        try await writer.write { db in
            try db.execute(
                sql: "UPDATE chapters SET last_page_read = ?, pages_left = ?, read = (read OR ?) WHERE _id = ?",
                arguments: [lastPageRead, pagesLeft, read, chapterID]
            )
            guard read, let finishedAt else { return false }
            return try HabitsSchema.logFinishes(db, chapterIDs: [chapterID], at: finishedAt) > 0
        }
    }
}
