// swiftlint:disable function_body_length
import Foundation
import GRDB

/// The novel part of a backup (`docs/media-backup-format.md`, "Novels"). Written like the media part:
/// favourites by id, one page at a time when streaming.
extension AppDatabase {
    /// `novel_chapter.volume` (a number, -1 for none) as the backup's volume name.
    static func novelVolumeName(_ volume: Double) -> String {
        if volume < 0 {
            return ""
        }
        if volume.rounded() == volume {
            return String(Int64(volume))
        }
        return String(volume)
    }

    /// The inverse: the first number in a volume name ("2", "Volume 2", "Vol. 2.5"), -1 when there is none.
    static func novelVolumeNumber(_ name: String) -> Double {
        let characters = Array(name)
        guard let start = characters.firstIndex(where: \.isASCIIDigit) else { return -1 }
        var end = start
        var dot = false
        while end < characters.count {
            let character = characters[end]
            if character.isASCIIDigit {
                end += 1
            } else if character == ".", !dot, end + 1 < characters.count, characters[end + 1].isASCIIDigit {
                dot = true
                end += 1
            } else {
                break
            }
        }
        return Double(String(characters[start ..< end])) ?? -1
    }

    /// A cover that is a web address; a local file path never travels.
    private static func remoteCover(_ url: String?) -> String? {
        guard let url = url?.trimmingCharacters(in: .whitespaces), !url.isEmpty else { return nil }
        let lower = url.lowercased()
        if url.hasPrefix("/") || url.hasPrefix("~") || lower.hasPrefix("file:") {
            return nil
        }
        return url
    }

    static func novelRepos(db: Database) throws -> [BackupNovelSourceRepo] {
        try NovelSourceRepoRecord
            .order(NovelSourceRepoRecord.CodingKeys.position, NovelSourceRepoRecord.CodingKeys.url)
            .fetchAll(db)
            .map { BackupNovelSourceRepo(url: $0.url, name: $0.name) }
    }

    private static func novelOrders(db: Database) throws -> (
        categories: [NovelCategoryRecord], orderByID: [Int64: Int]
    ) {
        let categories = try NovelCategoryRecord.order(NovelCategoryRecord.CodingKeys.order).fetchAll(db)
        let orderByID = Dictionary(
            categories.compactMap { category in category.id.map { ($0, category.order) } },
            uniquingKeysWith: { first, _ in first }
        )
        return (categories, orderByID)
    }

    private static func backupCategory(_ category: NovelCategoryRecord) -> BackupCategory {
        BackupCategory(name: category.name, order: category.order, flags: category.flags, id: category.id ?? 0)
    }

    private static func backupSource(_ id: Int64, options: MediaBackupOptions) -> BackupSource {
        BackupSource(name: options.novelSourceNames[id] ?? "", sourceID: id)
    }

    /// Adds the novel library, its categories and sources to a backup.
    static func addNovels(to backup: inout Backup, options: MediaBackupOptions, db: Database) throws {
        let (categories, orderByID) = try novelOrders(db: db)
        backup.novelCategories = categories.map(backupCategory)
        let library = try NovelRecord.filter(NovelRecord.CodingKeys.favorite == true)
            .order(NovelRecord.CodingKeys.id)
            .fetchAll(db)
        var sourceIDs = Set<Int64>()
        for novel in library {
            guard let novelID = novel.id else { continue }
            sourceIDs.insert(novel.sourceID)
            try backup.novels.append(
                novelBackupEntry(novel, id: novelID, orderByID: orderByID, options: options, db: db)
            )
        }
        backup.novelSources = sourceIDs.sorted().map { backupSource($0, options: options) }
    }

