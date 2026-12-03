import Foundation
import GRDB
import MangaCore

/// Milliseconds since 1970, the unit J2K stores dates in.
public typealias Millis = Int64

public extension Millis {
    static var now: Millis {
        Millis((Date().timeIntervalSince1970 * 1000).rounded(.down))
    }
}

/// A row of `mangas`. Mirrors J2K's `Manga`/`MangaImpl`.
public struct MangaRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "mangas"

    public var id: Int64?
    public var source: Int64
    public var url: String
    public var artist: String?
    public var author: String?
    public var description: String?
    public var genre: String?
    public var title: String
    public var status: Int
    public var thumbnailURL: String?
    public var favorite: Bool
    public var lastUpdate: Millis
    public var initialized: Bool
    /// Reading mode and orientation bits (J2K's `viewer_flags`, column `viewer`).
    public var viewerFlags: Int
    public var hideTitle: Bool
    /// Chapter sort, filter and display bits; see `ChapterFlags`.
    public var chapterFlags: Int
    public var dateAdded: Millis
    /// Scanlators hidden in this manga's chapter list, `[a][b]`-encoded as in J2K.
    public var filteredScanlators: String?
    public var updateStrategy: Int
    public var memo: String

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case source, url, artist, author, description, genre, title, status, favorite, initialized, memo
        case thumbnailURL = "thumbnail_url"
        case lastUpdate = "last_update"
        case viewerFlags = "viewer"
        case hideTitle
        case chapterFlags = "chapter_flags"
        case dateAdded = "date_added"
        case filteredScanlators = "filtered_scanlators"
        case updateStrategy = "update_strategy"
    }

    public init(source: Int64, manga: SManga) {
        self.source = source
        url = manga.url
        title = manga.title
        artist = manga.artist
        author = manga.author
        description = manga.description
        genre = manga.genre
        status = manga.status.rawValue
        thumbnailURL = manga.thumbnailURL
        favorite = false
        lastUpdate = 0
        initialized = manga.initialized
        viewerFlags = 0
        hideTitle = false
        chapterFlags = 0
        dateAdded = 0
        filteredScanlators = nil
        updateStrategy = manga.updateStrategy.rawValue
        memo = "{}"
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    /// The fields a source knows about, for passing back to it.
    public var sManga: SManga {
        SManga(
            url: url,
            title: title,
            artist: artist,
            author: author,
            description: description,
            genre: genre,
            status: MangaStatus(rawValue: status) ?? .unknown,
            thumbnailURL: thumbnailURL,
            updateStrategy: UpdateStrategy(rawValue: updateStrategy) ?? .alwaysUpdate,
            initialized: initialized
        )
    }

    /// Copies what a source returned, as J2K's `copyFrom` (optional fields only when present).
    public mutating func apply(_ network: SManga) {
        let merged = sManga.merging(network)
        url = merged.url
        title = merged.title
        artist = merged.artist
        author = merged.author
        description = merged.description
        genre = merged.genre
        status = merged.status.rawValue
        thumbnailURL = merged.thumbnailURL
        updateStrategy = merged.updateStrategy.rawValue
        initialized = merged.initialized
    }

    public var chapterOptions: ChapterFlags {
        get { ChapterFlags(rawValue: chapterFlags) }
        set { chapterFlags = newValue.rawValue }
    }
}

/// J2K's `chapter_flags` bits (`Manga.CHAPTER_*`): sort direction and key, read/downloaded/
/// bookmarked filters, and whether chapters show names or numbers.
public struct ChapterFlags: Hashable, Sendable {
    public var rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    static let sortAscending = 0x0000_0001
    static let sortLocal = 0x0000_1000
    static let filterLocal = 0x0000_2000
    static let readMask = 0x0000_0006
    static let downloadedMask = 0x0000_0018
    static let bookmarkedMask = 0x0000_0060
    static let sortingMask = 0x0000_0300
    static let displayMask = 0x0010_0000

    /// A three-way chapter filter, as J2K's SHOW_ALL / SHOW_X / SHOW_NOT_X.
    public enum TriFilter: Sendable, Hashable, CaseIterable {
        case all, only, exclude
    }

