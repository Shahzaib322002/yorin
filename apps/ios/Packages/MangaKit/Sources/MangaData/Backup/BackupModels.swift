import Foundation

// The decoders are field-number tables: one switch case per protobuf field reads clearest.
// swiftlint:disable cyclomatic_complexity

// Tachiyomi's backup format: J2K's `data/backup/models/*.kt`, field numbers from their
// @ProtoNumber annotations. Fields J2K does not use (Mihon/SY extras) are skipped on read.

public struct BackupManga: Equatable, Sendable {
    public var source: Int64
    public var url: String
    public var title = ""
    public var artist: String?
    public var author: String?
    public var description: String?
    public var genre: [String] = []
    public var status = 0
    public var thumbnailURL: String?
    public var dateAdded: Int64 = 0
    public var chapters: [BackupChapter] = []
    /// Category `order` values, as J2K stores them.
    public var categories: [Int] = []
    public var tracking: [BackupTracking] = []
    public var favorite = true
    public var chapterFlags = 0
    public var viewerFlags: Int?
    public var history: [BackupHistory] = []
    public var updateStrategy = 0
    public var excludedScanlators: [String] = []

    public init(source: Int64, url: String) {
        self.source = source
        self.url = url
    }

    init(protobuf data: Data) throws {
        source = 0
        url = ""
        var reader = Protobuf.Reader(data)
        var legacyViewer = 0
        for (field, value) in try reader.fields() {
            switch field {
            case 1: source = value.int64
            case 2: url = value.string
            case 3: title = value.string
            case 4: artist = value.string
            case 5: author = value.string
            case 6: description = value.string
            case 7: genre.append(value.string)
            case 8: status = value.int
            case 9: thumbnailURL = value.string
            case 13: dateAdded = value.int64
            case 14: legacyViewer = value.int
            case 16: try chapters.append(BackupChapter(protobuf: value.data))
            case 17: categories += value.packedVarints.map { Int(truncatingIfNeeded: Int64(bitPattern: $0)) }
            case 18: try tracking.append(BackupTracking(protobuf: value.data))
            case 100: favorite = value.bool
            case 101: chapterFlags = value.int
            case 102: try history.append(BackupHistory(
                    protobuf: value.data,
                    urlField: 0,
                    lastReadField: 1,
                    durationField: 2
                ))
            case 103: viewerFlags = value.int
            case 104: try history.append(BackupHistory(
                    protobuf: value.data,
                    urlField: 1,
                    lastReadField: 2,
                    durationField: 3
                ))
            case 105: updateStrategy = value.int
            case 108: excludedScanlators.append(value.string)
            default: break
            }
        }
        if viewerFlags == nil, legacyViewer != 0 {
            viewerFlags = legacyViewer
        }
    }

    func protobuf() -> Data {
        var writer = Protobuf.Writer()
        writer.int(1, source, always: true)
        writer.string(2, url, always: true)
        writer.string(3, title)
        writer.string(4, artist)
        writer.string(5, author)
        writer.string(6, description)
        for genre in genre {
            writer.string(7, genre, always: true)
        }
        writer.int(8, status)
        writer.string(9, thumbnailURL)
        writer.int(13, dateAdded)
        for chapter in chapters {
            writer.bytes(16, chapter.protobuf())
        }
        for category in categories {
            writer.int(17, category, always: true)
        }
        for track in tracking {
            writer.bytes(18, track.protobuf())
        }
        writer.bool(100, favorite, always: true)
        writer.int(101, chapterFlags)
        if let viewerFlags {
            writer.int(103, viewerFlags, always: true)
        }
        for history in history {
            writer.bytes(104, history.protobuf())
        }
        writer.int(105, updateStrategy)
        for scanlator in excludedScanlators {
            writer.string(108, scanlator, always: true)
        }
        return writer.data
    }
}

public struct BackupChapter: Equatable, Sendable {
    public var url: String
    public var name: String
    public var scanlator: String?
    public var read = false
    public var bookmark = false
    public var lastPageRead = 0
    public var dateFetch: Int64 = 0
    public var dateUpload: Int64 = 0
    public var chapterNumber: Float = 0
    public var sourceOrder = 0
    public var pagesLeft = 0

    public init(url: String, name: String) {
        self.url = url
        self.name = name
    }

