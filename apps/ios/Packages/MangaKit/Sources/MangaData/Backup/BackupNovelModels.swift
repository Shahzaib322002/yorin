import Foundation

// The decoders are field-number tables: one switch case per protobuf field reads clearest.
// swiftlint:disable cyclomatic_complexity

// Novel backup messages (`docs/media-backup-format.md`, "Novels"). Field numbers are in `BackupFieldPlan`.

/// `BackupNovel` (top-level 7701): a web novel, light novel or book.
public struct BackupNovel: Equatable, Sendable {
    public var source: Int64
    public var url: String
    public var title = ""
    public var author: String?
    public var artist: String?
    public var description: String?
    public var genres: [String] = []
    public var status = 0
    public var coverURL: String?
    /// 0 web novel, 1 light novel, 2 book.
    public var kind = 0
    public var dateAdded: Int64 = 0
    public var favorite = true
    /// Novel category `order` values, as for manga.
    public var categories: [Int] = []
    public var chapters: [BackupNovelChapter] = []
    public var history: [BackupHistory] = []
    public var tracks: [BackupNovelTrack] = []
    public var externalIDs: [BackupExternalID] = []
    public var viewerFlags = 0
    public var annotations: [BackupNovelAnnotation] = []

    public init(source: Int64, url: String) {
        self.source = source
        self.url = url
    }

    init(protobuf data: Data) throws {
        typealias Field = BackupFieldPlan.Novel
        source = 0
        url = ""
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case Field.source: source = value.int64
            case Field.url: url = value.string
            case Field.title: title = value.string
            case Field.author: author = value.string
            case Field.artist: artist = value.string
            case Field.description: description = value.string
            case Field.genres: genres.append(value.string)
            case Field.status: status = value.int
            case Field.coverURL: coverURL = value.string
            case Field.kind: kind = value.int
            case Field.dateAdded: dateAdded = value.int64
            case Field.favorite: favorite = value.bool
            case Field.categories: categories += value.packedVarints
                .map { Int(truncatingIfNeeded: Int64(bitPattern: $0)) }
            case Field.chapters: try chapters.append(BackupNovelChapter(protobuf: value.data))
            case Field.history: try history.append(BackupHistory(
                    protobuf: value.data, urlField: 1, lastReadField: 2, durationField: 3
                ))
            case Field.tracks: try tracks.append(BackupNovelTrack(protobuf: value.data))
            case Field.externalIDs: try externalIDs.append(BackupExternalID(protobuf: value.data))
            case Field.viewerFlags: viewerFlags = value.int
            case Field.annotations: try annotations.append(BackupNovelAnnotation(protobuf: value.data))
            default: break
            }
        }
    }

    func protobuf() -> Data {
        typealias Field = BackupFieldPlan.Novel
        var writer = Protobuf.Writer()
        writer.int(Field.source, source, always: true)
        writer.string(Field.url, url, always: true)
        writer.string(Field.title, title)
        writer.string(Field.author, author)
        writer.string(Field.artist, artist)
        writer.string(Field.description, description)
        for genre in genres {
            writer.string(Field.genres, genre, always: true)
        }
        writer.int(Field.status, status)
        writer.string(Field.coverURL, coverURL)
        writer.int(Field.kind, kind)
        writer.int(Field.dateAdded, dateAdded)
        writer.bool(Field.favorite, favorite, always: true)
        for category in categories {
            writer.int(Field.categories, category, always: true)
        }
        for chapter in chapters {
            writer.bytes(Field.chapters, chapter.protobuf())
        }
        for entry in history {
            writer.bytes(Field.history, entry.protobuf())
        }
        for track in tracks {
            writer.bytes(Field.tracks, track.protobuf())
        }
        for externalID in externalIDs {
            writer.bytes(Field.externalIDs, externalID.protobuf())
        }
        writer.int(Field.viewerFlags, viewerFlags)
        for annotation in annotations {
            writer.bytes(Field.annotations, annotation.protobuf())
        }
        return writer.data
    }
}

/// `BackupNovelAnnotation` (`BackupNovel.19`): a bookmark with a location or a highlight, with its note.
public struct BackupNovelAnnotation: Equatable, Sendable {
    public var chapterURL: String
    public var locator: String
    /// 0 bookmark, 1 highlight.
    public var kind = 0
    /// 0...3.
    public var color = 0
    public var text = ""
    public var note = ""
    public var createdAt: Int64 = 0
    public var updatedAt: Int64 = 0

    public init(chapterURL: String, locator: String) {
        self.chapterURL = chapterURL
        self.locator = locator
    }

    init(protobuf data: Data) throws {
        typealias Field = BackupFieldPlan.NovelAnnotation
        chapterURL = ""
        locator = ""
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case Field.chapterURL: chapterURL = value.string
            case Field.locator: locator = value.string
            case Field.kind: kind = value.int
            case Field.color: color = value.int
            case Field.text: text = value.string
            case Field.note: note = value.string
            case Field.createdAt: createdAt = value.int64
            case Field.updatedAt: updatedAt = value.int64
            default: break
            }
        }
    }

    func protobuf() -> Data {
        typealias Field = BackupFieldPlan.NovelAnnotation
        var writer = Protobuf.Writer()
        writer.string(Field.chapterURL, chapterURL, always: true)
        writer.string(Field.locator, locator, always: true)
        writer.int(Field.kind, kind)
        writer.int(Field.color, color)
        writer.string(Field.text, text)
        writer.string(Field.note, note)
        writer.int(Field.createdAt, createdAt)
        writer.int(Field.updatedAt, updatedAt)
        return writer.data
    }
}

