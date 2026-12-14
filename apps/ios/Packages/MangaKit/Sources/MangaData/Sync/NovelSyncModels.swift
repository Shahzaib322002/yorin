import Foundation

// What one device tells the others about novels (web novels, light novels, books): its novel library,
// novel categories, chapter state and novel tracker entries, every field with the time it last changed.
// The media snapshot's rules (`MediaSyncModels`) with the reading position as a locator. Published in its
// own file (`novels/<install>.json.gz`). Format: `docs/media-sync.md`, "Novels".

/// Cross-device identity of a novel: its source and URL (a local book: `sha256:<hex>`).
public struct NovelSyncKey: Hashable, Sendable, Comparable {
    public var source: Int64
    public var url: String

    public init(source: Int64, url: String) {
        self.source = source
        self.url = url
    }

    /// As `novel_sync_changes.key` stores it.
    var stored: String {
        "\(source)\n\(url)"
    }

    public static func < (lhs: NovelSyncKey, rhs: NovelSyncKey) -> Bool {
        (lhs.source, lhs.url) < (rhs.source, rhs.url)
    }
}

/// What a device needs to create a chapter it doesn't have yet.
public struct NovelSyncChapterInfo: Codable, Hashable, Sendable {
    public var name: String
    public var number: Double
    /// The volume name; empty when none.
    public var volume: String
    public var dateUpload: Millis

    public init(name: String, number: Double, volume: String = "", dateUpload: Millis = 0) {
        self.name = name
        self.number = number
        self.volume = volume
        self.dateUpload = dateUpload
    }

    enum CodingKeys: String, CodingKey {
        case name = "n", number = "no", volume = "vo", dateUpload = "d"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        number = try container.decode(Double.self, forKey: .number)
        volume = try container.decodeIfPresent(String.self, forKey: .volume) ?? ""
        dateUpload = try container.decodeIfPresent(Millis.self, forKey: .dateUpload) ?? 0
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(number, forKey: .number)
        if !volume.isEmpty {
            try container.encode(volume, forKey: .volume)
        }
        try container.encode(dateUpload, forKey: .dateUpload)
    }
}

/// A reading position inside a chapter: the reader's opaque locator and the progress 0...1, always together.
public struct NovelSyncLocator: SyncValue {
    public var locator: String
    public var progress: Double

    public init(locator: String = "", progress: Double = 0) {
        self.locator = locator
        self.progress = progress
    }

    enum CodingKeys: String, CodingKey {
        case locator = "l", progress = "p"
    }
}

/// A chapter's read state, position and history. The locator is last-writer-wins (reading again from the
/// start lowers it) and travels with the device that set it ("Continue on iPad · Ch. 48").
public struct NovelSyncChapter: Hashable, Sendable {
    public var url: String
    public var info: NovelSyncChapterInfo?
    /// Last writer wins; on a tie read beats unread.
    public var read = Stamped(false)
    public var bookmark = Stamped(false)
    public var locator = Stamped(NovelSyncLocator())
    /// Where `locator` was set; it travels with it.
    public var locatorDevice: SyncPositionDevice?
    /// History: when it was last read, total read time, and when history was last cleared.
    public var lastRead: Millis = 0
    public var readMs: Millis = 0
    public var historyCleared: Millis = 0

    public init(url: String) {
        self.url = url
    }

    public var hasHistory: Bool {
        lastRead > 0 && lastRead > historyCleared
    }
}

public struct NovelSyncEntry: Hashable, Sendable {
    public var key: NovelSyncKey
    // Enough to show an entry another device added until its source is asked for the rest.
    public var kind = 0
    public var title = ""
    public var author: String?
    public var thumbnailURL: String?
    /// `novel_external_id`, merged as a union.
    public var externalIDs: [String: String] = [:]

    public var library = Stamped(SyncLibraryState(favorite: false, dateAdded: 0))
    public var chapterFlags = Stamped(0)
    public var viewerFlags = Stamped(0)
    /// Novel category ids (`novel_category.sync_uuid`), sorted.
    public var categories = Stamped([String]())
    /// `novel_track` entries; the media track message covers them (the progress is the chapter read).
    public var tracks: [MediaSyncTrack] = []
    public var chapters: [NovelSyncChapter] = []

    public init(key: NovelSyncKey) {
        self.key = key
    }
}