    /// The novel fields of a streamed backup, as `addNovels` makes them.
    static func streamNovels(
        options: MediaBackupOptions,
        pageSize: Int,
        db: Database,
        emit: (Data) throws -> Void
    ) throws {
        let (categories, orderByID) = try novelOrders(db: db)
        let library = NovelRecord.filter(NovelRecord.CodingKeys.favorite == true)
        var sourceIDs = Set<Int64>()
        var lastID = Int64.min
        while true {
            let page = try library.filter(NovelRecord.CodingKeys.id > lastID)
                .order(NovelRecord.CodingKeys.id)
                .limit(pageSize)
                .fetchAll(db)
            for novel in page {
                guard let novelID = novel.id else { continue }
                sourceIDs.insert(novel.sourceID)
                try emit(BackupTopLevel.novel(
                    novelBackupEntry(novel, id: novelID, orderByID: orderByID, options: options, db: db)
                ))
            }
            guard page.count == pageSize, let last = page.last?.id else { break }
            lastID = last
        }
        for category in categories {
            try emit(BackupTopLevel.novelCategory(backupCategory(category)))
        }
        for sourceID in sourceIDs.sorted() {
            try emit(BackupTopLevel.novelSource(backupSource(sourceID, options: options)))
        }
    }

    static func novelBackupEntry(
        _ novel: NovelRecord,
        id novelID: Int64,
        orderByID: [Int64: Int],
        options: MediaBackupOptions,
        db: Database
    ) throws -> BackupNovel {
        var entry = BackupNovel(source: novel.sourceID, url: novel.url)
        entry.title = novel.title
        entry.author = novel.author.flatMap { $0.isEmpty ? nil : $0 }
        entry.artist = novel.artist.flatMap { $0.isEmpty ? nil : $0 }
        entry.description = novel.description.flatMap { $0.isEmpty ? nil : $0 }
        entry.genres = novel.genres
        entry.status = novel.status
        entry.coverURL = remoteCover(novel.coverURL)
        entry.kind = novel.kind.rawValue
        entry.dateAdded = novel.dateAdded
        entry.favorite = novel.favorite
        entry.viewerFlags = novel.viewerFlags
        entry.externalIDs = try NovelExternalIDRecord
            .filter(NovelExternalIDRecord.CodingKeys.novelID == novelID)
            .order(NovelExternalIDRecord.CodingKeys.provider)
            .fetchAll(db)
            .map { BackupExternalID(provider: $0.provider, value: $0.value) }
        entry.categories = try Int64.fetchAll(
            db,
            sql: "SELECT category_id FROM novel_categories WHERE novel_id = ? ORDER BY category_id",
            arguments: [novelID]
        ).compactMap { orderByID[$0] }
        entry.tracks = try NovelTrackRecord.filter(NovelTrackRecord.CodingKeys.novelID == novelID)
            .order(NovelTrackRecord.CodingKeys.trackerID)
            .fetchAll(db)
            .map(backupTrack)
        let history = try Row.fetchAll(db, sql: """
        SELECT c.url, h.last_read, h.read_duration_ms FROM novel_history h
        JOIN novel_chapter c ON c._id = h.chapter_id WHERE c.novel_id = ? ORDER BY c.source_order, c._id
        """, arguments: [novelID]).map { row in
            BackupHistory(url: row[0], lastRead: row[1], readDuration: row[2])
        }
        entry.history = history
        let started = Set(history.map(\.url))
        entry.chapters = try NovelChapterRecord.filter(NovelChapterRecord.CodingKeys.novelID == novelID)
            .order(NovelChapterRecord.CodingKeys.sourceOrder, NovelChapterRecord.CodingKeys.id)
            .fetchAll(db)
            .filter { options.fullChapterLists || $0.hasState || started.contains($0.url) }
            .map(backupChapter)
        entry.annotations = try backupAnnotations(novelID: novelID, db: db)
        return entry
    }

    private static func backupChapter(_ chapter: NovelChapterRecord) -> BackupNovelChapter {
        var backup = BackupNovelChapter(url: chapter.url, name: chapter.name)
        backup.number = Float(chapter.number)
        backup.volume = novelVolumeName(chapter.volume)
        backup.read = chapter.read
        backup.bookmark = chapter.bookmark
        backup.locator = chapter.locator
        backup.progress = chapter.progress
        backup.dateFetch = chapter.dateFetch
        backup.dateUpload = chapter.dateUpload
        backup.lastRead = chapter.lastRead
        return backup
    }

