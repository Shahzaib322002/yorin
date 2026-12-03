import Foundation

// The decoders are field-number tables: one switch case per protobuf field reads clearest.
// swiftlint:disable cyclomatic_complexity function_body_length

// Aniyomi's anime backup messages, field numbers in `BackupFieldPlan`. Fields Aniyomi declares
// without a default (BackupAnime 1/2, BackupEpisode 1/2, BackupAnimeTracking 1/2, source id)
// are always written: kotlinx refuses a message that lacks them.

/// `BackupAnime`. Movies are one entry with one episode.
public struct BackupAnime: Equatable, Sendable {
    public var source: Int64
    public var url: String
    public var title = ""
    /// Aniyomi's; we keep no artist/author for media, so they only pass through on re-encode.
    public var artist: String?
    public var author: String?
    public var description: String?
    public var genre: [String] = []
    public var status = 0
    public var thumbnailURL: String?
    public var dateAdded: Int64 = 0
    public var episodes: [BackupEpisode] = []
    /// Category `order` values, as for manga.
    public var categories: [Int] = []
    public var tracking: [BackupAnimeTracking] = []
    public var favorite = true
    public var episodeFlags = 0
    public var viewerFlags = 0
    public var history: [BackupHistory] = []
    public var updateStrategy = 0
    public var lastModifiedAt: Int64 = 0
    public var favoriteModifiedAt: Int64?
    public var version: Int64 = 0
    public var backgroundURL: String?
    /// Aniyomi's season links: `id` is the entry's id in the backing app, `parentID` its parent's.
    public var parentID: Int64?
    public var id: Int64?
    public var seasonFlags: Int64 = 0
    public var seasonNumber: Double = -1
    public var seasonSourceOrder: Int64 = 0
    public var fetchType = 0
    /// Ours: 0 anime, 1 TV, 2 movie, 3 other (`MediaKind`).
    public var kind = 0
    public var externalIDs: [BackupExternalID] = []
    public var year: Int?
    public var stremioRef: BackupStremioRef?

    public init(source: Int64, url: String) {
        self.source = source
        self.url = url
    }

    init(protobuf data: Data) throws {
        typealias Field = BackupFieldPlan.Anime
        source = 0
        url = ""
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case Field.source: source = value.int64
            case Field.url: url = value.string
            case Field.title: title = value.string
            case Field.artist: artist = value.string
            case Field.author: author = value.string
            case Field.description: description = value.string
            case Field.genre: genre.append(value.string)
            case Field.status: status = value.int
            case Field.thumbnailURL: thumbnailURL = value.string
            case Field.dateAdded: dateAdded = value.int64
            case Field.episodes: try episodes.append(BackupEpisode(protobuf: value.data))
            case Field.categories: categories += value.packedVarints
                .map { Int(truncatingIfNeeded: Int64(bitPattern: $0)) }
            case Field.tracking: try tracking.append(BackupAnimeTracking(protobuf: value.data))
            case Field.favorite: favorite = value.bool
            case Field.episodeFlags: episodeFlags = value.int
            case Field.viewerFlags: viewerFlags = value.int
            case Field.history: try history.append(BackupHistory(
                    protobuf: value.data, urlField: 1, lastReadField: 2, durationField: 3
                ))
            case Field.updateStrategy: updateStrategy = value.int
            case Field.lastModifiedAt: lastModifiedAt = value.int64
            case Field.favoriteModifiedAt: favoriteModifiedAt = value.int64
            case Field.version: version = value.int64
            case Field.backgroundURL: backgroundURL = value.string
            case Field.parentID: parentID = value.int64
            case Field.id: id = value.int64
            case Field.seasonFlags: seasonFlags = value.int64
            case Field.seasonNumber: seasonNumber = value.double
            case Field.seasonSourceOrder: seasonSourceOrder = value.int64
            case Field.fetchType: fetchType = value.int
            case Field.kind: kind = value.int
            case Field.externalIDs: try externalIDs.append(BackupExternalID(protobuf: value.data))
            case Field.year: year = value.int
            case Field.stremioRef: stremioRef = try BackupStremioRef(protobuf: value.data)
            default: break
            }
        }
    }

    /// Never writes 4/5 unless a decoded backup carried them, and never 504/506 (we hold no
    /// season flags or season source order) or 501 (broken in Aniyomi).
    func protobuf() -> Data {
        typealias Field = BackupFieldPlan.Anime
        var writer = Protobuf.Writer()
        writer.int(Field.source, source, always: true)
        writer.string(Field.url, url, always: true)
        writer.string(Field.title, title)
        writer.string(Field.artist, artist)
        writer.string(Field.author, author)
        writer.string(Field.description, description)
        for genre in genre {
            writer.string(Field.genre, genre, always: true)
        }
        writer.int(Field.status, status)
        writer.string(Field.thumbnailURL, thumbnailURL)
        writer.int(Field.dateAdded, dateAdded)
        for episode in episodes {
            writer.bytes(Field.episodes, episode.protobuf())
        }
        for category in categories {
            writer.int(Field.categories, category, always: true)
        }
        for track in tracking {
            writer.bytes(Field.tracking, track.protobuf())
        }
        writer.bool(Field.favorite, favorite, always: true)
        writer.int(Field.episodeFlags, episodeFlags)
        writer.int(Field.viewerFlags, viewerFlags)
        for history in history {
            writer.bytes(Field.history, history.protobuf())
        }
        writer.int(Field.updateStrategy, updateStrategy)
        writer.int(Field.lastModifiedAt, lastModifiedAt)
        if let favoriteModifiedAt {
            writer.int(Field.favoriteModifiedAt, favoriteModifiedAt, always: true)
        }
        writer.int(Field.version, version)
        writer.string(Field.backgroundURL, backgroundURL)
        if let parentID {
            writer.int(Field.parentID, parentID, always: true)
        }
        if let id {
            writer.int(Field.id, id, always: true)
        }
        if seasonNumber != -1 {
            writer.double(Field.seasonNumber, seasonNumber, always: true)
        }
        writer.int(Field.fetchType, fetchType)
        writer.int(Field.kind, kind)
        for externalID in externalIDs {
            writer.bytes(Field.externalIDs, externalID.protobuf())
        }
        if let year {
            writer.int(Field.year, year, always: true)
        }
        if let stremioRef {
            writer.bytes(Field.stremioRef, stremioRef.protobuf())
        }
        return writer.data
    }
}

