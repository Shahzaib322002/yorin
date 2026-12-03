import Foundation
import GRDB

/// One series' reading record, for its stats: the time spent reading its chapters (J2K's
/// `history_time_read`), when each chapter was first finished, and its first and latest reads.
public struct SeriesReadingRecord: Equatable, Sendable {
    public var timeRead: Millis
    /// First finishes, oldest first.
    public var finishTimes: [Millis]
    /// The earliest read or finish known; nil when the series was never read.
    public var firstRead: Millis?
    public var lastRead: Millis?

    public init(timeRead: Millis = 0, finishTimes: [Millis] = [], firstRead: Millis? = nil, lastRead: Millis? = nil) {
        self.timeRead = timeRead
        self.finishTimes = finishTimes
        self.firstRead = firstRead
        self.lastRead = lastRead
    }
}

public extension AppDatabase {
    func seriesReadingRecord(mangaID: Int64) async throws -> SeriesReadingRecord {
        try await writer.read { db in
            let history = try Row.fetchOne(db, sql: """
            SELECT COALESCE(SUM(h.history_time_read), 0) AS total,
                MIN(NULLIF(h.history_last_read, 0)) AS first, MAX(h.history_last_read) AS last
            FROM history h JOIN chapters c ON c._id = h.history_chapter_id
            WHERE c.manga_id = ?
            """, arguments: [mangaID])
            let finishes = try Millis.fetchAll(
                db,
                sql: "SELECT finished_at FROM chapter_finishes WHERE manga_id = ? ORDER BY finished_at",
                arguments: [mangaID]
            )
            let firstHistory: Millis? = history?["first"]
            let lastHistory: Millis? = history?["last"]
            let firsts = [firstHistory, finishes.first].compactMap(\.self).filter { $0 > 0 }
            let lasts = [lastHistory, finishes.last].compactMap(\.self).filter { $0 > 0 }
            return SeriesReadingRecord(
                timeRead: history?["total"] ?? 0,
                finishTimes: finishes,
                firstRead: firsts.min(),
                lastRead: lasts.max()
            )
        }
    }
}