    public enum Sorting: Int, Sendable, Hashable, CaseIterable {
        case source = 0x0000_0000
        case number = 0x0000_0100
        case uploadDate = 0x0000_0200
    }

    private mutating func set(_ value: Int, mask: Int) {
        rawValue = (rawValue & ~mask) | (value & mask)
    }

    private func tri(_ mask: Int, only: Int, exclude: Int) -> TriFilter {
        switch rawValue & mask {
        case only: .only
        case exclude: .exclude
        default: .all
        }
    }

    private mutating func setTri(_ value: TriFilter, mask: Int, only: Int, exclude: Int) {
        set(value == .only ? only : value == .exclude ? exclude : 0, mask: mask)
    }

    public var sortDescending: Bool {
        get { rawValue & Self.sortAscending == 0 }
        set { set(newValue ? 0 : Self.sortAscending, mask: Self.sortAscending) }
    }

    public var sorting: Sorting {
        get { Sorting(rawValue: rawValue & Self.sortingMask) ?? .source }
        set { set(newValue.rawValue, mask: Self.sortingMask) }
    }

    /// Unread only (`.only`) or read only (`.exclude`).
    public var unreadFilter: TriFilter {
        get { tri(Self.readMask, only: 0x02, exclude: 0x04) }
        set { setTri(newValue, mask: Self.readMask, only: 0x02, exclude: 0x04) }
    }

    public var downloadedFilter: TriFilter {
        get { tri(Self.downloadedMask, only: 0x08, exclude: 0x10) }
        set { setTri(newValue, mask: Self.downloadedMask, only: 0x08, exclude: 0x10) }
    }

    public var bookmarkedFilter: TriFilter {
        get { tri(Self.bookmarkedMask, only: 0x20, exclude: 0x40) }
        set { setTri(newValue, mask: Self.bookmarkedMask, only: 0x20, exclude: 0x40) }
    }

    /// Show chapter numbers instead of names.
    public var displayNumber: Bool {
        get { rawValue & Self.displayMask != 0 }
        set { set(newValue ? Self.displayMask : 0, mask: Self.displayMask) }
    }

    /// The manga uses its own sort rather than the global default.
    public var usesLocalSort: Bool {
        get { rawValue & Self.sortLocal != 0 }
        set { set(newValue ? Self.sortLocal : 0, mask: Self.sortLocal) }
    }

    /// The manga uses its own filters rather than the global default.
    public var usesLocalFilter: Bool {
        get { rawValue & Self.filterLocal != 0 }
        set { set(newValue ? Self.filterLocal : 0, mask: Self.filterLocal) }
    }
}

/// A row of `chapters`. Mirrors J2K's `Chapter`.
public struct ChapterRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "chapters"

    public var id: Int64?
    public var mangaID: Int64
    public var url: String
    public var name: String
    public var scanlator: String?
    public var read: Bool
    public var bookmark: Bool
    public var lastPageRead: Int
    public var pagesLeft: Int
    public var chapterNumber: Double
    /// Position in the source's list, 0 = newest.
    public var sourceOrder: Int
    public var dateFetch: Millis
    public var dateUpload: Millis
    public var memo: String

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case mangaID = "manga_id"
        case url, name, scanlator, read, bookmark, memo
        case lastPageRead = "last_page_read"
        case pagesLeft = "pages_left"
        case chapterNumber = "chapter_number"
        case sourceOrder = "source_order"
        case dateFetch = "date_fetch"
        case dateUpload = "date_upload"
    }

    public init(mangaID: Int64, chapter: SChapter, sourceOrder: Int) {
        self.mangaID = mangaID
        url = chapter.url
        name = chapter.name
        scanlator = chapter.scanlator
        read = false
        bookmark = false
        lastPageRead = 0
        pagesLeft = 0
        chapterNumber = Double(chapter.chapterNumber)
        self.sourceOrder = sourceOrder
        dateFetch = 0
        dateUpload = chapter.dateUpload
        memo = "{}"
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    /// J2K's `isRecognizedNumber`.
    public var isRecognizedNumber: Bool {
        chapterNumber >= 0
    }

    public var sChapter: SChapter {
        SChapter(
            url: url,
            name: name,
            dateUpload: dateUpload,
            chapterNumber: Float(chapterNumber),
            scanlator: scanlator
        )
    }
}