public struct NovelSyncSnapshot: Codable, Hashable, Sendable {
    /// Novel categories; the `sort` field is unused (always "").
    public var categories: [SyncCategory]
    public var novels: [NovelSyncEntry]

    public init(categories: [SyncCategory] = [], novels: [NovelSyncEntry] = []) {
        self.categories = categories
        self.novels = novels
    }

    public var isEmpty: Bool {
        categories.isEmpty && novels.isEmpty
    }

    enum CodingKeys: String, CodingKey {
        case categories = "c", novels = "n"
    }
}

// MARK: Coding

extension NovelSyncChapter: Codable {
    enum CodingKeys: String, CodingKey {
        case url = "u", info = "i", read = "r", bookmark = "b", locator = "lo", locatorDevice = "ld"
        case lastRead = "h", readMs = "ht", historyCleared = "hc"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = try container.decode(String.self, forKey: .url)
        info = try container.decodeIfPresent(NovelSyncChapterInfo.self, forKey: .info)
        read = try container.decode(.read, default: false)
        bookmark = try container.decode(.bookmark, default: false)
        locator = try container.decode(.locator, default: NovelSyncLocator())
        locatorDevice = try? container.decodeIfPresent(SyncPositionDevice.self, forKey: .locatorDevice)
        lastRead = try container.decodeIfPresent(Millis.self, forKey: .lastRead) ?? 0
        readMs = try container.decodeIfPresent(Millis.self, forKey: .readMs) ?? 0
        historyCleared = try container.decodeIfPresent(Millis.self, forKey: .historyCleared) ?? 0
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(url, forKey: .url)
        try container.encodeIfPresent(info, forKey: .info)
        try container.encode(read, forKey: .read, unless: false)
        try container.encode(bookmark, forKey: .bookmark, unless: false)
        try container.encode(locator, forKey: .locator, unless: NovelSyncLocator())
        try container.encodeIfPresent(locatorDevice, forKey: .locatorDevice)
        try container.encodeUnlessZero(lastRead, forKey: .lastRead)
        try container.encodeUnlessZero(readMs, forKey: .readMs)
        try container.encodeUnlessZero(historyCleared, forKey: .historyCleared)
    }
}

extension NovelSyncEntry: Codable {
    enum CodingKeys: String, CodingKey {
        case source = "s", url = "u", kind = "k", title = "t", author = "a", thumbnailURL = "th"
        case externalIDs = "ids", library = "l", chapterFlags = "cf", viewerFlags = "v", categories = "c"
        case tracks = "tr", chapters = "ch"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try NovelSyncKey(
            source: container.decode(Int64.self, forKey: .source),
            url: container.decode(String.self, forKey: .url)
        )
        kind = try container.decodeIfPresent(Int.self, forKey: .kind) ?? 0
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        author = try container.decodeIfPresent(String.self, forKey: .author)
        thumbnailURL = try container.decodeIfPresent(String.self, forKey: .thumbnailURL)
        externalIDs = try container.decodeIfPresent([String: String].self, forKey: .externalIDs) ?? [:]
        library = try container.decode(.library, default: SyncLibraryState(favorite: false, dateAdded: 0))
        chapterFlags = try container.decode(.chapterFlags, default: 0)
        viewerFlags = try container.decode(.viewerFlags, default: 0)
        categories = try container.decode(.categories, default: [])
        tracks = try container.decodeIfPresent([MediaSyncTrack].self, forKey: .tracks) ?? []
        chapters = try container.decodeIfPresent([NovelSyncChapter].self, forKey: .chapters) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(key.source, forKey: .source)
        try container.encode(key.url, forKey: .url)
        if kind != 0 {
            try container.encode(kind, forKey: .kind)
        }
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(author, forKey: .author)
        try container.encodeIfPresent(thumbnailURL, forKey: .thumbnailURL)
        if !externalIDs.isEmpty {
            try container.encode(externalIDs, forKey: .externalIDs)
        }
        try container.encode(library, forKey: .library)
        try container.encode(chapterFlags, forKey: .chapterFlags, unless: 0)
        try container.encode(viewerFlags, forKey: .viewerFlags, unless: 0)
        try container.encode(categories, forKey: .categories, unless: [])
        if !tracks.isEmpty {
            try container.encode(tracks, forKey: .tracks)
        }
        if !chapters.isEmpty {
            try container.encode(chapters, forKey: .chapters)
        }
    }
}
