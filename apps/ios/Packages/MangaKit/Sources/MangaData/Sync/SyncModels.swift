import Foundation

// What one device tells the others in folder sync: its library, categories and reading state,
// every field with the time it last changed. Keys are short to keep the files small; a field
// left at its default and never changed is omitted.

/// A value sync can merge: on equal timestamps the larger value wins, so every device picks
/// the same one whatever order it reads the files in.
public protocol SyncValue: Codable, Hashable, Sendable {
    func winsTie(over other: Self) -> Bool
}

public extension SyncValue {
    /// Compares the JSON encodings: arbitrary but total and the same on every device. For
    /// `Bool`, `true` wins, so a chapter read and left unread at the same instant stays read.
    func winsTie(over other: Self) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let mine = (try? encoder.encode([self])).flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
        let theirs = (try? encoder.encode([other])).flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
        return mine > theirs
    }
}

extension Bool: SyncValue {}
extension Int: SyncValue {}
extension Double: SyncValue {}
extension String: SyncValue {}
extension Array: SyncValue where Element: SyncValue {}
extension Optional: SyncValue where Wrapped: SyncValue {}

/// A value and when it was last changed, in milliseconds. 0 means "never changed on any device
/// since sync was set up" and loses to any real change. Encoded as `[value, time]`.
public struct Stamped<Value: SyncValue>: Codable, Hashable, Sendable {
    public var value: Value
    public var updatedAt: Millis

    public init(_ value: Value, at updatedAt: Millis = 0) {
        self.value = value
        self.updatedAt = updatedAt
    }

    public init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        value = try container.decode(Value.self)
        updatedAt = try container.decode(Millis.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(value)
        try container.encode(updatedAt)
    }

    /// Last writer wins; a tie goes to `winsTie`.
    public func merged(with other: Stamped) -> Stamped {
        if updatedAt != other.updatedAt {
            return updatedAt > other.updatedAt ? self : other
        }
        if value == other.value {
            return self
        }
        return value.winsTie(over: other.value) ? self : other
    }
}

/// Cross-device identity of a manga: its source and URL.
public struct SyncMangaKey: Hashable, Sendable, Comparable {
    public var source: Int64
    public var url: String

    public init(source: Int64, url: String) {
        self.source = source
        self.url = url
    }

    /// As `sync_changes.key` stores it.
    var stored: String {
        "\(source)\n\(url)"
    }

    public static func < (lhs: SyncMangaKey, rhs: SyncMangaKey) -> Bool {
        (lhs.source, lhs.url) < (rhs.source, rhs.url)
    }
}

/// Library membership. A removal is `favorite == false` with a newer time: the tombstone.
public struct SyncLibraryState: SyncValue {
    public var favorite: Bool
    public var dateAdded: Millis

    public init(favorite: Bool, dateAdded: Millis) {
        self.favorite = favorite
        self.dateAdded = dateAdded
    }

    enum CodingKeys: String, CodingKey {
        case favorite = "f"
        case dateAdded = "a"
    }

    /// In the library beats not in it, then the later date.
    public func winsTie(over other: SyncLibraryState) -> Bool {
        favorite != other.favorite ? favorite : dateAdded > other.dateAdded
    }
}

/// The user's edits to a manga's details (`manga_custom_info`), without the source's values.
public struct SyncCustomInfo: SyncValue {
    public var title: String?
    public var author: String?
    public var artist: String?
    public var description: String?
    public var genre: String?
    public var status: Int?

    public init(
        title: String? = nil,
        author: String? = nil,
        artist: String? = nil,
        description: String? = nil,
        genre: String? = nil,
        status: Int? = nil
    ) {
        self.title = title
        self.author = author
        self.artist = artist
        self.description = description
        self.genre = genre
        self.status = status
    }

    enum CodingKeys: String, CodingKey {
        case title = "t", author = "au", artist = "ar", description = "d", genre = "g", status = "s"
    }
}

public struct SyncCategory: Hashable, Sendable {
    public var id: String
    public var name: Stamped<String>
    public var order: Stamped<Int>
    public var flags: Stamped<Int>
    /// The category's own manga sort: J2K's one-letter code in `manga_order`, or "" for the
    /// library sort. Manual orders (local manga IDs) stay on their device. Older files have none.
    public var sort: Stamped<String>
    public var deleted: Stamped<Bool>

    public init(
        id: String,
        name: Stamped<String>,
        order: Stamped<Int> = Stamped(0),
        flags: Stamped<Int> = Stamped(0),
        sort: Stamped<String> = Stamped(""),
        deleted: Stamped<Bool> = Stamped(false)
    ) {
        self.id = id
        self.name = name
        self.order = order
        self.flags = flags
        self.sort = sort
        self.deleted = deleted
    }

    /// What a category's `manga_order` syncs as: a sort code, or "" for anything else.
    public static func syncedSort(_ mangaOrder: String) -> String {
        mangaOrder.count == 1 ? mangaOrder : ""
    }
}