/// `BackupEpisode`. Positions are milliseconds (see `BackupFieldPlan.Episode.lastSecondSeen`).
public struct BackupEpisode: Equatable, Sendable {
    public var url: String
    public var name: String
    public var scanlator: String?
    public var seen = false
    public var bookmark = false
    /// Milliseconds.
    public var lastSecondSeen: Int64 = 0
    public var dateFetch: Int64 = 0
    public var dateUpload: Int64 = 0
    public var episodeNumber: Float = 0
    public var sourceOrder: Int64 = 0
    public var lastModifiedAt: Int64 = 0
    public var version: Int64 = 0
    /// Milliseconds.
    public var totalSeconds: Int64 = 0
    public var fillermark = false
    public var summary: String?
    public var previewURL: String?
    /// Ours; -1 when unknown.
    public var seasonNumber: Double = -1

    public init(url: String, name: String) {
        self.url = url
        self.name = name
    }

    init(protobuf data: Data) throws {
        typealias Field = BackupFieldPlan.Episode
        url = ""
        name = ""
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case Field.url: url = value.string
            case Field.name: name = value.string
            case Field.scanlator: scanlator = value.string
            case Field.seen: seen = value.bool
            case Field.bookmark: bookmark = value.bool
            case Field.lastSecondSeen: lastSecondSeen = value.int64
            case Field.dateFetch: dateFetch = value.int64
            case Field.dateUpload: dateUpload = value.int64
            case Field.episodeNumber: episodeNumber = value.float
            case Field.sourceOrder: sourceOrder = value.int64
            case Field.lastModifiedAt: lastModifiedAt = value.int64
            case Field.version: version = value.int64
            case Field.totalSeconds: totalSeconds = value.int64
            case Field.fillermark: fillermark = value.bool
            case Field.summary: summary = value.string
            case Field.previewURL: previewURL = value.string
            case Field.seasonNumber: seasonNumber = value.double
            default: break
            }
        }
    }

    func protobuf() -> Data {
        typealias Field = BackupFieldPlan.Episode
        var writer = Protobuf.Writer()
        writer.string(Field.url, url, always: true)
        writer.string(Field.name, name, always: true)
        writer.string(Field.scanlator, scanlator)
        writer.bool(Field.seen, seen)
        writer.bool(Field.bookmark, bookmark)
        writer.int(Field.lastSecondSeen, lastSecondSeen)
        writer.int(Field.dateFetch, dateFetch)
        writer.int(Field.dateUpload, dateUpload)
        writer.float(Field.episodeNumber, episodeNumber)
        writer.int(Field.sourceOrder, sourceOrder)
        writer.int(Field.lastModifiedAt, lastModifiedAt)
        writer.int(Field.version, version)
        writer.int(Field.totalSeconds, totalSeconds)
        writer.bool(Field.fillermark, fillermark)
        writer.string(Field.summary, summary)
        writer.string(Field.previewURL, previewURL)
        if seasonNumber != -1 {
            writer.double(Field.seasonNumber, seasonNumber, always: true)
        }
        return writer.data
    }
}

