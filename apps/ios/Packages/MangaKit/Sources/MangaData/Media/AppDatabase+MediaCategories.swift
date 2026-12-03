import Foundation
import GRDB

// MARK: - Categories

public extension AppDatabase {
    func mediaCategories() async throws -> [MediaCategoryRecord] {
        try await writer.read { try MediaCategoryRecord.order(MediaCategoryRecord.CodingKeys.order).fetchAll($0) }
    }

    func createMediaCategory(named name: String) async throws -> MediaCategoryRecord {
        try await writer.write { db in
            let last = try Int.fetchOne(db, sql: "SELECT MAX(sort) FROM media_category") ?? -1
            var category = MediaCategoryRecord(name: name, order: last + 1)
            try category.insert(db)
            return category
        }
    }

    func renameMediaCategory(id: Int64, to name: String) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE media_category SET name = ? WHERE _id = ?", arguments: [name, id])
        }
    }

    func deleteMediaCategory(id: Int64) async throws {
        try await writer.write { db in
            _ = try MediaCategoryRecord.deleteOne(db, key: id)
        }
    }

    /// Sets the order of all categories to the given id order.
    func reorderMediaCategories(_ ids: [Int64]) async throws {
        try await writer.write { db in
            for (order, id) in ids.enumerated() {
                try db.execute(sql: "UPDATE media_category SET sort = ? WHERE _id = ?", arguments: [order, id])
            }
        }
    }

    /// Replaces an entry's categories.
    func setMediaCategories(mediaID: Int64, _ categoryIDs: [Int64]) async throws {
        try await writer.write { db in
            try MediaCategoryLinkRecord.filter(MediaCategoryLinkRecord.CodingKeys.mediaID == mediaID).deleteAll(db)
            for categoryID in Set(categoryIDs) {
                var link = MediaCategoryLinkRecord(mediaID: mediaID, categoryID: categoryID)
                try link.insert(db)
            }
        }
    }

    func mediaCategoryIDs(mediaID: Int64) async throws -> [Int64] {
        try await writer.read { db in
            try Int64.fetchAll(
                db,
                sql: "SELECT category_id FROM media_categories WHERE media_id = ? ORDER BY category_id",
                arguments: [mediaID]
            )
        }
    }
}

// MARK: - Tracks

public extension AppDatabase {
    func mediaTracks(mediaID: Int64) async throws -> [MediaTrackRecord] {
        try await writer.read { db in
            try MediaTrackRecord
                .filter(MediaTrackRecord.CodingKeys.mediaID == mediaID)
                .order(MediaTrackRecord.CodingKeys.trackerID)
                .fetchAll(db)
        }
    }

    /// Inserts or replaces the entry's record for that tracker (one per tracker).
    @discardableResult
    func saveMediaTrack(_ track: MediaTrackRecord) async throws -> MediaTrackRecord {
        try await writer.write { db in
            var track = track
            track.id = nil
            try track.insert(db)
            return track
        }
    }

    func deleteMediaTrack(mediaID: Int64, trackerID: Int) async throws {
        try await writer.write { db in
            typealias Columns = MediaTrackRecord.CodingKeys
            _ = try MediaTrackRecord
                .filter(Columns.mediaID == mediaID && Columns.trackerID == trackerID)
                .deleteAll(db)
        }
    }

    /// Every library entry linked to a tracker, for refresh jobs.
    func mediaTracks(trackerID: Int) async throws -> [MediaTrackRecord] {
        try await writer.read { db in
            try MediaTrackRecord.fetchAll(db, sql: """
            SELECT t.* FROM media_track t JOIN media m ON m._id = t.media_id
            WHERE t.tracker_id = ? AND m.favorite = 1 ORDER BY t._id
            """, arguments: [trackerID])
        }
    }
}
