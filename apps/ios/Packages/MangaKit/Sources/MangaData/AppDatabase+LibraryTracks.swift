import Foundation
import GRDB

/// A tracker entry as the library needs it: its status for cover badges and its title, which
/// is often the series' name in another language, for search.
public struct LibraryTrack: Hashable, Sendable {
    /// Which tracker (J2K's TrackManager IDs).
    public var syncID: Int
    public var status: Int
    public var title: String

    public init(syncID: Int, status: Int, title: String) {
        self.syncID = syncID
        self.status = status
        self.title = title
    }
}

public extension AppDatabase {
    /// Every library manga's tracker entries, by manga ID, in tracker order.
    func libraryTracks() async throws -> [Int64: [LibraryTrack]] {
        try await writer.read { db in
            var result: [Int64: [LibraryTrack]] = [:]
            let rows = try Row.fetchAll(db, sql: """
            SELECT t.manga_id, t.sync_id, t.status, t.title FROM manga_sync t
            JOIN mangas m ON m._id = t.manga_id WHERE m.favorite = 1
            ORDER BY t.manga_id, t.sync_id
            """)
            for row in rows {
                result[row["manga_id"], default: []].append(LibraryTrack(
                    syncID: row["sync_id"],
                    status: row["status"],
                    title: row["title"] ?? ""
                ))
            }
            return result
        }
    }
}
