import Foundation
import GRDB
import MangaCore

// MARK: - History

/// A history entry with its chapter and manga, for the Recents screen.
public struct HistoryEntry: Hashable, Sendable, Identifiable {
    public var history: HistoryRecord
    public var chapter: ChapterRecord
    public var manga: MangaRecord

    public init(history: HistoryRecord, chapter: ChapterRecord, manga: MangaRecord) {
        self.history = history
        self.chapter = chapter
        self.manga = manga
    }

    public var id: Int64 {
        history.id ?? 0
    }
}

public extension AppDatabase {
    /// Records a read: sets the last read time and adds `timeRead` to the total.
    func recordRead(chapterID: Int64, at time: Millis = .now, timeRead: Millis = 0) async throws {
        try await writer.write { db in
            try db.execute(
                sql: """
                INSERT INTO history (history_chapter_id, history_last_read, history_time_read) VALUES (?, ?, ?)
                ON CONFLICT(history_chapter_id) DO UPDATE SET
                    history_last_read = excluded.history_last_read,
                    history_time_read = COALESCE(history_time_read, 0) + excluded.history_time_read
                """,
                arguments: [chapterID, time, timeRead]
            )
        }
    }

    /// The most recently read chapter of each manga, newest first. Mirrors J2K's grouped history.
    func recentHistory(limit: Int = 50, offset: Int = 0) async throws -> [HistoryEntry] {
        try await writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
            SELECT h.*, c.*, m.* FROM history h
            JOIN chapters c ON c._id = h.history_chapter_id
            JOIN mangas m ON m._id = c.manga_id
            WHERE h.history_last_read = (
                SELECT MAX(h2.history_last_read) FROM history h2
                JOIN chapters c2 ON c2._id = h2.history_chapter_id
                WHERE c2.manga_id = c.manga_id
            ) AND h.history_last_read > 0
            ORDER BY h.history_last_read DESC
            LIMIT ? OFFSET ?
            """, arguments: [limit, offset], adapter: ScopeAdapter([
                "history": RangeRowAdapter(0 ..< 4),
                "chapter": RangeRowAdapter(4 ..< 18),
                "manga": SuffixRowAdapter(fromIndex: 18),
            ]))
            return try rows.map { row in
                try HistoryEntry(
                    history: HistoryRecord(row: row.scopes["history"]!),
                    chapter: ChapterRecord(row: row.scopes["chapter"]!),
                    manga: MangaRecord(row: row.scopes["manga"]!)
                )
            }
        }
    }

    func deleteHistory(chapterID: Int64) async throws {
        try await writer.write { db in
            try db.execute(sql: "DELETE FROM history WHERE history_chapter_id = ?", arguments: [chapterID])
        }
    }

    /// Removes all reading history (J2K's "Clear history").
    func deleteAllHistory() async throws {
        try await writer.write { db in
            try db.execute(sql: "DELETE FROM history")
        }
    }

    /// Removes all history of a manga.
    func deleteHistory(mangaID: Int64) async throws {
        try await writer.write { db in
            try db.execute(
                sql: "DELETE FROM history WHERE history_chapter_id IN (SELECT _id FROM chapters WHERE manga_id = ?)",
                arguments: [mangaID]
            )
        }
    }
}

// MARK: - Updates

/// A new chapter of a library manga, for Recents' updates.
public struct UpdateEntry: Hashable, Sendable, Identifiable {
    public var chapter: ChapterRecord
    public var manga: MangaRecord

    public init(chapter: ChapterRecord, manga: MangaRecord) {
        self.chapter = chapter
        self.manga = manga
    }

    public var id: Int64 {
        chapter.id ?? 0
    }
}

public extension AppDatabase {
    /// Chapters of library manga fetched after the manga was added, newest first. Mirrors J2K's
    /// `getRecentChapters`: chapters that came with the manga when it was added are not updates.
    /// Pages through with `offset`; equal fetch times keep a fixed order (higher chapter row
    /// first) so pages never repeat or skip a row. `query` keeps manga whose title contains it.
    func recentUpdates(limit: Int = 100, offset: Int = 0, query: String = "") async throws -> [UpdateEntry] {
        try await writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
            SELECT c.*, m.* FROM chapters c
            JOIN mangas m ON m._id = c.manga_id
            WHERE m.favorite = 1 AND c.date_fetch > m.date_added AND (? = '' OR m.title LIKE ? ESCAPE '\\')
            ORDER BY c.date_fetch DESC, c._id DESC
            LIMIT ? OFFSET ?
            """, arguments: [query, Self.likePattern(query), limit, offset], adapter: ScopeAdapter([
                "chapter": RangeRowAdapter(0 ..< 14),
                "manga": SuffixRowAdapter(fromIndex: 14),
            ]))
            return try rows.map { row in
                try UpdateEntry(
                    chapter: ChapterRecord(row: row.scopes["chapter"]!),
                    manga: MangaRecord(row: row.scopes["manga"]!)
                )
            }
        }
    }
}

// MARK: - Sources

public extension AppDatabase {
    /// Remembers a source's name, for when its extension is missing.
    func rememberSource(id: Int64, name: String, lang: String) async throws {
        try await writer.write { db in
            try SourceRecord(id: id, name: name, lang: lang).upsert(db)
        }
    }

    func sourceName(id: Int64) async throws -> String? {
        try await writer.read { try SourceRecord.fetchOne($0, key: id)?.name }
    }
}

// MARK: - Tracking

public extension AppDatabase {
    func tracks(mangaID: Int64) async throws -> [TrackRecord] {
        try await writer.read { try TrackRecord.filter(TrackRecord.CodingKeys.mangaID == mangaID).fetchAll($0) }
    }

    /// Saves a tracker entry, new or changed; the table keeps one per manga and tracker, as
    /// J2K's (`ON CONFLICT REPLACE`). An existing entry is updated in place rather than
    /// replaced, so sync sees which of its fields changed.
    @discardableResult
    func saveTrack(_ track: TrackRecord) async throws -> TrackRecord {
        try await writer.write { db in
            var track = track
            if let existing = try TrackRecord
                .filter(TrackRecord.CodingKeys.mangaID == track.mangaID && TrackRecord.CodingKeys.syncID == track
                    .syncID)
                .fetchOne(db) {
                track.id = existing.id
                try track.update(db)
            } else {
                track.id = nil
                try track.insert(db)
            }
            return track
        }
    }

    func deleteTrack(mangaID: Int64, syncID: Int) async throws {
        try await writer.write { db in
            try db.execute(
                sql: "DELETE FROM manga_sync WHERE manga_id = ? AND sync_id = ?",
                arguments: [mangaID, syncID]
            )
        }
    }
}
