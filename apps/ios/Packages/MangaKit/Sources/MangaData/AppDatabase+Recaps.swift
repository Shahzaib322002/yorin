import Foundation
import GRDB

/// A series with reading history, for reading recaps: the stored manga (title, cover, status,
/// genres) and how many of its chapters are read, so a recap can tell a series it finished.
public struct RecapSeriesInfo: Equatable, Sendable {
    public var manga: MangaRecord
    public var totalChapters: Int
    public var readChapters: Int

    public init(manga: MangaRecord, totalChapters: Int, readChapters: Int) {
        self.manga = manga
        self.totalChapters = totalChapters
        self.readChapters = readChapters
    }

    /// Every chapter read.
    public var isCaughtUp: Bool {
        totalChapters > 0 && readChapters >= totalChapters
    }
}

public extension AppDatabase {
    /// Every series with at least one history entry, with its chapter counts, keyed by ID.
    func recapSeries() async throws -> [Int64: RecapSeriesInfo] {
        try await writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
            SELECT m.*,
                (SELECT COUNT(*) FROM chapters c WHERE c.manga_id = m._id) AS recap_total,
                (SELECT COUNT(*) FROM chapters c WHERE c.manga_id = m._id AND c.read = 1) AS recap_read
            FROM mangas m
            WHERE m._id IN (
                SELECT c.manga_id FROM history h JOIN chapters c ON c._id = h.history_chapter_id
                WHERE h.history_last_read > 0
            )
            """)
            var series: [Int64: RecapSeriesInfo] = [:]
            for row in rows {
                let manga = try MangaRecord(row: row)
                guard let id = manga.id else { continue }
                series[id] = RecapSeriesInfo(
                    manga: manga,
                    totalChapters: row["recap_total"],
                    readChapters: row["recap_read"]
                )
            }
            return series
        }
    }
}
