import Foundation
import GRDB

/// One chapter in the reading history with its reading time and progress, for estimating how
/// long chapters take to read.
public struct ReadingPaceSample: Equatable, Sendable {
    /// Total time spent in the chapter.
    public var timeRead: Millis
    /// The last page reached (0-based) and how many pages were left after it.
    public var lastPageRead: Int
    public var pagesLeft: Int
    public var read: Bool

    public init(timeRead: Millis, lastPageRead: Int, pagesLeft: Int, read: Bool) {
        self.timeRead = timeRead
        self.lastPageRead = lastPageRead
        self.pagesLeft = pagesLeft
        self.read = read
    }
}

public extension AppDatabase {
    /// The most recently read chapters that have reading time, newest first.
    func readingPaceSamples(limit: Int = 60) async throws -> [ReadingPaceSample] {
        try await writer.read { db in
            try Row.fetchAll(db, sql: """
            SELECT h.history_time_read, c.last_page_read, c.pages_left, c.read
            FROM history h
            JOIN chapters c ON c._id = h.history_chapter_id
            WHERE COALESCE(h.history_time_read, 0) > 0
            ORDER BY h.history_last_read DESC LIMIT ?
            """, arguments: [limit]).map {
                ReadingPaceSample(timeRead: $0[0], lastPageRead: $0[1], pagesLeft: $0[2], read: $0[3])
            }
        }
    }
}
