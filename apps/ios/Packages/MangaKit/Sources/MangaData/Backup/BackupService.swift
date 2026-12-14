import Foundation
import GRDB
import MangaCore

/// What a restore did, for the summary J2K shows afterwards.
public struct RestoreResult: Equatable, Sendable {
    public var mangaRestored = 0
    public var chaptersAdded = 0
    public var categoriesCreated = 0
    /// Sources in the backup, by ID, with the name the backup gives them.
    public var sources: [Int64: String] = [:]
    public var errors: [String] = []
    public var mediaRestored = 0
    public var episodesAdded = 0
    public var mediaCategoriesCreated = 0
    /// Media sources in the backup, by ID, with the name the backup gives them.
    public var mediaSources: [Int64: String] = [:]
    /// Media settings from `ShioriExtras`, for the app to apply to its preferences.
    public var settings: [BackupSetting] = []
    public var novelsRestored = 0
    public var novelChaptersAdded = 0
    public var novelCategoriesCreated = 0
    public var novelReposAdded = 0
    /// Novel sources in the backup, by ID, with the name the backup gives them.
    public var novelSources: [Int64: String] = [:]
    /// The backup's Binge queue (7704), for the app to merge into its own (`BackupQueueEntry.merged`).
    public var queue: [BackupQueueEntry] = []
    /// The backup's manga source repos (`ShioriExtras` 7), for the app to merge into its lists
    /// (`BackupMangaSourceRepo.toRestore`).
    public var mangaRepos: [BackupMangaSourceRepo] = []
}

public enum BackupError: Error, Equatable, LocalizedError {
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case let .unreadable(reason): "This is not a Tachiyomi backup (\(reason))."
        }
    }
}

public extension Backup {
    /// Reads a `.tachibk` / `.proto.gz` file (gzipped protobuf), or plain protobuf.
    static func decode(_ data: Data) throws -> Backup {
        do {
            let raw = Gzip.isGzip(data) ? try Gzip.decompress(data) : data
            return try Backup(protobuf: raw)
        } catch let error as Protobuf.DecodingError {
            throw BackupError.unreadable(error.reason)
        } catch {
            throw BackupError.unreadable("could not decompress")
        }
    }

    /// The `.tachibk` bytes: gzipped protobuf, readable by J2K and Mihon.
    func encoded() throws -> Data {
        try Gzip.compress(protobuf())
    }

    /// J2K's file name: `tachiyomi_2026-11-10_22-30.tachibk`.
    static func fileName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm"
        return "tachiyomi_\(formatter.string(from: date)).tachibk"
    }
}

