import Foundation
import GRDB

/// A chapter finished (marked read by hand or read to its last page), with its series, for the
/// "read today" count and the day lists. Each chapter finishes once: reading it again later
/// doesn't count again.
public struct ChapterFinish: Equatable, Sendable, Identifiable {
    public var chapterID: Int64
    public var mangaID: Int64
    public var finishedAt: Millis
    public var mangaTitle: String
    /// Nil once the source dropped the chapter.
    public var chapterName: String?
    public var chapterNumber: Double?

    public init(
        chapterID: Int64,
        mangaID: Int64,
        finishedAt: Millis,
        mangaTitle: String,
        chapterName: String? = nil,
        chapterNumber: Double? = nil
    ) {
        self.chapterID = chapterID
        self.mangaID = mangaID
        self.finishedAt = finishedAt
        self.mangaTitle = mangaTitle
        self.chapterName = chapterName
        self.chapterNumber = chapterNumber
    }

    public var id: Int64 {
        chapterID
    }
}

/// A chapter finished, named by source, series URL and chapter URL.
public struct PlanFinish: Equatable, Sendable {
    public var source: Int64
    public var mangaURL: String
    public var chapterURL: String
}

/// A series' latest read, for catch-up: when it was, which chapter, and how many chapters are
/// unread now.
public struct SeriesLastRead: Equatable, Sendable, Identifiable {
    public var manga: MangaRecord
    public var lastRead: Millis
    public var chapterID: Int64
    public var chapterName: String
    public var chapterNumber: Double
    public var unread: Int

    public init(
        manga: MangaRecord,
        lastRead: Millis,
        chapterID: Int64,
        chapterName: String,
        chapterNumber: Double,
        unread: Int
    ) {
        self.manga = manga
        self.lastRead = lastRead
        self.chapterID = chapterID
        self.chapterName = chapterName
        self.chapterNumber = chapterNumber
        self.unread = unread
    }

    public var id: Int64 {
        manga.id ?? 0
    }
}

/// Not in J2K: reading habits. `chapter_finishes` keeps the first time each chapter was
/// finished (J2K's history keeps only the latest read, which moves on a re-read), and
/// `reading_days` the active reading time per local day ("2026-11-14"), which the reader
/// measures with idle time left out.
enum HabitsSchema {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("habits-reading-log") { db in
            try db.execute(sql: """
            CREATE TABLE chapter_finishes(
                chapter_id INTEGER NOT NULL PRIMARY KEY,
                manga_id INTEGER NOT NULL,
                finished_at INTEGER NOT NULL,
                FOREIGN KEY(manga_id) REFERENCES mangas(_id) ON DELETE CASCADE
            );
            CREATE INDEX chapter_finishes_finished_at_index ON chapter_finishes(finished_at);
            CREATE TABLE reading_days(
                day TEXT NOT NULL PRIMARY KEY,
                time_read INTEGER NOT NULL
            );
            -- Chapters already read, as of their latest read in the history.
            INSERT OR IGNORE INTO chapter_finishes(chapter_id, manga_id, finished_at)
            SELECT c._id, c.manga_id, h.history_last_read FROM history h
            JOIN chapters c ON c._id = h.history_chapter_id
            WHERE c.read = 1 AND h.history_last_read > 0;
            """)
        }
    }

    /// Logs the chapters as finished at `time`, unless they already were; returns how many
    /// were newly logged.
    @discardableResult
    static func logFinishes(_ db: Database, chapterIDs: [Int64], at time: Millis) throws -> Int {
        var logged = 0
        for id in chapterIDs {
            try db.execute(sql: """
            INSERT OR IGNORE INTO chapter_finishes(chapter_id, manga_id, finished_at)
            SELECT _id, manga_id, ? FROM chapters WHERE _id = ? AND read = 1
            """, arguments: [time, id])
            logged += db.changesCount
        }
        return logged
    }
}