/// `BackupNovelChapter`.
public struct BackupNovelChapter: Equatable, Sendable {
    public var url: String
    public var name: String
    /// -1 when unknown.
    public var number: Float = -1
    /// The volume name; empty when none.
    public var volume = ""
    public var read = false
    public var bookmark = false
    public var locator: String?
    public var progress: Double = 0
    public var dateFetch: Int64 = 0
    public var dateUpload: Int64 = 0
    public var lastRead: Int64 = 0

    public init(url: String, name: String) {
        self.url = url
        self.name = name
    }

    init(protobuf data: Data) throws {
        typealias Field = BackupFieldPlan.NovelChapter
        url = ""
        name = ""
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case Field.url: url = value.string
            case Field.name: name = value.string
            case Field.number: number = value.float
            case Field.volume: volume = value.string
            case Field.read: read = value.bool
            case Field.bookmark: bookmark = value.bool
            case Field.locator: locator = value.string
            case Field.progress: progress = value.double
            case Field.dateFetch: dateFetch = value.int64
            case Field.dateUpload: dateUpload = value.int64
            case Field.lastRead: lastRead = value.int64
            default: break
            }
        }
    }

    func protobuf() -> Data {
        typealias Field = BackupFieldPlan.NovelChapter
        var writer = Protobuf.Writer()
        writer.string(Field.url, url, always: true)
        writer.string(Field.name, name, always: true)
        writer.float(Field.number, number)
        writer.string(Field.volume, volume)
        writer.bool(Field.read, read)
        writer.bool(Field.bookmark, bookmark)
        writer.string(Field.locator, locator)
        writer.double(Field.progress, progress)
        writer.int(Field.dateFetch, dateFetch)
        writer.int(Field.dateUpload, dateUpload)
        writer.int(Field.lastRead, lastRead)
        return writer.data
    }
}

/// `BackupNovelTrack`: `BackupAnimeTracking`'s layout with chapter names; field 3 is reserved.
public struct BackupNovelTrack: Equatable, Sendable {
    public var syncID: Int
    public var libraryID: Int64 = 0
    public var remoteID: Int64 = 0
    public var trackingURL = ""
    public var title = ""
    public var lastChapterRead: Float = 0
    public var totalChapters = 0
    public var score: Float = 0
    public var status = 0
    public var startedReadingDate: Int64 = 0
    public var finishedReadingDate: Int64 = 0
    public var isPrivate = false

    public init(syncID: Int) {
        self.syncID = syncID
    }

    init(protobuf data: Data) throws {
        typealias Field = BackupFieldPlan.NovelTrack
        syncID = 0
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case Field.syncID: syncID = value.int
            case Field.libraryID: libraryID = value.int64
            case Field.trackingURL: trackingURL = value.string
            case Field.title: title = value.string
            case Field.lastChapterRead: lastChapterRead = value.float
            case Field.totalChapters: totalChapters = value.int
            case Field.score: score = value.float
            case Field.status: status = value.int
            case Field.startedReadingDate: startedReadingDate = value.int64
            case Field.finishedReadingDate: finishedReadingDate = value.int64
            case Field.isPrivate: isPrivate = value.bool
            case Field.remoteID: remoteID = value.int64
            default: break
            }
        }
    }

    func protobuf() -> Data {
        typealias Field = BackupFieldPlan.NovelTrack
        var writer = Protobuf.Writer()
        writer.int(Field.syncID, syncID, always: true)
        writer.int(Field.libraryID, libraryID, always: true)
        writer.string(Field.trackingURL, trackingURL)
        writer.string(Field.title, title)
        writer.float(Field.lastChapterRead, lastChapterRead)
        writer.int(Field.totalChapters, totalChapters)
        writer.float(Field.score, score)
        writer.int(Field.status, status)
        writer.int(Field.startedReadingDate, startedReadingDate)
        writer.int(Field.finishedReadingDate, finishedReadingDate)
        writer.bool(Field.isPrivate, isPrivate)
        writer.int(Field.remoteID, remoteID)
        return writer.data
    }
}

/// `ShioriExtras.novelRepos` entry (an LNReader plugin repo).
public struct BackupNovelSourceRepo: Equatable, Sendable {
    public var url: String
    public var name = ""

    public init(url: String, name: String = "") {
        self.url = url
        self.name = name
    }

    init(protobuf data: Data) throws {
        typealias Field = BackupFieldPlan.NovelSourceRepo
        url = ""
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case Field.url: url = value.string
            case Field.name: name = value.string
            default: break
            }
        }
    }

    func protobuf() -> Data {
        var writer = Protobuf.Writer()
        writer.string(BackupFieldPlan.NovelSourceRepo.url, url, always: true)
        writer.string(BackupFieldPlan.NovelSourceRepo.name, name)
        return writer.data
    }
}

// swiftlint:enable cyclomatic_complexity