    private static func backupTrack(_ track: NovelTrackRecord) -> BackupNovelTrack {
        var backup = BackupNovelTrack(syncID: track.trackerID)
        backup.libraryID = track.libraryID ?? 0
        backup.remoteID = track.remoteID
        backup.trackingURL = track.remoteURL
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
}

// MARK: - Restore

extension AppDatabase {
    /// Restores the novel part of a backup. Rules (shared with desktop and Android): entries match on
    /// (source, url); categories by name among novel categories; chapters on url with read and bookmark
    /// OR-ed and the locator and progress together from the side with the later `lastRead`; history keeps
    /// the latest and longest; tracks upsert per tracker; annotations merge by (chapter url, locator, kind) with the
    /// later `updatedAt` winning (`restoreAnnotations`); plugin repos are a union.
    static func restoreNovels(_ backup: Backup, now: Millis, db: Database, result: inout RestoreResult) throws {
        for source in backup.novelSources {
            result.novelSources[source.sourceID] = source.name
        }
        let categoryIDs = try restoreNovelCategories(backup.novelCategories, db: db, result: &result)
        for entry in backup.novels {
            if result.novelSources[entry.source] == nil {
                result.novelSources[entry.source] = ""
            }
            do {
                try db.inSavepoint {
                    try restoreNovel(entry, categoryIDs: categoryIDs, now: now, db: db, result: &result)
                    return .commit
                }
            } catch {
                result.errors.append("\(entry.title): \(error.localizedDescription)")
            }
        }
        for repo in backup.extras?.novelRepos ?? [] where !repo.url.isEmpty {
            let position = try Int.fetchOne(
                db, sql: "SELECT COALESCE(MAX(position), -1) + 1 FROM novel_source_repo"
            ) ?? 0
            var record = NovelSourceRepoRecord(url: repo.url, name: repo.name, addedAt: now, position: position)
            try record.insert(db, onConflict: .ignore)
            if db.changesCount > 0 {
                result.novelReposAdded += 1
            }
        }
        if let extras = backup.extras, !extras.settings.isEmpty, result.settings.isEmpty {
            result.settings = extras.settings
        }
    }

    private static func restoreNovelCategories(
        _ categories: [BackupCategory],
        db: Database,
        result: inout RestoreResult
    ) throws -> [Int: Int64] {
        var existing = try NovelCategoryRecord.fetchAll(db)
        var ids: [Int: Int64] = [:]
        for category in categories {
            if let match = existing.first(where: { $0.name.caseInsensitiveCompare(category.name) == .orderedSame }),
               let id = match.id {
                ids[category.order] = id
                continue
            }
            let nextOrder = (existing.map(\.order).max() ?? -1) + 1
            var record = NovelCategoryRecord(name: category.name, order: nextOrder, flags: category.flags)
            try record.insert(db)
            existing.append(record)
            ids[category.order] = record.id
            result.novelCategoriesCreated += 1
        }
        return ids
    }

