import Foundation
import GRDB

/// What an annotation is. Raw values are stored and backed up (`BackupNovelAnnotation.3`).
public enum NovelAnnotationKind: Int, Codable, Sendable, CaseIterable {
    case bookmark = 0
    case highlight = 1
}

extension NovelAnnotationKind: DatabaseValueConvertible {}

/// A row of `novel_annotation`: a bookmark with a location or a highlight, with an optional note
/// (`docs/NOVELS_PLAN.md`, "Annotations"). One row per (novel, chapter url, locator, kind).
public struct NovelAnnotationRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord,
    MutablePersistableRecord {
    public static let databaseTableName = "novel_annotation"
    /// Highest colour index (0...3); the palette is the reader's.
    public static let maxColor = 3
    /// `text` holds at most this many Unicode code points.
    public static let maxTextLength = 1000

    public var id: Int64?
    public var novelID: Int64
    public var chapterURL: String
    /// Opaque locator JSON from the shared reader.
    public var locator: String
    public var kind: NovelAnnotationKind
    /// 0...3.
    public var color: Int
    /// The quoted text, at most `maxTextLength` code points.
    public var text: String
    public var note: String
    public var createdAt: Millis
    public var updatedAt: Millis

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case novelID = "novel_id"
        case chapterURL = "chapter_url"
        case locator, kind, color, text, note
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(
        novelID: Int64,
        chapterURL: String,
        locator: String,
        kind: NovelAnnotationKind = .bookmark,
        color: Int = 0,
        text: String = "",
        note: String = ""
    ) {
        self.novelID = novelID
        self.chapterURL = chapterURL
        self.locator = locator
        self.kind = kind
        self.color = color
        self.text = text
        self.note = note
        createdAt = 0
        updatedAt = 0
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    /// The quoted text cut to `maxTextLength` code points (the same count on every platform).
    static func clampedText(_ text: String) -> String {
        let scalars = text.unicodeScalars
        guard scalars.count > maxTextLength else { return text }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars.prefix(maxTextLength))
        return String(view)
    }
}

// MARK: - Repository

public extension AppDatabase {
    /// A novel's annotations, oldest first; `chapterURL` narrows them to one chapter (what the reader marks).
    func novelAnnotations(novelID: Int64, chapterURL: String? = nil) async throws -> [NovelAnnotationRecord] {
        try await writer.read { db in
            var request = NovelAnnotationRecord.filter(NovelAnnotationRecord.CodingKeys.novelID == novelID)
            if let chapterURL {
                request = request.filter(NovelAnnotationRecord.CodingKeys.chapterURL == chapterURL)
            }
            return try request
                .order(NovelAnnotationRecord.CodingKeys.createdAt, NovelAnnotationRecord.CodingKeys.id)
                .fetchAll(db)
        }
    }

    /// Adds or updates an annotation and returns the stored row. A row with an `id` is updated in place;
    /// without one it upserts on (novel, chapter, locator, kind). Stamps `updated_at` (and `created_at` when
    /// new), clamps the colour to 0...3 and cuts the text to 1000 code points.
    @discardableResult
    func saveNovelAnnotation(_ annotation: NovelAnnotationRecord, now: Millis = .now) async throws
        -> NovelAnnotationRecord {
        try await writer.write { db in
            var record = annotation
            record.color = min(max(record.color, 0), NovelAnnotationRecord.maxColor)
            record.text = NovelAnnotationRecord.clampedText(record.text)
            record.updatedAt = now
            if record.id == nil, let stored = try Self.novelAnnotation(
                novelID: record.novelID, chapterURL: record.chapterURL, locator: record.locator,
                kind: record.kind, db: db
            ) {
                record.id = stored.id
                record.createdAt = stored.createdAt
            }
            if record.createdAt == 0 {
                record.createdAt = now
            }
            try record.save(db)
            return record
        }
    }

    func deleteNovelAnnotation(id: Int64) async throws {
        _ = try await writer.write { db in
            try NovelAnnotationRecord.deleteOne(db, key: id)
        }
    }

    internal static func novelAnnotation(
        novelID: Int64,
        chapterURL: String,
        locator: String,
        kind: NovelAnnotationKind,
        db: Database
    ) throws -> NovelAnnotationRecord? {
        typealias Column = NovelAnnotationRecord.CodingKeys
        return try NovelAnnotationRecord
            .filter(Column.novelID == novelID && Column.chapterURL == chapterURL)
            .filter(Column.locator == locator && Column.kind == kind)
            .fetchOne(db)
    }
}

// MARK: - Backup

extension AppDatabase {
    static func backupAnnotations(novelID: Int64, db: Database) throws -> [BackupNovelAnnotation] {
        try NovelAnnotationRecord.filter(NovelAnnotationRecord.CodingKeys.novelID == novelID)
            .order(NovelAnnotationRecord.CodingKeys.id)
            .fetchAll(db)
            .map { record in
                var backup = BackupNovelAnnotation(chapterURL: record.chapterURL, locator: record.locator)
                backup.kind = record.kind.rawValue
                backup.color = record.color
                backup.text = record.text
                backup.note = record.note
                backup.createdAt = record.createdAt
                backup.updatedAt = record.updatedAt
                return backup
            }
    }

    /// Restore rule (shared with Android and desktop, `contracts/fixtures/novels/annotations`): entries with an
    /// unknown kind or colour, an empty chapter url or locator are skipped; the rest merge by (chapter url,
    /// locator, kind), and the side with the later `updatedAt` wins colour, text, note and `updatedAt` (a tie keeps
    /// the local row); `createdAt` keeps the earlier non-zero value. Returns how many rows were added.
    @discardableResult
    static func restoreAnnotations(_ backups: [BackupNovelAnnotation], novelID: Int64, db: Database) throws -> Int {
        var added = 0
        for backup in backups {
            guard let kind = NovelAnnotationKind(rawValue: backup.kind),
                  (0 ... NovelAnnotationRecord.maxColor).contains(backup.color),
                  !backup.chapterURL.isEmpty, !backup.locator.isEmpty else { continue }
            let text = NovelAnnotationRecord.clampedText(backup.text)
            if var stored = try novelAnnotation(
                novelID: novelID, chapterURL: backup.chapterURL, locator: backup.locator, kind: kind, db: db
            ) {
                if backup.updatedAt > stored.updatedAt {
                    stored.color = backup.color
                    stored.text = text
                    stored.note = backup.note
                    stored.updatedAt = backup.updatedAt
                }
                stored.createdAt = earliest(stored.createdAt, backup.createdAt)
                try stored.update(db)
            } else {
                var record = NovelAnnotationRecord(
                    novelID: novelID, chapterURL: backup.chapterURL, locator: backup.locator,
                    kind: kind, color: backup.color, text: text, note: backup.note
                )
                record.createdAt = backup.createdAt
                record.updatedAt = backup.updatedAt
                try record.insert(db)
                added += 1
            }
        }
        return added
    }

    private static func earliest(_ lhs: Millis, _ rhs: Millis) -> Millis {
        if lhs == 0 {
            return rhs
        }
        if rhs == 0 {
            return lhs
        }
        return min(lhs, rhs)
    }
}
