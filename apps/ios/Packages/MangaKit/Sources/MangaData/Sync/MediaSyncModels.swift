import Foundation

// What one device tells the others about watching (anime, TV, movies): its media library,
// media categories, episode state and media tracker entries, every field with the time it last
// changed. The same rules as the manga snapshot (`SyncModels`): last writer wins per field, ties
// broken the same way on every device. Published in its own file (`media/<install>.json.gz`), so
// builds without media sync never see it. Format: `docs/media-sync.md`.

/// Cross-device identity of a media entry: its source and URL. Stremio items share one fixed
/// synthetic source id, so they match across devices too.
public struct MediaSyncKey: Hashable, Sendable, Comparable {
    public var source: Int64
    public var url: String

    public init(source: Int64, url: String) {
        self.source = source
        self.url = url
    }

    /// As `media_sync_changes.key` stores it.
    var stored: String {
        "\(source)\n\(url)"
    }

    public static func < (lhs: MediaSyncKey, rhs: MediaSyncKey) -> Bool {
        (lhs.source, lhs.url) < (rhs.source, rhs.url)
    }
}

/// What a device needs to create an episode it doesn't have yet, so its state lands straight
/// away instead of waiting for a source refresh.
public struct MediaSyncEpisodeInfo: Codable, Hashable, Sendable {
    public var name: String
    public var number: Double
    public var season: Double
    public var sourceOrder: Int
    public var dateUpload: Millis

    public init(name: String, number: Double, season: Double = -1, sourceOrder: Int = 0, dateUpload: Millis = 0) {
        self.name = name
        self.number = number
        self.season = season
        self.sourceOrder = sourceOrder
        self.dateUpload = dateUpload
    }

    enum CodingKeys: String, CodingKey {
        case name = "n", number = "e", season = "s", sourceOrder = "o", dateUpload = "d"
    }
}

/// An episode's watch state and history. The position is last-writer-wins (watching again from
/// the start lowers it), and travels with the device that set it ("Continue at 12:31 · iPad").
public struct MediaSyncEpisode: Hashable, Sendable {
    public var url: String
    public var info: MediaSyncEpisodeInfo?
    /// Last writer wins; on a tie seen beats unseen. A device that never touched the episode
    /// publishes time 0, so a real "seen" anywhere always lands (OR), while an explicit "mark
    /// unseen" made later still travels.
    public var seen = Stamped(false)
    public var bookmark = Stamped(false)
    /// Milliseconds into the episode.
    public var position = Stamped(0)
    /// Where `position` was set; it travels with it.
    public var positionDevice: SyncPositionDevice?
    /// Episode length in milliseconds, the largest any device measured (0 unknown).
    public var durationMs: Millis = 0
    /// History: when it was last watched, total watch time, and when history was last cleared.
    public var lastSeen: Millis = 0
    public var watchMs: Millis = 0
    public var historyCleared: Millis = 0

    public init(url: String) {
        self.url = url
    }

    /// The history the merged values leave: none if it was cleared after the last watch.
    public var hasHistory: Bool {
        lastSeen > 0 && lastSeen > historyCleared
    }
}

/// Which entry on a tracker; tokens never leave the device.
public struct MediaSyncTrackLink: SyncValue {
    public var remoteID: Int64
    public var libraryID: Int64?
    public var title: String
    public var url: String
    public var totalEpisodes: Int
    public var isPrivate: Bool

    public init(
        remoteID: Int64,
        libraryID: Int64? = nil,
        title: String,
        url: String = "",
        totalEpisodes: Int = 0,
        isPrivate: Bool = false
    ) {
        self.remoteID = remoteID
        self.libraryID = libraryID
        self.title = title
        self.url = url
        self.totalEpisodes = totalEpisodes
        self.isPrivate = isPrivate
    }

    enum CodingKeys: String, CodingKey {
        case remoteID = "r", libraryID = "l", title = "t", url = "u", totalEpisodes = "n", isPrivate = "p"
    }
}

/// A media tracker entry (`media_track`), by tracker id.
public struct MediaSyncTrack: Codable, Hashable, Sendable {
    public var trackerID: Int
    public var link: Stamped<MediaSyncTrackLink>
    public var status: Stamped<Int>
    public var score: Stamped<Double>
    public var progress: Stamped<Double>
    /// Start and finish dates in milliseconds, as `[start, finish]`.
    public var dates: Stamped<[Int]>
    public var deleted: Stamped<Bool>

    public init(
        trackerID: Int,
        link: Stamped<MediaSyncTrackLink>,
        status: Stamped<Int> = Stamped(0),
        score: Stamped<Double> = Stamped(0),
        progress: Stamped<Double> = Stamped(0),
        dates: Stamped<[Int]> = Stamped([0, 0]),
        deleted: Stamped<Bool> = Stamped(false)
    ) {
        self.trackerID = trackerID
        self.link = link
        self.status = status
        self.score = score
        self.progress = progress
        self.dates = dates
        self.deleted = deleted
    }

    enum CodingKeys: String, CodingKey {
        case trackerID = "id", link = "l", status = "s", score = "sc", progress = "p", dates = "d", deleted = "x"
    }
}

public struct MediaSyncEntry: Hashable, Sendable {
    public var key: MediaSyncKey
    // Enough to show an entry another device added until its source is asked for the rest.
    public var kind = 0
    public var title = ""
    public var thumbnailURL: String?
    public var backgroundURL: String?
    public var year: Int?
    /// `media_external_id` (mal, anilist, imdb, tmdb, ...): needed to play Stremio items and to
    /// find skip times. Merged as a union.
    public var externalIDs: [String: String] = [:]