/// A row of `categories`. Mirrors J2K's `Category`.
public struct CategoryRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "categories"
    /// J2K's default category, which is not stored.
    public static let defaultID: Int64 = 0

    public var id: Int64?
    public var name: String
    /// Position among categories (`sort` column).
    public var order: Int
    public var flags: Int
    /// Manual manga order, or a one-letter library sort code, `/`-separated as in J2K.
    public var mangaOrder: String

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case name, flags
        case order = "sort"
        case mangaOrder = "manga_order"
    }

    public init(name: String, order: Int, flags: Int = 0, mangaOrder: String = "") {
        self.name = name
        self.order = order
        self.flags = flags
        self.mangaOrder = mangaOrder
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

/// A row of `mangas_categories`.
public struct MangaCategoryRecord: Codable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "mangas_categories"

    public var id: Int64?
    public var mangaID: Int64
    public var categoryID: Int64

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case mangaID = "manga_id"
        case categoryID = "category_id"
    }

    public init(mangaID: Int64, categoryID: Int64) {
        self.mangaID = mangaID
        self.categoryID = categoryID
    }
}

/// A row of `history`: when a chapter was last read and for how long in total.
public struct HistoryRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "history"

    public var id: Int64?
    public var chapterID: Int64
    public var lastRead: Millis
    /// Total reading time in milliseconds.
    public var timeRead: Millis

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "history_id"
        case chapterID = "history_chapter_id"
        case lastRead = "history_last_read"
        case timeRead = "history_time_read"
    }

    public init(chapterID: Int64, lastRead: Millis, timeRead: Millis = 0) {
        self.chapterID = chapterID
        self.lastRead = lastRead
        self.timeRead = timeRead
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

/// A row of `manga_sync`: a manga's entry on a tracker. Mirrors J2K's `Track`.
public struct TrackRecord: Codable, Hashable, Sendable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "manga_sync"

    public var id: Int64?
    public var mangaID: Int64
    /// Which tracker (J2K's TrackManager IDs: 1 MAL, 2 AniList, 3 Kitsu, …).
    public var syncID: Int
    public var mediaID: Int64
    public var libraryID: Int64?
    public var title: String
    public var lastChapterRead: Double
    public var totalChapters: Int
    public var status: Int
    public var score: Double
    public var trackingURL: String
    public var startDate: Millis
    public var finishDate: Millis
    public var isPrivate: Bool

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case mangaID = "manga_id"
        case syncID = "sync_id"
        case mediaID = "remote_id"
        case libraryID = "library_id"
        case title, status, score
        case lastChapterRead = "last_chapter_read"
        case totalChapters = "total_chapters"
        case trackingURL = "remote_url"
        case startDate = "start_date"
        case finishDate = "finish_date"
        case isPrivate = "private"
    }

    public init(
        mangaID: Int64,
        syncID: Int,
        mediaID: Int64,
        libraryID: Int64? = nil,
        title: String,
        lastChapterRead: Double = 0,
        totalChapters: Int = 0,
        status: Int = 0,
        score: Double = 0,
        trackingURL: String = "",
        startDate: Millis = 0,
        finishDate: Millis = 0,
        isPrivate: Bool = false
    ) {
        self.mangaID = mangaID
        self.syncID = syncID
        self.mediaID = mediaID
        self.libraryID = libraryID
        self.title = title
        self.lastChapterRead = lastChapterRead
        self.totalChapters = totalChapters
        self.status = status
        self.score = score
        self.trackingURL = trackingURL
        self.startDate = startDate
        self.finishDate = finishDate
        self.isPrivate = isPrivate
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

/// A row of `sources`: the last known name of a source, for manga whose extension is missing.
public struct SourceRecord: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "sources"

    public var id: Int64
    public var name: String
    public var lang: String

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case name, lang
    }

    public init(id: Int64, name: String, lang: String) {
        self.id = id
        self.name = name
        self.lang = lang
    }
}
