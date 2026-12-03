import Foundation

/// Publication status of a manga. Raw values match `SManga.UNKNOWN`…`ON_HIATUS` in
/// TachiyomiJ2K, because they are stored in the database and in Android backups.
public enum MangaStatus: Int, Sendable, Hashable, Codable, CaseIterable {
    case unknown = 0
    case ongoing = 1
    case completed = 2
    case licensed = 3
    case publishingFinished = 4
    case cancelled = 5
    case onHiatus = 6
}

/// Whether library updates should refresh a manga. Mirrors `UpdateStrategy`.
public enum UpdateStrategy: Int, Sendable, Hashable, Codable {
    case alwaysUpdate = 0
    case onlyFetchOnce = 1
}

/// A manga as a source sees it. Mirrors `SManga`.
///
/// `url` is the source-relative key (usually a path), not necessarily a full URL. It is what
/// the database and backups use to identify the manga within a source.
public struct SManga: Sendable, Hashable, Codable {
    public var url: String
    public var title: String
    public var artist: String?
    public var author: String?
    public var description: String?
    /// Comma-separated genres, as upstream stores them.
    public var genre: String?
    public var status: MangaStatus
    public var thumbnailURL: String?
    public var updateStrategy: UpdateStrategy
    /// `true` once `details(_:)` has filled the fields a listing page leaves empty.
    public var initialized: Bool

    public init(
        url: String,
        title: String,
        artist: String? = nil,
        author: String? = nil,
        description: String? = nil,
        genre: String? = nil,
        status: MangaStatus = .unknown,
        thumbnailURL: String? = nil,
        updateStrategy: UpdateStrategy = .alwaysUpdate,
        initialized: Bool = false
    ) {
        self.url = url
        self.title = title
        self.artist = artist
        self.author = author
        self.description = description
        self.genre = genre
        self.status = status
        self.thumbnailURL = thumbnailURL
        self.updateStrategy = updateStrategy
        self.initialized = initialized
    }

    /// This manga updated with what a source returned. Mirrors `SManga.copyFrom`: optional fields
    /// are only replaced when `other` has them, status and update strategy always are.
    ///
    /// Upstream parsers often leave the URL and title out of a details response, because the app
    /// already has them, so those two are only replaced when `other` has a non-empty value.
    public func merging(_ other: SManga) -> SManga {
        var merged = self
        if !other.url.isEmpty {
            merged.url = other.url
        }
        if !other.title.isEmpty {
            merged.title = other.title
        }
        if let author = other.author {
            merged.author = author
        }
        if let artist = other.artist {
            merged.artist = artist
        }
        if let description = other.description {
            merged.description = description
        }
        if let genre = other.genre {
            merged.genre = genre
        }
        if let thumbnailURL = other.thumbnailURL {
            merged.thumbnailURL = thumbnailURL
        }
        merged.status = other.status
        merged.updateStrategy = other.updateStrategy
        merged.initialized = initialized || other.initialized
        return merged
    }

    /// Genres split on commas, trimmed, empties dropped.
    public var genres: [String] {
        (genre ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// A chapter as a source sees it. Mirrors `SChapter`.
public struct SChapter: Sendable, Hashable, Codable {
    public var url: String
    public var name: String
    /// Upload time in milliseconds since 1970, the unit J2K stores in its database and backups.
    /// `0` means unknown.
    public var dateUpload: Int64
    /// `-1` means the number is unknown, as upstream.
    public var chapterNumber: Float
    public var scanlator: String?

    public init(
        url: String,
        name: String,
        dateUpload: Int64 = 0,
        chapterNumber: Float = -1,
        scanlator: String? = nil
    ) {
        self.url = url
        self.name = name
        self.dateUpload = dateUpload
        self.chapterNumber = chapterNumber
        self.scanlator = scanlator
    }

    /// Sets `dateUpload` from a `Date`, truncating to whole milliseconds.
    public mutating func setDateUpload(_ date: Date?) {
        dateUpload = date.map { Int64(($0.timeIntervalSince1970 * 1000).rounded(.down)) } ?? 0
    }
}

/// One page of a chapter. Mirrors the data part of `Page`; load status and progress belong
/// to the reader, not to sources.
///
/// A source either knows the image URL straight away (`imageURL`) or only a page URL that
/// has to be fetched first to find it (`url`).
public struct Page: Sendable, Hashable, Codable {
    public var index: Int
    public var url: String
    public var imageURL: String?

    public init(index: Int, url: String = "", imageURL: String? = nil) {
        self.index = index
        self.url = url
        self.imageURL = imageURL
    }

    /// One-based page number for display.
    public var number: Int {
        index + 1
    }
}

/// One page of a listing (popular, latest or search results). Mirrors `MangasPage`.
public struct MangaPage: Sendable, Hashable {
    public var mangas: [SManga]
    public var hasNextPage: Bool

    public init(mangas: [SManga], hasNextPage: Bool) {
        self.mangas = mangas
        self.hasNextPage = hasNextPage
    }
}