/// Which entry on a tracker; tokens never leave the device.
public struct SyncTrackLink: SyncValue {
    public var mediaID: Int64
    public var libraryID: Int64?
    public var title: String
    public var url: String
    public var totalChapters: Int
    public var isPrivate: Bool

    public init(
        mediaID: Int64,
        libraryID: Int64? = nil,
        title: String,
        url: String = "",
        totalChapters: Int = 0,
        isPrivate: Bool = false
    ) {
        self.mediaID = mediaID
        self.libraryID = libraryID
        self.title = title
        self.url = url
        self.totalChapters = totalChapters
        self.isPrivate = isPrivate
    }

    enum CodingKeys: String, CodingKey {
        case mediaID = "m", libraryID = "l", title = "t", url = "u", totalChapters = "n", isPrivate = "p"
    }
}

public struct SyncTrack: Codable, Hashable, Sendable {
    public var syncID: Int
    public var link: Stamped<SyncTrackLink>
    public var status: Stamped<Int>
    public var score: Stamped<Double>
    public var progress: Stamped<Double>
    public var deleted: Stamped<Bool>

    public init(
        syncID: Int,
        link: Stamped<SyncTrackLink>,
        status: Stamped<Int> = Stamped(0),
        score: Stamped<Double> = Stamped(0),
        progress: Stamped<Double> = Stamped(0),
        deleted: Stamped<Bool> = Stamped(false)
    ) {
        self.syncID = syncID
        self.link = link
        self.status = status
        self.score = score
        self.progress = progress
        self.deleted = deleted
    }

    enum CodingKeys: String, CodingKey {
        case syncID = "id", link = "l", status = "s", score = "sc", progress = "p", deleted = "x"
    }
}

/// A chapter's read state and history. History times are themselves timestamps, so they merge
/// by taking the latest; `historyCleared` is when it was last removed from history.
/// What a device needs to create a chapter it doesn't have yet, so read state and history
/// land straight away instead of waiting for a source refresh (as a backup restore does).
public struct SyncChapterInfo: Codable, Hashable, Sendable {
    public var name: String
    public var number: Double
    public var scanlator: String?
    public var dateUpload: Millis
    public var sourceOrder: Int
    /// When the chapter arrived as a new chapter (after the manga was added to the library),
    /// so Recents' updates history reaches every device. Absent when it came with the manga,
    /// and in files from older builds (which in turn skip this key when reading).
    public var dateFetch: Millis?

    public init(
        name: String,
        number: Double,
        scanlator: String?,
        dateUpload: Millis,
        sourceOrder: Int,
        dateFetch: Millis? = nil
    ) {
        self.name = name
        self.number = number
        self.scanlator = scanlator
        self.dateUpload = dateUpload
        self.sourceOrder = sourceOrder
        self.dateFetch = dateFetch
    }

    enum CodingKeys: String, CodingKey {
        case name = "n", number = "c", scanlator = "s", dateUpload = "d", sourceOrder = "o", dateFetch = "f"
    }
}

public struct SyncChapter: Hashable, Sendable {
    public var url: String
    /// The chapter's details; older sync files have none.
    public var info: SyncChapterInfo?
    public var read = Stamped(false)
    public var bookmark = Stamped(false)
    public var lastPageRead = Stamped(0)
    /// Where `lastPageRead` was set; it travels with it. Older builds ignore the key.
    public var lastPageDevice: SyncPositionDevice?
    public var lastRead: Millis = 0
    public var timeRead: Millis = 0
    public var historyCleared: Millis = 0

    public init(url: String) {
        self.url = url
    }

    /// The history the merged values leave: none if it was cleared after the last read.
    public var hasHistory: Bool {
        lastRead > 0 && lastRead > historyCleared
    }
}

public struct SyncManga: Hashable, Sendable {
    public var key: SyncMangaKey
    // Enough to show a manga another device added until its source is asked for the rest.
    public var title = ""
    public var author: String?
    public var artist: String?
    public var genre: String?
    public var status = 0
    public var thumbnailURL: String?
    public var sourceName: String?

    public var library = Stamped(SyncLibraryState(favorite: false, dateAdded: 0))
    /// Per-series reader settings (`mangas.viewer`).
    public var viewerFlags = Stamped(0)
    /// Chapter sort, filter and display (`mangas.chapter_flags`).
    public var chapterFlags = Stamped(0)
    /// Scanlators hidden from the chapters (`mangas.filtered_scanlators`), sorted.
    public var excludedScanlators = Stamped([String]())
    /// Category IDs (`SyncCategory.id`), sorted.
    public var categories = Stamped([String]())
    public var customInfo = Stamped(SyncCustomInfo?.none)
    public var tracks: [SyncTrack] = []
    public var chapters: [SyncChapter] = []

    public init(key: SyncMangaKey) {
        self.key = key
    }
}

public struct SyncSnapshot: Codable, Hashable, Sendable {
    public var categories: [SyncCategory]
    public var manga: [SyncManga]

    public init(categories: [SyncCategory] = [], manga: [SyncManga] = []) {
        self.categories = categories
        self.manga = manga
    }

    enum CodingKeys: String, CodingKey {
        case categories = "c", manga = "m"
    }
}
