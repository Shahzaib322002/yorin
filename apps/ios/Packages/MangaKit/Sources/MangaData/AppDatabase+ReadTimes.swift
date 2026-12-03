import Foundation
import GRDB

public extension AppDatabase {
    /// When each chapter was last read (its history entry), by chapter ID; chapters never opened
    /// are left out.
    func lastReadTimes(chapterIDs: [Int64]) async throws -> [Int64: Millis] {
        guard !chapterIDs.isEmpty else { return [:] }
        return try await writer.read { db in
            var result: [Int64: Millis] = [:]
            // In batches, under SQLite's variable limit.
            for start in stride(from: 0, to: chapterIDs.count, by: 500) {
                let batch = Array(chapterIDs[start ..< min(start + 500, chapterIDs.count)])
                let marks = databaseQuestionMarks(count: batch.count)
                let rows = try Row.fetchAll(db, sql: """
                SELECT history_chapter_id, history_last_read FROM history
                WHERE history_chapter_id IN (\(marks)) AND history_last_read > 0
                """, arguments: StatementArguments(batch))
                for row in rows {
                    result[row[0]] = row[1]
                }
            }
            return result
        }
    }
}