/// `BackupAnimeHistory` has manga history's layout: 1 url, 2 last seen, 3 watch duration (ms).
public typealias BackupAnimeHistory = BackupHistory

/// `BackupAnimeSource` has manga source's layout: 1 name, 2 source id.
public typealias BackupAnimeSource = BackupSource

/// `BackupAnimeTracking`.
public struct BackupAnimeTracking: Equatable, Sendable {
    public var syncID: Int
    public var libraryID: Int64 = 0
    public var mediaID: Int64 = 0
    public var trackingURL = ""
    public var title = ""
    public var lastEpisodeSeen: Float = 0
    public var totalEpisodes = 0
    public var score: Float = 0
    public var status = 0
    public var startedWatchingDate: Int64 = 0
    public var finishedWatchingDate: Int64 = 0
    public var isPrivate = false

    public init(syncID: Int) {
        self.syncID = syncID
    }

    init(protobuf data: Data) throws {
        typealias Field = BackupFieldPlan.Tracking
        syncID = 0
        var legacyMediaID: Int64 = 0
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case Field.syncID: syncID = value.int
            case Field.libraryID: libraryID = value.int64
            case Field.mediaIDInt: legacyMediaID = value.int64
            case Field.trackingURL: trackingURL = value.string
            case Field.title: title = value.string
            case Field.lastEpisodeSeen: lastEpisodeSeen = value.float
            case Field.totalEpisodes: totalEpisodes = value.int
            case Field.score: score = value.float
            case Field.status: status = value.int
            case Field.startedWatchingDate: startedWatchingDate = value.int64
            case Field.finishedWatchingDate: finishedWatchingDate = value.int64
            case Field.isPrivate: isPrivate = value.bool
            case Field.mediaID: mediaID = value.int64
            default: break
            }
        }
        if mediaID == 0 {
            mediaID = legacyMediaID
        }
    }

    func protobuf() -> Data {
        typealias Field = BackupFieldPlan.Tracking
        var writer = Protobuf.Writer()
        writer.int(Field.syncID, syncID, always: true)
        writer.int(Field.libraryID, libraryID, always: true)
        writer.string(Field.trackingURL, trackingURL)
        writer.string(Field.title, title)
        writer.float(Field.lastEpisodeSeen, lastEpisodeSeen)
        writer.int(Field.totalEpisodes, totalEpisodes)
        writer.float(Field.score, score)
        writer.int(Field.status, status)
        writer.int(Field.startedWatchingDate, startedWatchingDate)
        writer.int(Field.finishedWatchingDate, finishedWatchingDate)
        writer.bool(Field.isPrivate, isPrivate)
        writer.int(Field.mediaID, mediaID)
        return writer.data
    }
}

/// `BackupAnime.7701`: an id on another service (`mal`, `anilist`, `kitsu`, `simkl`, `trakt`,
/// `tmdb`, `imdb`, `tvdb`, `anidb`).
public struct BackupExternalID: Equatable, Sendable {
    public var provider: String
    public var value: String

    public init(provider: String, value: String) {
        self.provider = provider
        self.value = value
    }

    init(protobuf data: Data) throws {
        typealias Field = BackupFieldPlan.ExternalID
        provider = ""
        value = ""
        var reader = Protobuf.Reader(data)
        for (field, item) in try reader.fields() {
            switch field {
            case Field.provider: provider = item.string
            case Field.value: value = item.string
            default: break
            }
        }
    }

    func protobuf() -> Data {
        var writer = Protobuf.Writer()
        writer.string(BackupFieldPlan.ExternalID.provider, provider, always: true)
        writer.string(BackupFieldPlan.ExternalID.value, value, always: true)
        return writer.data
    }
}

/// `BackupAnime.7703`: the Stremio meta this entry came from (`type` "series"/"movie", `id`
/// such as "tt0944947").
public struct BackupStremioRef: Equatable, Sendable {
    public var type: String
    public var id: String

    public init(type: String, id: String) {
        self.type = type
        self.id = id
    }

    init(protobuf data: Data) throws {
        typealias Field = BackupFieldPlan.StremioRef
        type = ""
        id = ""
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case Field.type: type = value.string
            case Field.id: id = value.string
            default: break
            }
        }
    }

    func protobuf() -> Data {
        var writer = Protobuf.Writer()
        writer.string(BackupFieldPlan.StremioRef.type, type, always: true)
        writer.string(BackupFieldPlan.StremioRef.id, id, always: true)
        return writer.data
    }
}

// swiftlint:enable cyclomatic_complexity function_body_length
