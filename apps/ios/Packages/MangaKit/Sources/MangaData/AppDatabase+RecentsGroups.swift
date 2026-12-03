import Foundation
import GRDB
import MangaCore

/// Queries behind J2K's grouped Recents (`RecentsPresenter`): every read chapter (not only the
/// newest per manga), the chapters of several manga at once, tracked manga and new additions.
public extension AppDatabase {
    /// Every history entry, newest first, a page at a time. Mirrors J2K's `getHistoryUngrouped`
    /// (whose Recents pages through it endlessly). Equal read times keep a fixed order (newest
    /// chapter row first), so pages never repeat or skip a row. `query` keeps the manga whose
    /// title contains it, as J2K's search does in the database.
    func historyUngrouped(limit: Int = 500, offset: Int = 0, query: String = "") async throws -> [HistoryEntry] {
        try await writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
            SELECT h.*, c.*, m.* FROM history h
            JOIN chapters c ON c._id = h.history_chapter_id
            JOIN mangas m ON m._id = c.manga_id
            WHERE h.history_last_read > 0 AND (? = '' OR m.title LIKE ? ESCAPE '\\')
            ORDER BY h.history_last_read DESC, c._id DESC
            LIMIT ? OFFSET ?
            """, arguments: [query, Self.likePattern(query), limit, offset], adapter: ScopeAdapter([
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

    /// The chapters of each manga, in source order (newest first).
    func chapters(mangaIDs: [Int64]) async throws -> [Int64: [ChapterRecord]] {
        guard !mangaIDs.isEmpty else { return [:] }
        return try await writer.read { db in
            let chapters = try ChapterRecord
                .filter(mangaIDs.contains(ChapterRecord.CodingKeys.mangaID))
                .order(ChapterRecord.CodingKeys.sourceOrder)
                .fetchAll(db)
            return Dictionary(grouping: chapters, by: \.mangaID)
        }
    }

    /// Manga with at least one tracker entry.
    func trackedMangaIDs() async throws -> Set<Int64> {
        try await writer.read { db in
            try Set(Int64.fetchAll(db, sql: "SELECT DISTINCT manga_id FROM manga_sync"))
        }
    }

    /// Library manga by the time they were added, newest first (J2K's "New additions").
    func recentlyAdded(limit: Int = 20, query: String = "") async throws -> [MangaRecord] {
        try await writer.read { db in
            try MangaRecord.fetchAll(db, sql: """
            SELECT * FROM mangas WHERE favorite = 1 AND date_added > 0
                AND (? = '' OR title LIKE ? ESCAPE '\\')
            ORDER BY date_added DESC, _id DESC LIMIT ?
            """, arguments: [query, Self.likePattern(query), limit])
        }
    }

    /// A `LIKE` pattern matching titles that contain `query`, its wildcards taken literally.
    /// SQLite's `LIKE` ignores case for ASCII letters only; the screen's own filter still
    /// applies the full case-insensitive match on top.
    internal static func likePattern(_ query: String) -> String {
        let escaped = query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        return "%\(escaped)%"
    }
}
