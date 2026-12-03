import Foundation
import GRDB
import MangaCore

/// Writes a `.tachibk` without building the whole backup first.
///
/// `createBackup()` collects every title into a `Backup`, encodes it to one protobuf buffer and
/// gzips that, so a large library sits in memory about three times over. This writer reads the
/// library a page at a time, encodes each entry as a top-level field (`BackupTopLevel`) and sends
/// it straight into a streaming gzip (`GzipStreamWriter`) that writes to the file. Only one page of
/// titles, the set of library ids and a 64 KB compression buffer are held.
///
/// The bytes are the same as `createBackup().encoded()`: the same fields in the same order, with
/// titles in id order (what the library queries return without an explicit order).
public extension AppDatabase {
    /// Titles read per page.
    static let backupPageSize = 100

    /// Writes a backup of the library to `url` (replacing it) and returns the number of bytes
    /// written. On failure the partial file is removed.
    @discardableResult
    func writeBackup(
        to url: URL,
        sourceNames: [Int64: String] = [:],
        media options: MediaBackupOptions = MediaBackupOptions(),
        pageSize: Int = AppDatabase.backupPageSize
    ) async throws -> Int {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
        guard fileManager.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        do {
            return try await writer.read { db in
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                var written = 0
                let gzip = try GzipStreamWriter { chunk in
                    try handle.write(contentsOf: chunk)
                    written += chunk.count
                }
                try Self.streamBackup(
                    sourceNames: sourceNames,
                    options: options,
                    pageSize: max(1, pageSize),
                    db: db,
                    emit: gzip.write
                )
                try gzip.finish()
                try handle.synchronize()
                return written
            }
        } catch {
            try? fileManager.removeItem(at: url)
            throw error
        }
    }

    /// The backup's protobuf, field by field, in `Backup.protobuf()`'s order: manga, categories,
    /// sources, then the media fields.
    internal static func streamBackup(
        sourceNames: [Int64: String],
        options: MediaBackupOptions,
        pageSize: Int,
        db: Database,
        emit: (Data) throws -> Void
    ) throws {
        let categories = try CategoryRecord.order(CategoryRecord.CodingKeys.order).fetchAll(db)
        let orderByID = Dictionary(
            categories.compactMap { category in category.id.map { ($0, category.order) } },
            uniquingKeysWith: { _, last in last }
        )
        var sourceIDs = Set<Int64>()
        var lastID = Int64.min
        while true {
            let page = try MangaRecord
                .filter(MangaRecord.CodingKeys.favorite == true && MangaRecord.CodingKeys.id > lastID)
                .order(MangaRecord.CodingKeys.id)
                .limit(pageSize)
                .fetchAll(db)
            for manga in page {
                guard let mangaID = manga.id else { continue }
                sourceIDs.insert(manga.source)
                try emit(BackupTopLevel.manga(backupEntry(for: manga, id: mangaID, orderByID: orderByID, db: db)))
            }
            guard page.count == pageSize, let last = page.last?.id else { break }
            lastID = last
        }
        for category in categories {
            try emit(BackupTopLevel.category(
                BackupCategory(name: category.name, order: category.order, flags: category.flags)
            ))
        }
        let storedNames = try SourceRecord.fetchAll(db)
        let names = Dictionary(storedNames.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            .merging(sourceNames) { _, given in given }
        for sourceID in sourceIDs.sorted() {
            try emit(BackupTopLevel.source(BackupSource(name: names[sourceID] ?? "", sourceID: sourceID)))
        }
        try streamMedia(options: options, pageSize: pageSize, db: db, emit: emit)
    }
}