    private static func restoreNovel(
        _ entry: BackupNovel,
        categoryIDs: [Int: Int64],
        now: Millis,
        db: Database,
        result: inout RestoreResult
    ) throws {
        let stored = try NovelRecord
            .filter(NovelRecord.CodingKeys.sourceID == entry.source && NovelRecord.CodingKeys.url == entry.url)
            .fetchOne(db)
        let kind = NovelKind(rawValue: entry.kind) ?? .web
        var novel = stored ?? NovelRecord(kind: kind, sourceID: entry.source, url: entry.url, title: entry.title)
        if stored == nil || !novel.initialized {
            novel.title = entry.title.isEmpty ? novel.title : entry.title
            novel.author = entry.author
            novel.artist = entry.artist
            novel.description = entry.description
            novel.genre = entry.genres.isEmpty ? nil : entry.genres.joined(separator: ", ")
            novel.status = entry.status
            novel.coverURL = entry.coverURL ?? novel.coverURL
            novel.initialized = entry.description != nil
        }
        novel.favorite = novel.favorite || entry.favorite
        if entry.dateAdded > 0 {
            novel.dateAdded = entry.dateAdded
        }
        novel.kind = kind
        novel.viewerFlags = entry.viewerFlags
        if kind == .book, entry.url.hasPrefix("sha256:"), novel.fileSHA256 == nil {
            novel.fileSHA256 = String(entry.url.dropFirst("sha256:".count))
        }
        try novel.save(db)
        guard let novelID = novel.id else { throw DatabaseError(message: "novel row without id") }
        result.novelsRestored += 1
        for external in entry.externalIDs {
            try NovelExternalIDRecord(novelID: novelID, provider: external.provider, value: external.value).save(db)
        }
        let chapters = try restoreNovelChapters(entry.chapters, novelID: novelID, now: now, db: db, result: &result)
        for order in entry.categories {
            guard let categoryID = categoryIDs[order] else { continue }
            var link = NovelCategoryLinkRecord(novelID: novelID, categoryID: categoryID)
            try link.insert(db, onConflict: .ignore)
        }
        for history in entry.history {
            guard let chapterID = chapters[history.url] else { continue }
            try db.execute(
                sql: """
                INSERT INTO novel_history (chapter_id, last_read, read_duration_ms) VALUES (?, ?, ?)
                ON CONFLICT(chapter_id) DO UPDATE SET
                    last_read = MAX(last_read, excluded.last_read),
                    read_duration_ms = MAX(read_duration_ms, excluded.read_duration_ms)
                """,
                arguments: [chapterID, history.lastRead, history.readDuration]
            )
        }
        for tracking in entry.tracks {
            var track = NovelTrackRecord(novelID: novelID, trackerID: tracking.syncID, remoteID: tracking.remoteID)
            track.libraryID = tracking.libraryID == 0 ? nil : tracking.libraryID
            track.title = tracking.title
            track.lastChapterRead = Double(tracking.lastChapterRead)
            track.totalChapters = tracking.totalChapters
            track.status = tracking.status
            track.score = Double(tracking.score)
            track.remoteURL = tracking.trackingURL
            track.startDate = tracking.startedReadingDate
            track.finishDate = tracking.finishedReadingDate
            track.isPrivate = tracking.isPrivate
            try track.insert(db)
        }
        try restoreAnnotations(entry.annotations, novelID: novelID, db: db)
    }

    /// Chapter url → local id, after merging.
    private static func restoreNovelChapters(
        _ backups: [BackupNovelChapter],
        novelID: Int64,
        now: Millis,
        db: Database,
        result: inout RestoreResult
    ) throws -> [String: Int64] {
        let stored = try NovelChapterRecord.filter(NovelChapterRecord.CodingKeys.novelID == novelID)
            .order(NovelChapterRecord.CodingKeys.id)
            .fetchAll(db)
        var byURL = Dictionary(stored.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        for (index, backup) in backups.enumerated() {
            if var chapter = byURL[backup.url] {
                chapter.read = chapter.read || backup.read
                chapter.bookmark = chapter.bookmark || backup.bookmark
                let backupHasPosition = backup.locator != nil || backup.progress > 0
                let localHasPosition = chapter.locator != nil || chapter.progress > 0
                if backupHasPosition, backup.lastRead > chapter.lastRead || !localHasPosition {
                    chapter.locator = backup.locator
                    chapter.progress = backup.progress
                    chapter.lastRead = max(chapter.lastRead, backup.lastRead)
                }
                try chapter.update(db)
                byURL[backup.url] = chapter
            } else {
                var chapter = NovelChapterRecord(
                    novelID: novelID,
                    url: backup.url,
                    name: backup.name,
                    number: Double(backup.number),
                    volume: novelVolumeNumber(backup.volume)
                )
                chapter.sourceOrder = index
                chapter.dateUpload = backup.dateUpload
                chapter.dateFetch = backup.dateFetch > 0 ? backup.dateFetch : now
                chapter.read = backup.read
                chapter.bookmark = backup.bookmark
                chapter.locator = backup.locator
                chapter.progress = backup.progress
                chapter.lastRead = backup.lastRead
                try chapter.insert(db)
                byURL[backup.url] = chapter
                result.novelChaptersAdded += 1
            }
        }
        return byURL.compactMapValues(\.id)
    }
}

private extension Character {
    var isASCIIDigit: Bool {
        isASCII && isNumber
    }
}

// swiftlint:enable function_body_length