public extension AppDatabase {
    /// Builds a backup of the library: manga, chapters, categories, history and tracking.
    /// Mirrors J2K's `BackupCreator` with every option on. Media (anime, TV, movies) goes in
    /// Aniyomi's fields after the manga, which keep their bytes (`MediaBackupCreate`).
    func createBackup(
        sourceNames: [Int64: String] = [:],
        media options: MediaBackupOptions = MediaBackupOptions()
    ) async throws -> Backup {
        try await writer.read { db in
            let categories = try CategoryRecord.order(CategoryRecord.CodingKeys.order).fetchAll(db)
            let orderByID = Dictionary(uniqueKeysWithValues: categories.compactMap { category in category.id.map { (
                $0,
                category.order
            ) } })
            let library = try MangaRecord.filter(MangaRecord.CodingKeys.favorite == true).fetchAll(db)
            var backup = Backup()
            backup.categories = categories.map { BackupCategory(name: $0.name, order: $0.order, flags: $0.flags) }
            var sourceIDs = Set<Int64>()
            for manga in library {
                guard let mangaID = manga.id else { continue }
                sourceIDs.insert(manga.source)
                try backup.manga.append(Self.backupEntry(for: manga, id: mangaID, orderByID: orderByID, db: db))
            }
            let storedNames = try SourceRecord.fetchAll(db)
            let names = Dictionary(storedNames.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
                .merging(sourceNames) { _, given in given }
            backup.sources = sourceIDs.sorted().map { BackupSource(name: names[$0] ?? "", sourceID: $0) }
            try Self.addMedia(to: &backup, options: options, db: db)
            return backup
        }
    }

    /// Restores a backup into the library, merging with what is there. Mirrors J2K's
    /// `BackupRestorer`: categories by name, manga by source and URL, chapter state, history
    /// (latest read wins) and tracking.
    @discardableResult
    func restore(_ backup: Backup, now: Millis = .now, includeNovels: Bool = true) async throws -> RestoreResult {
        try await writer.write { db in
            var result = RestoreResult()
            for source in backup.sources {
                result.sources[source.sourceID] = source.name
                if !source.name.isEmpty, try SourceRecord.fetchOne(db, key: source.sourceID) == nil {
                    try SourceRecord(id: source.sourceID, name: source.name, lang: "").insert(db)
                }
            }
            let categoryIDs = try Self.restoreCategories(backup.categories, db: db, result: &result)
            for entry in backup.manga {
                if result.sources[entry.source] == nil {
                    result.sources[entry.source] = ""
                }
                do {
                    try Self.restoreManga(entry, categoryIDs: categoryIDs, now: now, db: db, result: &result)
                } catch {
                    result.errors.append("\(entry.title): \(error.localizedDescription)")
                }
            }
            result.queue = backup.queue
            result.mangaRepos = backup.extras?.mangaRepos ?? []
            try Self.restoreMedia(backup, now: now, db: db, result: &result)
            if includeNovels {
                try Self.restoreNovels(backup, now: now, db: db, result: &result)
            }
            return result
        }
    }

    /// One manga of a backup with its chapters, categories, tracking and history.
    static func backupEntry(
        for manga: MangaRecord,
        id mangaID: Int64,
        orderByID: [Int64: Int],
        db: Database
    ) throws -> BackupManga {
        var entry = BackupManga(source: manga.source, url: manga.url)
        entry.title = manga.title
        entry.artist = manga.artist
        entry.author = manga.author
        entry.description = manga.description
        entry.genre = manga.sManga.genres
        entry.status = manga.status
        entry.thumbnailURL = manga.thumbnailURL
        entry.dateAdded = manga.dateAdded
        entry.favorite = manga.favorite
        entry.chapterFlags = manga.chapterFlags
        entry.excludedScanlators = manga.excludedScanlators.sorted()
        entry.viewerFlags = manga.viewerFlags
        entry.updateStrategy = manga.updateStrategy

        let chapters = try ChapterRecord.filter(ChapterRecord.CodingKeys.mangaID == mangaID).fetchAll(db)
        entry.chapters = chapters.map(Self.backupChapter)
        let categoryIDs = try Int64.fetchAll(
            db,
            sql: "SELECT category_id FROM mangas_categories WHERE manga_id = ?",
            arguments: [mangaID]
        )
        entry.categories = categoryIDs.compactMap { orderByID[$0] }
        entry.tracking = try TrackRecord.filter(TrackRecord.CodingKeys.mangaID == mangaID).fetchAll(db)
            .map { track in
                var backup = BackupTracking(syncID: track.syncID)
                backup.libraryID = track.libraryID ?? 0
                backup.mediaID = track.mediaID
                backup.trackingURL = track.trackingURL
                backup.title = track.title
                backup.lastChapterRead = Float(track.lastChapterRead)
                backup.totalChapters = track.totalChapters
                backup.score = Float(track.score)
                backup.status = track.status
                backup.startedReadingDate = track.startDate
                backup.finishedReadingDate = track.finishDate
                backup.isPrivate = track.isPrivate
                return backup
            }
        entry.history = try Row.fetchAll(db, sql: """
        SELECT c.url, h.history_last_read, h.history_time_read FROM history h
        JOIN chapters c ON c._id = h.history_chapter_id WHERE c.manga_id = ?
        """, arguments: [mangaID]).map { row in
            BackupHistory(url: row[0], lastRead: row[1] ?? 0, readDuration: row[2] ?? 0)
        }
        return entry
    }

    private static func backupChapter(_ chapter: ChapterRecord) -> BackupChapter {
        var backup = BackupChapter(url: chapter.url, name: chapter.name)
        backup.scanlator = chapter.scanlator
        backup.read = chapter.read
        backup.bookmark = chapter.bookmark
        backup.lastPageRead = chapter.lastPageRead
        backup.dateFetch = chapter.dateFetch
        backup.dateUpload = chapter.dateUpload
        backup.chapterNumber = Float(chapter.chapterNumber)
        backup.sourceOrder = chapter.sourceOrder
        backup.pagesLeft = chapter.pagesLeft
        return backup
    }

    /// Backup category order → local category ID, creating missing categories.
    private static func restoreCategories(
        _ categories: [BackupCategory],
        db: Database,
        result: inout RestoreResult
    ) throws -> [Int: Int64] {
        var existing = try CategoryRecord.fetchAll(db)
        var ids: [Int: Int64] = [:]
        for category in categories {
            if let match = existing.first(where: { $0.name.caseInsensitiveCompare(category.name) == .orderedSame }),
               let id = match.id {
                ids[category.order] = id
                continue
            }
            let nextOrder = (existing.map(\.order).max() ?? -1) + 1
            var record = CategoryRecord(name: category.name, order: nextOrder, flags: category.flags)
            try record.insert(db)
            existing.append(record)
            if let id = record.id {
                ids[category.order] = id
            }
            result.categoriesCreated += 1
        }
        return ids
    }

    private static func restoreManga(
        _ entry: BackupManga,
        categoryIDs: [Int: Int64],
        now: Millis,
        db: Database,
        result: inout RestoreResult
    ) throws {
        var manga = try MangaRecord
            .filter(MangaRecord.CodingKeys.url == entry.url && MangaRecord.CodingKeys.source == entry.source)
            .fetchOne(db) ?? MangaRecord(source: entry.source, manga: SManga(url: entry.url, title: entry.title))
        if manga.id == nil || !manga.initialized {
            manga.title = entry.title.isEmpty ? manga.title : entry.title
            manga.artist = entry.artist
            manga.author = entry.author
            manga.description = entry.description
            manga.genre = entry.genre.isEmpty ? nil : entry.genre.joined(separator: ", ")
            manga.status = entry.status
            manga.thumbnailURL = entry.thumbnailURL ?? manga.thumbnailURL
            manga.initialized = entry.description != nil
        }
        manga.favorite = manga.favorite || entry.favorite
        if entry.dateAdded > 0 {
            manga.dateAdded = entry.dateAdded
        }
        manga.chapterFlags = entry.chapterFlags
        manga.excludedScanlators.formUnion(entry.excludedScanlators)
        if let viewer = entry.viewerFlags {
            manga.viewerFlags = viewer
        }
        manga.updateStrategy = entry.updateStrategy
        try manga.save(db)
        guard let mangaID = manga.id else { return }
        result.mangaRestored += 1

        let chapters = try restoreChapters(entry.chapters, manga: manga, now: now, db: db, result: &result)

        let linked = try Set(Int64.fetchAll(
            db,
            sql: "SELECT category_id FROM mangas_categories WHERE manga_id = ?",
            arguments: [mangaID]
        ))
        for order in entry.categories {
            guard let categoryID = categoryIDs[order], !linked.contains(categoryID) else { continue }
            var link = MangaCategoryRecord(mangaID: mangaID, categoryID: categoryID)
            try link.insert(db)
        }

        try restoreHistory(entry.history, chapters: chapters, db: db)
        try restoreTracking(entry.tracking, mangaID: mangaID, db: db)
    }

    private static func restoreChapters(
        _ backups: [BackupChapter],
        manga: MangaRecord,
        now: Millis,
        db: Database,
        result: inout RestoreResult
    ) throws -> [ChapterRecord] {
        guard let mangaID = manga.id else { return [] }
        let dateAdded = manga.dateAdded
        var chapters = try ChapterRecord.filter(ChapterRecord.CodingKeys.mangaID == mangaID).fetchAll(db)
        for backup in backups {
            if var stored = chapters.first(where: { $0.url == backup.url }) {
                stored.read = stored.read || backup.read
                stored.bookmark = stored.bookmark || backup.bookmark
                if !stored.read, backup.lastPageRead > stored.lastPageRead {
                    stored.lastPageRead = backup.lastPageRead
                    stored.pagesLeft = backup.pagesLeft
                }
                // J2K's restore keeps only read state for known chapters, but a chapter this
                // device never saw arrive as an update (fetched with the manga, by sync, or by
                // an earlier restore) takes the backup's fetch time, so the backup's updates
                // history shows in Recents.
                if backup.dateFetch > 0, stored.dateFetch <= dateAdded {
                    stored.dateFetch = backup.dateFetch
                }
                try stored.update(db)
            } else {
                var chapter = ChapterRecord(
                    mangaID: mangaID,
                    chapter: SChapter(
                        url: backup.url,
                        name: backup.name,
                        dateUpload: backup.dateUpload,
                        chapterNumber: backup.chapterNumber,
                        scanlator: backup.scanlator
                    ),
                    sourceOrder: backup.sourceOrder
                )
                chapter.read = backup.read
                chapter.bookmark = backup.bookmark
                chapter.lastPageRead = backup.lastPageRead
                chapter.pagesLeft = backup.pagesLeft
                chapter.dateFetch = backup.dateFetch > 0 ? backup.dateFetch : now
                try chapter.insert(db)
                chapters.append(chapter)
                result.chaptersAdded += 1
            }
        }
        return chapters
    }

    /// History by chapter URL; the latest read time and the longest reading time win.
    private static func restoreHistory(_ histories: [BackupHistory], chapters: [ChapterRecord], db: Database) throws {
        for history in histories {
            guard let chapterID = chapters.first(where: { $0.url == history.url })?.id else { continue }
            try db.execute(
                sql: """
                INSERT INTO history (history_chapter_id, history_last_read, history_time_read) VALUES (?, ?, ?)
                ON CONFLICT(history_chapter_id) DO UPDATE SET
                    history_last_read = MAX(COALESCE(history_last_read, 0), excluded.history_last_read),
                    history_time_read = MAX(COALESCE(history_time_read, 0), excluded.history_time_read)
                """,
                arguments: [chapterID, history.lastRead, history.readDuration]
            )
        }
    }

    private static func restoreTracking(_ tracks: [BackupTracking], mangaID: Int64, db: Database) throws {
        for tracking in tracks {
            var track = TrackRecord(
                mangaID: mangaID,
                syncID: tracking.syncID,
                mediaID: tracking.mediaID,
                libraryID: tracking.libraryID == 0 ? nil : tracking.libraryID,
                title: tracking.title,
                lastChapterRead: Double(tracking.lastChapterRead),
                totalChapters: tracking.totalChapters,
                status: tracking.status,
                score: Double(tracking.score),
                trackingURL: tracking.trackingURL,
                startDate: tracking.startedReadingDate,
                finishDate: tracking.finishedReadingDate,
                isPrivate: tracking.isPrivate
            )
            // The table replaces on (manga, tracker), as J2K's.
            try track.insert(db)
        }
    }
}
