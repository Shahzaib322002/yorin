import Foundation
import GRDB

/// The device a chapter's reading position was last set on, so another device can offer
/// "continue from page 23 · iPhone". Files from older builds carry none: unknown.
public struct SyncPositionDevice: Codable, Hashable, Sendable {
    /// The device's install ID (`SyncDevice.installID`).
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    enum CodingKeys: String, CodingKey {
        case id = "i", name = "n"
    }
}

/// Where reading positions came from. `sync_position_devices` only holds positions another
/// device set: one row per chapter key with that device and the position's change time. A
/// chapter's position is this device's own whenever its `lastPage` stamp is newer than the
/// row (or there is no row), since local page turns stamp without touching this table.
enum SyncPositionSchema {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v6-sync-position-devices") { db in
            try db.execute(sql: """
            CREATE TABLE sync_position_devices(
                key TEXT NOT NULL PRIMARY KEY,
                device_id TEXT NOT NULL,
                device_name TEXT NOT NULL,
                updated_at INTEGER NOT NULL
            ) WITHOUT ROWID
            """)
        }
    }

    struct Entry {
        var device: SyncPositionDevice?
        var updatedAt: Millis
    }

    static func read(_ db: Database) throws -> [String: Entry] {
        var entries: [String: Entry] = [:]
        for row in try Row.fetchAll(
            db,
            sql: "SELECT key, device_id, device_name, updated_at FROM sync_position_devices"
        ) {
            let id: String = row["device_id"]
            entries[row["key"]] = Entry(
                device: id.isEmpty ? nil : SyncPositionDevice(id: id, name: row["device_name"]),
                updatedAt: row["updated_at"]
            )
        }
        return entries
    }

    /// The device behind a chapter's position stamped at `stamp`: another device's when the
    /// recorded entry is for that same change, else this device (`local`). Nil when the
    /// position never changed, or came from a device that did not say.
    static func device(entry: Entry?, stamp: Millis, local: SyncPositionDevice?) -> SyncPositionDevice? {
        guard stamp > 0 else { return nil }
        if let entry, entry.updatedAt == stamp {
            return entry.device
        }
        return local
    }

    /// Remembers that the position at `key` now comes from `device` (nil: unknown).
    static func record(_ device: SyncPositionDevice?, key: String, at time: Millis, db: Database) throws {
        try db.execute(
            sql: """
            INSERT INTO sync_position_devices(key, device_id, device_name, updated_at) VALUES (?, ?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET device_id = excluded.device_id, device_name = excluded.device_name,
                updated_at = excluded.updated_at
            """,
            arguments: [key, device?.id ?? "", device?.name ?? "", time]
        )
    }
}

/// A manga's most recent reading position: the chapter whose page last changed, on any device.
public struct ReadingPositionInfo: Hashable, Sendable {
    public var chapterID: Int64
    public var chapterName: String
    /// Zero-based, as `chapters.last_page_read`.
    public var page: Int
    public var read: Bool
    /// When the position was set, in milliseconds.
    public var updatedAt: Millis
    /// The other device that set it; nil when it was this device or the device is unknown.
    public var device: SyncPositionDevice?

    public init(
        chapterID: Int64,
        chapterName: String,
        page: Int,
        read: Bool,
        updatedAt: Millis,
        device: SyncPositionDevice?
    ) {
        self.chapterID = chapterID
        self.chapterName = chapterName
        self.page = page
        self.read = read
        self.updatedAt = updatedAt
        self.device = device
    }
}

public extension AppDatabase {
    /// The manga's latest reading position across devices, from the sync change times.
    func latestReadingPosition(mangaID: Int64) async throws -> ReadingPositionInfo? {
        try await writer.read { db in
            guard let row = try Row.fetchOne(db, sql: """
            SELECT c._id, c.name, c.last_page_read, c.read, s.updated_at,
                d.device_id, d.device_name, d.updated_at AS device_at
            FROM chapters c
            JOIN mangas m ON m._id = c.manga_id
            JOIN sync_changes s ON s.entity = 'chapter' AND s.field = 'lastPage'
                AND s.key = m.source || char(10) || m.url || char(10) || c.url
            LEFT JOIN sync_position_devices d ON d.key = s.key
            WHERE c.manga_id = ?
            ORDER BY s.updated_at DESC
            LIMIT 1
            """, arguments: [mangaID]) else { return nil }
            let stamp: Millis = row["updated_at"]
            let deviceID: String? = row["device_id"]
            let entry = deviceID.map { id in
                SyncPositionSchema.Entry(
                    device: id.isEmpty ? nil : SyncPositionDevice(id: id, name: row["device_name"]),
                    updatedAt: row["device_at"]
                )
            }
            return ReadingPositionInfo(
                chapterID: row["_id"],
                chapterName: row["name"],
                page: row["last_page_read"],
                read: row["read"],
                updatedAt: stamp,
                device: SyncPositionSchema.device(entry: entry, stamp: stamp, local: nil)
            )
        }
    }
}