public extension AppDatabase {
    /// Chapters finished in `start ..< end`, oldest first.
    func chapterFinishes(from start: Millis, to end: Millis) async throws -> [ChapterFinish] {
        try await writer.read { db in
            try Row.fetchAll(db, sql: """
            SELECT f.chapter_id, f.manga_id, f.finished_at, m.title, c.name, c.chapter_number
            FROM chapter_finishes f
            JOIN mangas m ON m._id = f.manga_id
            LEFT JOIN chapters c ON c._id = f.chapter_id
            WHERE f.finished_at >= ? AND f.finished_at < ?
            ORDER BY f.finished_at
            """, arguments: [start, end]).map { row in
                ChapterFinish(
                    chapterID: row[0],
                    mangaID: row[1],
                    finishedAt: row[2],
                    mangaTitle: row[3],
                    chapterName: row[4],
                    chapterNumber: row[5]
                )
            }
        }
    }

    /// Chapters finished in `start ..< end` as the Reading plan names them: the series' source and
    /// URL and the chapter's URL (`ReadingPlan.planProgress`'s `finishedToday`).
    func planFinishes(from start: Millis, to end: Millis) async throws -> [PlanFinish] {
        try await writer.read { db in
            try Row.fetchAll(db, sql: """
            SELECT m.source, m.url, c.url
            FROM chapter_finishes f
            JOIN mangas m ON m._id = f.manga_id
            JOIN chapters c ON c._id = f.chapter_id
            WHERE f.finished_at >= ? AND f.finished_at < ?
            ORDER BY f.finished_at
            """, arguments: [start, end]).map { PlanFinish(source: $0[0], mangaURL: $0[1], chapterURL: $0[2]) }
        }
    }

    /// When each chapter was finished, for counts per day and streaks.
    func finishTimes(since: Millis = 0) async throws -> [Millis] {
        try await writer.read { db in
            try Millis.fetchAll(
                db,
                sql: "SELECT finished_at FROM chapter_finishes WHERE finished_at >= ? ORDER BY finished_at",
                arguments: [since]
            )
        }
    }

    /// Adds active reading time to local days ("2026-11-14").
    func addReadingTime(_ perDay: [String: Millis]) async throws {
        let added = perDay.filter { $0.value > 0 }
        guard !added.isEmpty else { return }
        try await writer.write { db in
            for (day, time) in added {
                try db.execute(sql: """
                INSERT INTO reading_days(day, time_read) VALUES (?, ?)
                ON CONFLICT(day) DO UPDATE SET time_read = time_read + excluded.time_read
                """, arguments: [day, time])
            }
        }
    }

    /// Active reading time per local day, from `since` ("2026-01-01") on.
    func readingTimes(since: String = "") async throws -> [String: Millis] {
        try await writer.read { db in
            var times: [String: Millis] = [:]
            for row in try Row.fetchAll(
                db,
                sql: "SELECT day, time_read FROM reading_days WHERE day >= ?",
                arguments: [since]
            ) {
                times[row[0]] = row[1]
            }
            return times
        }
    }

    /// Each series' latest read with unread chapters left: one series, or the library's.
    func seriesLastRead(mangaID: Int64? = nil) async throws -> [SeriesLastRead] {
        try await writer.read { db in
            // SQLite takes the bare columns from the row holding the MAX.
            let rows = try Row.fetchAll(db, sql: """
            WITH latest AS (
                SELECT c.manga_id AS latest_manga, MAX(h.history_last_read) AS latest_read,
                    c._id AS latest_chapter, c.name AS latest_name, c.chapter_number AS latest_number
                FROM history h JOIN chapters c ON c._id = h.history_chapter_id
                WHERE h.history_last_read > 0
                GROUP BY c.manga_id
            )
            SELECT m.*, l.latest_read, l.latest_chapter, l.latest_name, l.latest_number,
                (SELECT COUNT(*) FROM chapters u WHERE u.manga_id = m._id AND u.read = 0) AS latest_unread
            FROM latest l JOIN mangas m ON m._id = l.latest_manga
            WHERE (? IS NULL AND m.favorite = 1) OR m._id = ?
            ORDER BY l.latest_read
            """, arguments: [mangaID, mangaID])
            return try rows.compactMap { row in
                let unread: Int = row["latest_unread"]
                guard unread > 0 else { return nil }
                return try SeriesLastRead(
                    manga: MangaRecord(row: row),
                    lastRead: row["latest_read"],
                    chapterID: row["latest_chapter"],
                    chapterName: row["latest_name"],
                    chapterNumber: row["latest_number"],
                    unread: unread
                )
            }
        }
    }
}
