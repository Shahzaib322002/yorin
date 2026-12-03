import Foundation
@testable import MangaData

// Readers that know only what another app's schema knows, with the field numbers typed in by
// hand from that app's models (not taken from `BackupFieldPlan`), so a wrong number in the plan
// shows up as a mismatch here.

/// Stock Mihon's top level: `Backup(1 backupManga, 2 backupCategories, 101 backupSources, …)`.
/// kotlinx skips every other field.
struct StockMihonShape {
    var manga: [Data] = []
    var categories: [Data] = []
    var sources: [Data] = []

    init(_ protobuf: Data) throws {
        var reader = Protobuf.Reader(protobuf)
        for (field, value) in try reader.fields() {
            switch field {
            case 1: manga.append(value.data)
            case 2: categories.append(value.data)
            case 101: sources.append(value.data)
            default: break
            }
        }
    }

    /// The bytes those fields would have on their own, as the pre-media encoder wrote them.
    func reencoded() -> Data {
        var writer = Protobuf.Writer()
        for item in manga {
            writer.bytes(1, item)
        }
        for item in categories {
            writer.bytes(2, item)
        }
        for item in sources {
            writer.bytes(101, item)
        }
        return writer.data
    }
}

/// Aniyomi's current top level and anime models (`data/backup/models/*.kt`).
struct AniyomiShape {
    struct Episode {
        var url = "", name = "", seen = false, bookmark = false, filler = false
        var lastSecondSeen: Int64 = 0, totalSeconds: Int64 = 0, number: Float = 0
    }

    struct Track {
        var syncID = 0, libraryIDPresent = false, mediaID: Int64 = 0, lastEpisodeSeen: Float = 0, score: Float = 0
    }

    struct Anime {
        var source: Int64 = 0, url = "", title = "", favorite = true, categories: [Int64] = []
        var episodes: [Episode] = [], tracks: [Track] = [], history: [(String, Int64)] = []
        var fieldNumbers: Set<Int> = []
        var seasonNumber: Double = -1
    }

    var isLegacy = true
    var topFields: Set<Int> = []
    var anime: [Anime] = []
    var categories: [(name: String, order: Int64)] = []
    var sources: [(name: String, id: Int64)] = []

    init(_ protobuf: Data) throws {
        var reader = Protobuf.Reader(protobuf)
        for (field, value) in try reader.fields() {
            topFields.insert(field)
            switch field {
            case 500: isLegacy = value.bool
            case 501: try anime.append(Self.anime(value.data))
            case 502: try categories.append(Self.category(value.data))
            case 503: try sources.append(Self.source(value.data))
            default: break
            }
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    static func anime(_ data: Data) throws -> Anime {
        var anime = Anime()
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            anime.fieldNumbers.insert(field)
            switch field {
            case 1: anime.source = value.int64
            case 2: anime.url = value.string
            case 3: anime.title = value.string
            case 16: try anime.episodes.append(episode(value.data))
            case 17: anime.categories += value.packedVarints.map { Int64(bitPattern: $0) }
            case 18: try anime.tracks.append(track(value.data))
            case 100: anime.favorite = value.bool
            case 104: try anime.history.append(history(value.data))
            case 505: anime.seasonNumber = value.double
            default: break
            }
        }
        return anime
    }

    static func episode(_ data: Data) throws -> Episode {
        var episode = Episode()
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case 1: episode.url = value.string
            case 2: episode.name = value.string
            case 4: episode.seen = value.bool
            case 5: episode.bookmark = value.bool
            case 6: episode.lastSecondSeen = value.int64
            case 9: episode.number = value.float
            case 16: episode.totalSeconds = value.int64
            case 501: episode.filler = value.bool
            default: break
            }
        }
        return episode
    }

    static func track(_ data: Data) throws -> Track {
        var track = Track()
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case 1: track.syncID = value.int
            case 2: track.libraryIDPresent = true
            case 6: track.lastEpisodeSeen = value.float
            case 8: track.score = value.float
            case 100: track.mediaID = value.int64
            default: break
            }
        }
        return track
    }

    static func history(_ data: Data) throws -> (String, Int64) {
        var url = ""
        var last: Int64 = 0
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            if field == 1 {
                url = value.string
            }
            if field == 2 {
                last = value.int64
            }
        }
        return (url, last)
    }

    static func category(_ data: Data) throws -> (name: String, order: Int64) {
        var name = ""
        var order: Int64 = 0
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            if field == 1 {
                name = value.string
            }
            if field == 2 {
                order = value.int64
            }
        }
        return (name, order)
    }

    static func source(_ data: Data) throws -> (name: String, id: Int64) {
        var name = ""
        var id: Int64 = 0
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            if field == 1 {
                name = value.string
            }
            if field == 2 {
                id = value.int64
            }
        }
        return (name, id)
    }
}
