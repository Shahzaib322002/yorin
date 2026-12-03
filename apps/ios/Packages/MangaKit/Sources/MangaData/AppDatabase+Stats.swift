import Foundation
import GRDB

/// Totals for J2K's Stats screen.
public struct LibraryStats: Equatable, Sendable {
    public var readDuration: Millis = 0
    public var trackedManga = 0
    /// Average tracker score of library manga with a score (0…100), or nil.
    public var meanScore: Double?
    public var trackerCounts: [Int: Int] = [:]

    public init() {}
}

/// One read chapter in the history: when it was last read and how long it was read in total.
public struct ReadingLogEntry: Equatable, Sendable {
    public var lastRead: Millis
    public var timeRead: Millis

    public init(lastRead: Millis, timeRead: Millis) {
        self.lastRead = lastRead
        self.timeRead = timeRead
    }
}

/// One read chapter with its series, for reading insights: when it was last read, how long
/// it was read, and the series' ID, title and genres (as stored, comma separated).
public struct ReadingSessionEntry: Equatable, Sendable {
    public var lastRead: Millis
    public var timeRead: Millis
    public var mangaID: Int64
    public var title: String
    public var genre: String?

    public init(lastRead: Millis, timeRead: Millis, mangaID: Int64, title: String, genre: String? = nil) {
        self.lastRead = lastRead
        self.timeRead = timeRead
        self.mangaID = mangaID
        self.title = title
        self.genre = genre
    }
}

public extension AppDatabase {
    /// Every history entry with its series, library or not, oldest first.
    func readingSessions(since: Millis = 1) async throws -> [ReadingSessionEntry] {
        try await writer.read { db in
            try Row.fetchAll(db, sql: """
            SELECT h.history_last_read, COALESCE(h.history_time_read, 0), m._id, m.title, m.genre
            FROM history h
            JOIN chapters c ON c._id = h.history_chapter_id
            JOIN mangas m ON m._id = c.manga_id
            WHERE h.history_last_read >= ? ORDER BY h.history_last_read ASC
            """, arguments: [since]).map {
                ReadingSessionEntry(lastRead: $0[0], timeRead: $0[1], mangaID: $0[2], title: $0[3], genre: $0[4])
            }
        }
    }

    /// Every history entry read at or after `since`, library or not, newest first: the raw
    /// material for reading streaks and weekly totals.
    func readingLog(since: Millis = 1) async throws -> [ReadingLogEntry] {
        try await writer.read { db in
            try Row.fetchAll(db, sql: """
            SELECT history_last_read, COALESCE(history_time_read, 0) FROM history
            WHERE history_last_read >= ? ORDER BY history_last_read DESC
            """, arguments: [since]).map { ReadingLogEntry(lastRead: $0[0], timeRead: $0[1]) }
        }
    }

    func libraryStats() async throws -> LibraryStats {
        try await writer.read { db in
            var stats = LibraryStats()
            stats.readDuration = try Millis.fetchOne(db, sql: """
            SELECT COALESCE(SUM(h.history_time_read), 0) FROM history h
            JOIN chapters c ON c._id = h.history_chapter_id
            JOIN mangas m ON m._id = c.manga_id WHERE m.favorite = 1
            """) ?? 0
            stats.trackedManga = try Int.fetchOne(db, sql: """
            SELECT COUNT(DISTINCT t.manga_id) FROM manga_sync t JOIN mangas m ON m._id = t.manga_id WHERE m.favorite = 1
            """) ?? 0
            stats.meanScore = try Double.fetchOne(db, sql: """
            SELECT AVG(t.score) FROM manga_sync t JOIN mangas m ON m._id = t.manga_id
            WHERE m.favorite = 1 AND t.score > 0
            """)
            for row in try Row.fetchAll(db, sql: """
            SELECT t.sync_id, COUNT(*) FROM manga_sync t JOIN mangas m ON m._id = t.manga_id
            WHERE m.favorite = 1 GROUP BY t.sync_id
            """) {
                stats.trackerCounts[row[0]] = row[1]
            }
            return stats
        }
    }

    /// J2K's "Clear database": deletes manga outside the library that have no reading history,
    /// with their chapters. Returns how many were deleted.
    @discardableResult
    func deleteNonLibraryManga() async throws -> Int {
        try await writer.write { db in
            try db.execute(sql: """
            DELETE FROM mangas WHERE favorite = 0 AND _id NOT IN (
                SELECT c.manga_id FROM chapters c JOIN history h ON h.history_chapter_id = c._id
            )
            """)
            return db.changesCount
        }
    }
}
