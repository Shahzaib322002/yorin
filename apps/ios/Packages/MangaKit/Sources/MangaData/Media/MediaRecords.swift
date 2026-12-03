import Foundation
import GRDB

/// What a `media` row is. Raw values are stored and backed up (`BackupAnime.7700`).
public enum MediaKind: Int, Codable, Sendable, CaseIterable {
    case anime = 0
    case tv = 1
    case movie = 2
    case other = 3
}

extension MediaKind: DatabaseValueConvertible {}

/// A row of `media`: a series or movie from one source. Movies are one entry with one episode.
public struct MediaRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "media"

    public var id: Int64?
    public var kind: MediaKind
    public var sourceID: Int64
    public var url: String
    public var title: String
    public var description: String?
    /// Comma-separated, as manga's `genre`.
    public var genre: String?
    public var status: Int
    public var thumbnailURL: String?
    public var backgroundURL: String?
    public var year: Int?
    public var favorite: Bool
    public var dateAdded: Millis
    public var episodeFlags: Int
    public var viewerFlags: Int
    public var updateStrategy: Int
    public var initialized: Bool
    public var lastUpdate: Millis
    /// The entry this is a season of (Aniyomi's split seasons).
    public var parentID: Int64?
    /// -1 when not a season.
    public var seasonNumber: Double
    public var fetchType: Int
    public var notes: String

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case kind, url, title, description, genre, status, year, favorite, initialized, notes
        case sourceID = "source_id"
        case thumbnailURL = "thumbnail_url"
        case backgroundURL = "background_url"
        case dateAdded = "date_added"
        case episodeFlags = "episode_flags"
        case viewerFlags = "viewer_flags"
        case updateStrategy = "update_strategy"
        case lastUpdate = "last_update"
        case parentID = "parent_id"
        case seasonNumber = "season_number"
        case fetchType = "fetch_type"
    }

    public init(kind: MediaKind = .anime, sourceID: Int64, url: String, title: String) {
        self.kind = kind
        self.sourceID = sourceID
        self.url = url
        self.title = title
        status = 0
        favorite = false
        dateAdded = 0
        episodeFlags = 0
        viewerFlags = 0
        updateStrategy = 0
        initialized = false
        lastUpdate = 0
        seasonNumber = -1
        fetchType = 0
        notes = ""
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public var genres: [String] {
        (genre ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// A row of `media_external_id`: the entry's id on another service. Providers: `mal`, `anilist`,
/// `kitsu`, `simkl`, `trakt`, `tmdb`, `imdb`, `tvdb`, `anidb`.
public struct MediaExternalIDRecord: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "media_external_id"

    public var mediaID: Int64
    public var provider: String
    public var value: String

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case mediaID = "media_id"
        case provider, value
    }

    public init(mediaID: Int64, provider: String, value: String) {
        self.mediaID = mediaID
        self.provider = provider
        self.value = value
    }
}

/// A row of `media_episode`.
public struct MediaEpisodeRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord,
    MutablePersistableRecord {
    public static let databaseTableName = "media_episode"

    public var id: Int64?
    public var mediaID: Int64
    public var url: String
    public var name: String
    public var scanlator: String?
    /// -1 when unknown.
    public var episodeNumber: Double
    /// -1 when unknown.
    public var seasonNumber: Double
    public var sourceOrder: Int
    public var dateUpload: Millis
    public var dateFetch: Millis
    public var seen: Bool
    public var bookmark: Bool
    public var filler: Bool
    public var positionMs: Int64
    public var durationMs: Int64
    public var summary: String?
    public var previewURL: String?

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case mediaID = "media_id"
        case url, name, scanlator, seen, bookmark, filler, summary
        case episodeNumber = "episode_number"
        case seasonNumber = "season_number"
        case sourceOrder = "source_order"
        case dateUpload = "date_upload"
        case dateFetch = "date_fetch"
        case positionMs = "position_ms"
        case durationMs = "duration_ms"
        case previewURL = "preview_url"
    }

    public init(mediaID: Int64, url: String, name: String, episodeNumber: Double = -1, sourceOrder: Int = 0) {
        self.mediaID = mediaID
        self.url = url
        self.name = name
        self.episodeNumber = episodeNumber
        self.sourceOrder = sourceOrder
        seasonNumber = -1
        dateUpload = 0
        dateFetch = 0
        seen = false
        bookmark = false
        filler = false
        positionMs = 0
        durationMs = 0
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    /// Whether a backup keeps this episode when full episode lists are off.
    var hasState: Bool {
        seen || bookmark || filler || positionMs > 0
    }
}

/// A row of `media_history`: when an episode was last watched and for how long in total.
public struct MediaHistoryRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord,
    MutablePersistableRecord {
    public static let databaseTableName = "media_history"

    public var id: Int64?
    public var episodeID: Int64
    public var lastSeen: Millis
    public var watchDurationMs: Int64

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case episodeID = "episode_id"
        case lastSeen = "last_seen"
        case watchDurationMs = "watch_duration_ms"
    }

    public init(episodeID: Int64, lastSeen: Millis, watchDurationMs: Int64 = 0) {
        self.episodeID = episodeID
        self.lastSeen = lastSeen
        self.watchDurationMs = watchDurationMs
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

/// A row of `media_category`. Media categories are separate from manga's.
public struct MediaCategoryRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord,
    MutablePersistableRecord {
    public static let databaseTableName = "media_category"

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

/// A row of `media_categories`: one media entry in one category.
public struct MediaCategoryLinkRecord: Codable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "media_categories"

    public var id: Int64?
    public var mediaID: Int64
    public var categoryID: Int64

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case mediaID = "media_id"
        case categoryID = "category_id"
    }

    public init(mediaID: Int64, categoryID: Int64) {
        self.mediaID = mediaID
        self.categoryID = categoryID
    }
}

/// A row of `media_track`: a media entry on a tracker. Tracker ids are in
/// `BackupFieldPlan.TrackerID` (Aniyomi's, plus Trakt).
public struct MediaTrackRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "media_track"

    public var id: Int64?
    public var mediaID: Int64
    public var trackerID: Int
    public var remoteID: Int64
    public var libraryID: Int64?
    public var title: String
    public var lastEpisodeSeen: Double
    public var totalEpisodes: Int
    public var status: Int
    public var score: Double
    public var remoteURL: String
    public var startDate: Millis
    public var finishDate: Millis
    public var isPrivate: Bool

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case mediaID = "media_id"
        case trackerID = "tracker_id"
        case remoteID = "remote_id"
        case libraryID = "library_id"
        case title, status, score
        case lastEpisodeSeen = "last_episode_seen"
        case totalEpisodes = "total_episodes"
        case remoteURL = "remote_url"
        case startDate = "start_date"
        case finishDate = "finish_date"
        case isPrivate = "private"
    }

    public init(mediaID: Int64, trackerID: Int, remoteID: Int64, title: String = "") {
        self.mediaID = mediaID
        self.trackerID = trackerID
        self.remoteID = remoteID
        self.title = title
        lastEpisodeSeen = 0
        totalEpisodes = 0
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