    init(protobuf data: Data) throws {
        url = ""
        name = ""
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case 1: url = value.string
            case 2: name = value.string
            case 3: scanlator = value.string
            case 4: read = value.bool
            case 5: bookmark = value.bool
            case 6: lastPageRead = value.int
            case 7: dateFetch = value.int64
            case 8: dateUpload = value.int64
            case 9: chapterNumber = value.float
            case 10: sourceOrder = value.int
            case 800: pagesLeft = value.int
            default: break
            }
        }
    }

    func protobuf() -> Data {
        var writer = Protobuf.Writer()
        writer.string(1, url, always: true)
        writer.string(2, name, always: true)
        writer.string(3, scanlator)
        writer.bool(4, read)
        writer.bool(5, bookmark)
        writer.int(6, lastPageRead)
        writer.int(7, dateFetch)
        writer.int(8, dateUpload)
        writer.float(9, chapterNumber)
        writer.int(10, sourceOrder)
        writer.int(800, pagesLeft)
        return writer.data
    }
}

public struct BackupCategory: Equatable, Sendable {
    public var name: String
    public var order = 0
    public var flags = 0

    /// The category's id in the app that wrote it (field 3). Read always; written only for anime
    /// categories, so manga categories keep their bytes.
    public var id: Int64 = 0

    public init(name: String, order: Int, flags: Int = 0, id: Int64 = 0) {
        self.name = name
        self.order = order
        self.flags = flags
        self.id = id
    }

    init(protobuf data: Data) throws {
        name = ""
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case 1: name = value.string
            case 2: order = value.int
            case 3: id = value.int64
            case 100: flags = value.int
            default: break
            }
        }
    }

    func protobuf(includeID: Bool = false) -> Data {
        var writer = Protobuf.Writer()
        writer.string(1, name, always: true)
        writer.int(2, order)
        if includeID {
            writer.int(3, id)
        }
        writer.int(100, flags)
        return writer.data
    }
}

public struct BackupHistory: Equatable, Sendable {
    public var url: String
    public var lastRead: Int64
    public var readDuration: Int64 = 0

    public init(url: String, lastRead: Int64, readDuration: Int64 = 0) {
        self.url = url
        self.lastRead = lastRead
        self.readDuration = readDuration
    }

    init(protobuf data: Data, urlField: Int, lastReadField: Int, durationField: Int) throws {
        url = ""
        lastRead = 0
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case urlField: url = value.string
            case lastReadField: lastRead = value.int64
            case durationField: readDuration = value.int64
            default: break
            }
        }
    }

    func protobuf() -> Data {
        var writer = Protobuf.Writer()
        writer.string(1, url, always: true)
        writer.int(2, lastRead, always: true)
        writer.int(3, readDuration)
        return writer.data
    }
}

public struct BackupTracking: Equatable, Sendable {
    public var syncID: Int
    public var libraryID: Int64 = 0
    public var mediaID: Int64 = 0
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
        syncID = 0
        var reader = Protobuf.Reader(data)
        var legacyMediaID = 0
        for (field, value) in try reader.fields() {
            switch field {
            case 1: syncID = value.int
            case 2: libraryID = value.int64
            case 3: legacyMediaID = value.int
            case 4: trackingURL = value.string
            case 5: title = value.string
            case 6: lastChapterRead = value.float
            case 7: totalChapters = value.int
            case 8: score = value.float
            case 9: status = value.int
            case 10: startedReadingDate = value.int64
            case 11: finishedReadingDate = value.int64
            case 12: isPrivate = value.bool
            case 100: mediaID = value.int64
            default: break
            }
        }
        // Old backups only have the 32-bit id in field 3.
        if mediaID == 0 {
            mediaID = Int64(legacyMediaID)
        }
    }

    func protobuf() -> Data {
        var writer = Protobuf.Writer()
        writer.int(1, syncID, always: true)
        // Mihon and J2K declare libraryId with no default: leaving it out at 0 made them reject the whole backup.
        writer.int(2, libraryID, always: true)
        writer.string(4, trackingURL)
        writer.string(5, title)
        writer.float(6, lastChapterRead)
        writer.int(7, totalChapters)
        writer.float(8, score)
        writer.int(9, status)
        writer.int(10, startedReadingDate)
        writer.int(11, finishedReadingDate)
        writer.bool(12, isPrivate)
        writer.int(100, mediaID)
        return writer.data
    }
}

public struct BackupSource: Equatable, Sendable {
    public var name: String
    public var sourceID: Int64

    public init(name: String, sourceID: Int64) {
        self.name = name
        self.sourceID = sourceID
    }

    init(protobuf data: Data, nameField: Int, idField: Int) throws {
        name = ""
        sourceID = 0
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case nameField: name = value.string
            case idField: sourceID = value.int64
            default: break
            }
        }
    }
}

// swiftlint:enable cyclomatic_complexity
