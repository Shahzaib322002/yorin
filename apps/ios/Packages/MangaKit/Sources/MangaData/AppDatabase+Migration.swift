import Foundation
import GRDB

/// What a migration carries over. Mirrors J2K's `MigrationFlags`.
public struct MigrationOptions: OptionSet, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let chapters = MigrationOptions(rawValue: 0b0001)
    public static let categories = MigrationOptions(rawValue: 0b0010)
    public static let tracking = MigrationOptions(rawValue: 0b0100)
    public static let all: MigrationOptions = [.chapters, .categories, .tracking]
}

public extension AppDatabase {
    /// Moves (or copies) a library entry to the same series on another source. Port of J2K's
    /// `MigrationProcessAdapter.migrateMangaInternal`; the new manga's chapters must already be
    /// synced from its source.
    ///
    /// - Parameter replace: "Migrate" removes the old manga from the library and keeps its date
    ///   added; "Copy" (false) keeps both.
    func migrate(from oldID: Int64, to newID: Int64, options: MigrationOptions = .all, replace: Bool) async throws {
        try await writer.write { db in
            guard var old = try MangaRecord.fetchOne(db, key: oldID), var new = try MangaRecord.fetchOne(db, key: newID)
            else { return }

            if options.contains(.chapters) {
                try Self.migrateChapters(from: oldID, to: newID, db: db)
            }
            if options.contains(.categories) {
                try MangaCategoryRecord.filter(MangaCategoryRecord.CodingKeys.mangaID == newID).deleteAll(db)
                let categoryIDs = try Int64.fetchAll(
                    db,
                    sql: "SELECT category_id FROM mangas_categories WHERE manga_id = ?",
                    arguments: [oldID]
                )
                for categoryID in categoryIDs {
                    var link = MangaCategoryRecord(mangaID: newID, categoryID: categoryID)
                    try link.insert(db)
                }
            }
            if options.contains(.tracking) {
                for var track in try TrackRecord.filter(TrackRecord.CodingKeys.mangaID == oldID).fetchAll(db) {
                    track.id = nil
                    track.mangaID = newID
                    try track.insert(db)
                }
            }

            if replace {
                old.favorite = false
                try old.update(db)
                new.dateAdded = old.dateAdded
            } else {
                new.dateAdded = .now
            }
            new.favorite = true
            new.chapterFlags = old.chapterFlags
            new.viewerFlags = old.viewerFlags
            try new.update(db)
        }
    }

    /// Chapters with the same number copy read, bookmark, fetch date and history; chapters up
    /// to the highest number read are marked read.
    private static func migrateChapters(from oldID: Int64, to newID: Int64, db: Database) throws {
        let oldChapters = try ChapterRecord.filter(ChapterRecord.CodingKeys.mangaID == oldID).fetchAll(db)
        let maxRead = oldChapters.filter(\.read).map(\.chapterNumber).max() ?? 0
        let oldHistory = try HistoryRecord.fetchAll(
            db,
            sql: "SELECT * FROM history WHERE history_chapter_id IN (SELECT _id FROM chapters WHERE manga_id = ?)",
            arguments: [oldID]
        )
        for var chapter in try ChapterRecord.filter(ChapterRecord.CodingKeys.mangaID == newID).fetchAll(db)
            where chapter.isRecognizedNumber {
            if let previous = oldChapters
                .first(where: { $0.isRecognizedNumber && $0.chapterNumber == chapter.chapterNumber }) {
                chapter.bookmark = previous.bookmark
                chapter.read = previous.read
                chapter.dateFetch = previous.dateFetch
                if let history = oldHistory.first(where: { $0.chapterID == previous.id }), let chapterID = chapter.id {
                    try db.execute(
                        sql: """
                        INSERT INTO history (history_chapter_id, history_last_read, history_time_read) VALUES (?, ?, ?)
                        ON CONFLICT(history_chapter_id) DO UPDATE SET
                            history_last_read = excluded.history_last_read,
                            history_time_read = excluded.history_time_read
                        """,
                        arguments: [chapterID, history.lastRead, history.timeRead]
                    )
                }
            } else if chapter.chapterNumber <= maxRead {
                chapter.read = true
            }
            try chapter.update(db)
        }
    }
}
