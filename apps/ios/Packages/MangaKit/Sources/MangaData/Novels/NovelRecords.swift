import Foundation
import GRDB

/// What a `novel` row is. Raw values are stored and backed up (`BackupNovel.10`).
public enum NovelKind: Int, Codable, Sendable, CaseIterable {
    case web = 0
    case light = 1
    case book = 2
}

extension NovelKind: DatabaseValueConvertible {}

/// A row of `novel`: a web novel, light novel or book. Books imported from a file have
/// `filePath` set and a source id of the local-books source.
public struct NovelRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "novel"

    public var id: Int64?
    public var sourceID: Int64
    public var url: String
    public var title: String
    public var author: String?
    public var artist: String?
    public var description: String?
    /// Comma-separated, as manga's `genre`.
    public var genre: String?
    public var status: Int
    public var coverURL: String?
    public var kind: NovelKind
    public var favorite: Bool
    public var dateAdded: Millis
    public var lastUpdate: Millis
    public var initialized: Bool
    public var viewerFlags: Int
    public var chapterFlags: Int
    /// Local file of an imported book; never backed up.
    public var filePath: String?
    /// Matches a re-imported book to a restored entry.
    public var fileSHA256: String?

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case url, title, author, artist, description, genre, status, kind, favorite, initialized
        case sourceID = "source_id"
        case coverURL = "cover_url"
        case dateAdded = "date_added"
        case lastUpdate = "last_update"
        case viewerFlags = "viewer_flags"
        case chapterFlags = "chapter_flags"
        case filePath = "file_path"
        case fileSHA256 = "file_sha256"
    }

    public init(kind: NovelKind = .web, sourceID: Int64, url: String, title: String) {
        self.kind = kind
        self.sourceID = sourceID
        self.url = url
        self.title = title
        status = 0
        favorite = false
        dateAdded = 0
        lastUpdate = 0
        initialized = false
        viewerFlags = 0
        chapterFlags = 0
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public var genres: [String] {
        (genre ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// What a source's details call returns for a novel; `nil` fields keep what is stored.
public struct NovelDetails: Hashable, Sendable {
    public var title: String?
    public var author: String?
    public var artist: String?
    public var description: String?
    public var genres: [String]?
    public var status: Int?
    public var coverURL: String?

    public init(
        title: String? = nil,
        author: String? = nil,
        artist: String? = nil,
        description: String? = nil,
        genres: [String]? = nil,
        status: Int? = nil,
        coverURL: String? = nil
    ) {
        self.title = title
        self.author = author
        self.artist = artist
        self.description = description
        self.genres = genres
        self.status = status
        self.coverURL = coverURL
    }
}

/// A row of `novel_chapter`.
public struct NovelChapterRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord,
    MutablePersistableRecord {
    public static let databaseTableName = "novel_chapter"

    public var id: Int64?
    public var novelID: Int64
    public var url: String
    public var name: String
    /// -1 when unknown.
    public var number: Double
    /// -1 when unknown.
    public var volume: Double
    public var sourceOrder: Int
    public var dateUpload: Millis
    public var dateFetch: Millis
    public var read: Bool
    public var bookmark: Bool
    /// Opaque JSON from the reader (position inside the chapter).
    public var locator: String?
    /// 0...1 within the chapter.
    public var progress: Double
    public var lastRead: Millis
    public var downloaded: Bool

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case novelID = "novel_id"
        case url, name, number, volume, read, bookmark, locator, progress, downloaded
        case sourceOrder = "source_order"
        case dateUpload = "date_upload"
        case dateFetch = "date_fetch"
        case lastRead = "last_read"
    }

    public init(novelID: Int64, url: String, name: String, number: Double = -1, volume: Double = -1) {
        self.novelID = novelID
        self.url = url
        self.name = name
        self.number = number
        self.volume = volume
        sourceOrder = 0
        dateUpload = 0
        dateFetch = 0
        read = false
        bookmark = false
        progress = 0
        lastRead = 0
        downloaded = false
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    /// Whether a backup keeps this chapter when full chapter lists are off.
    var hasState: Bool {
        read || bookmark || locator != nil || progress > 0
    }
}

/// A row of `novel_history`: when a chapter was last read and for how long in total.
public struct NovelHistoryRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord,
    MutablePersistableRecord {
    public static let databaseTableName = "novel_history"

    public var id: Int64?
    public var chapterID: Int64
    public var lastRead: Millis
    public var readDurationMs: Int64

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case chapterID = "chapter_id"
        case lastRead = "last_read"
        case readDurationMs = "read_duration_ms"
    }

    public init(chapterID: Int64, lastRead: Millis, readDurationMs: Int64 = 0) {
        self.chapterID = chapterID
        self.lastRead = lastRead
        self.readDurationMs = readDurationMs
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

/// A row of `novel_category`. Novel categories are separate from manga's and media's.
public struct NovelCategoryRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord,
    MutablePersistableRecord {
    public static let databaseTableName = "novel_category"

    public var id: Int64?
    public var name: String
    public var order: Int
    public var flags: Int
    public var syncUUID: String

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case name, flags
        case order = "sort"
        case syncUUID = "sync_uuid"
    }

    public init(name: String, order: Int, flags: Int = 0, syncUUID: String = UUID().uuidString.lowercased()) {
        self.name = name
        self.order = order
        self.flags = flags
        self.syncUUID = syncUUID
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

/// A row of `novel_categories`: one novel in one category.
public struct NovelCategoryLinkRecord: Codable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "novel_categories"

    public var id: Int64?
    public var novelID: Int64
    public var categoryID: Int64

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case novelID = "novel_id"
        case categoryID = "category_id"
    }

    public init(novelID: Int64, categoryID: Int64) {
        self.novelID = novelID
        self.categoryID = categoryID
    }
}

/// A row of `novel_external_id`. Providers: `anilist`, `mal`, `hardcover`, `openlibrary`, `isbn`.
public struct NovelExternalIDRecord: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "novel_external_id"

    public var novelID: Int64
    public var provider: String
    public var value: String

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case novelID = "novel_id"
        case provider, value
    }

    public init(novelID: Int64, provider: String, value: String) {
        self.novelID = novelID
        self.provider = provider
        self.value = value
    }
}

/// A row of `novel_track`: a novel on a tracker. Tracker ids are in `BackupFieldPlan.TrackerID`.
public struct NovelTrackRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "novel_track"

    public var id: Int64?
    public var novelID: Int64
    public var trackerID: Int
    public var remoteID: Int64
    public var libraryID: Int64?
    public var title: String
    public var lastChapterRead: Double
    public var totalChapters: Int
    public var status: Int
    public var score: Double
    public var remoteURL: String
    public var startDate: Millis
    public var finishDate: Millis
    public var isPrivate: Bool

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case novelID = "novel_id"
        case trackerID = "tracker_id"
        case remoteID = "remote_id"
        case libraryID = "library_id"
        case title, status, score
        case lastChapterRead = "last_chapter_read"
        case totalChapters = "total_chapters"
        case remoteURL = "remote_url"
        case startDate = "start_date"
        case finishDate = "finish_date"
        case isPrivate = "private"
    }

    public init(novelID: Int64, trackerID: Int, remoteID: Int64, title: String = "") {
        self.novelID = novelID
        self.trackerID = trackerID
        self.remoteID = remoteID
        self.title = title
        lastChapterRead = 0
        totalChapters = 0
        status = 0
        score = 0
        remoteURL = ""
        startDate = 0
        finishDate = 0
        isPrivate = false
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

/// A row of `novel_source_repo`: a plugin repository (an LNReader-style index url).
public struct NovelSourceRepoRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord,
    MutablePersistableRecord {
    public static let databaseTableName = "novel_source_repo"

    public var id: Int64?
    public var url: String
    public var name: String
    public var kind: String
    public var addedAt: Millis
    public var position: Int

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case url, name, kind, position
        case addedAt = "added_at"
    }

    public init(url: String, name: String = "", kind: String = "lnreader", addedAt: Millis = 0, position: Int = 0) {
        self.url = url
        self.name = name
        self.kind = kind
        self.addedAt = addedAt
        self.position = position
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