    public var library = Stamped(SyncLibraryState(favorite: false, dateAdded: 0))
    public var episodeFlags = Stamped(0)
    public var viewerFlags = Stamped(0)
    /// Media category IDs (`media_category.sync_uuid`), sorted.
    public var categories = Stamped([String]())
    public var tracks: [MediaSyncTrack] = []
    public var episodes: [MediaSyncEpisode] = []

    public init(key: MediaSyncKey) {
        self.key = key
    }
}

public struct MediaSyncSnapshot: Codable, Hashable, Sendable {
    /// Media categories; the `sort` field is unused (always "").
    public var categories: [SyncCategory]
    public var media: [MediaSyncEntry]

    public init(categories: [SyncCategory] = [], media: [MediaSyncEntry] = []) {
        self.categories = categories
        self.media = media
    }

    public var isEmpty: Bool {
        categories.isEmpty && media.isEmpty
    }

    enum CodingKeys: String, CodingKey {
        case categories = "c", media = "m"
    }
}

// MARK: Coding

extension MediaSyncEpisode: Codable {
    enum CodingKeys: String, CodingKey {
        case url = "u", info = "i", seen = "w", bookmark = "b", position = "p", positionDevice = "pd"
        case durationMs = "du", lastSeen = "h", watchMs = "ht", historyCleared = "hc"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = try container.decode(String.self, forKey: .url)
        info = try container.decodeIfPresent(MediaSyncEpisodeInfo.self, forKey: .info)
        seen = try container.decode(.seen, default: false)
        bookmark = try container.decode(.bookmark, default: false)
        position = try container.decode(.position, default: 0)
        positionDevice = try? container.decodeIfPresent(SyncPositionDevice.self, forKey: .positionDevice)
        durationMs = try container.decodeIfPresent(Millis.self, forKey: .durationMs) ?? 0
        lastSeen = try container.decodeIfPresent(Millis.self, forKey: .lastSeen) ?? 0
        watchMs = try container.decodeIfPresent(Millis.self, forKey: .watchMs) ?? 0
        historyCleared = try container.decodeIfPresent(Millis.self, forKey: .historyCleared) ?? 0
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(url, forKey: .url)
        try container.encodeIfPresent(info, forKey: .info)
        try container.encode(seen, forKey: .seen, unless: false)
        try container.encode(bookmark, forKey: .bookmark, unless: false)
        try container.encode(position, forKey: .position, unless: 0)
        try container.encodeIfPresent(positionDevice, forKey: .positionDevice)
        try container.encodeUnlessZero(durationMs, forKey: .durationMs)
        try container.encodeUnlessZero(lastSeen, forKey: .lastSeen)
        try container.encodeUnlessZero(watchMs, forKey: .watchMs)
        try container.encodeUnlessZero(historyCleared, forKey: .historyCleared)
    }
}

extension MediaSyncEntry: Codable {
    enum CodingKeys: String, CodingKey {
        case source = "s", url = "u", kind = "k", title = "t", thumbnailURL = "th", backgroundURL = "bg", year = "y"
        case externalIDs = "ids", library = "l", episodeFlags = "ef", viewerFlags = "v", categories = "c"
        case tracks = "tr", episodes = "ep"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try MediaSyncKey(
            source: container.decode(Int64.self, forKey: .source),
            url: container.decode(String.self, forKey: .url)
        )
        kind = try container.decodeIfPresent(Int.self, forKey: .kind) ?? 0
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        thumbnailURL = try container.decodeIfPresent(String.self, forKey: .thumbnailURL)
        backgroundURL = try container.decodeIfPresent(String.self, forKey: .backgroundURL)
        year = try container.decodeIfPresent(Int.self, forKey: .year)
        externalIDs = try container.decodeIfPresent([String: String].self, forKey: .externalIDs) ?? [:]
        library = try container.decode(.library, default: SyncLibraryState(favorite: false, dateAdded: 0))
        episodeFlags = try container.decode(.episodeFlags, default: 0)
        viewerFlags = try container.decode(.viewerFlags, default: 0)
        categories = try container.decode(.categories, default: [])
        tracks = try container.decodeIfPresent([MediaSyncTrack].self, forKey: .tracks) ?? []
        episodes = try container.decodeIfPresent([MediaSyncEpisode].self, forKey: .episodes) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(key.source, forKey: .source)
        try container.encode(key.url, forKey: .url)
        if kind != 0 {
            try container.encode(kind, forKey: .kind)
        }
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(thumbnailURL, forKey: .thumbnailURL)
        try container.encodeIfPresent(backgroundURL, forKey: .backgroundURL)
        try container.encodeIfPresent(year, forKey: .year)
        if !externalIDs.isEmpty {
            try container.encode(externalIDs, forKey: .externalIDs)
        }
        try container.encode(library, forKey: .library)
        try container.encode(episodeFlags, forKey: .episodeFlags, unless: 0)
        try container.encode(viewerFlags, forKey: .viewerFlags, unless: 0)
        try container.encode(categories, forKey: .categories, unless: [])
        if !tracks.isEmpty {
            try container.encode(tracks, forKey: .tracks)
        }
        if !episodes.isEmpty {
            try container.encode(episodes, forKey: .episodes)
        }
    }
}
