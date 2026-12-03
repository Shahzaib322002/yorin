import Foundation
import MangaData

/// `Shiori Sync/media/<installID>.json.gz`: one device's media snapshot (anime, TV, movies) and
/// who wrote it, gzipped JSON. Kept out of `devices/` so builds without media sync never read it,
/// and so the manga file stays exactly as before. Format: `docs/media-sync.md`.
///
/// Versioning as `SyncFile`: `format` is the version that wrote the file, `minReader` the oldest
/// reader that understands it; a reader older than `minReader` skips the file and says so.
public struct MediaSyncFile: Codable, Sendable {
    public static let formatVersion = 1
    public static let minReaderVersion = 1

    public var format: Int
    public var minReader: Int
    public var device: SyncDevice
    /// When the file was written, in milliseconds.
    public var writtenAt: Millis
    public var snapshot: MediaSyncSnapshot

    public init(device: SyncDevice, writtenAt: Millis, snapshot: MediaSyncSnapshot) {
        format = Self.formatVersion
        minReader = Self.minReaderVersion
        self.device = device
        self.writtenAt = writtenAt
        self.snapshot = snapshot
    }

    enum CodingKeys: String, CodingKey {
        case format = "fv", minReader = "mr", device = "d", writtenAt = "at", snapshot = "s"
    }

    /// Gzipped JSON.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try Gzip.compress(encoder.encode(self))
    }

    /// Reads a file, gzipped or plain JSON.
    public static func decode(_ data: Data) throws -> MediaSyncFile {
        let json = Gzip.isGzip(data) ? try Gzip.decompress(data) : data
        let header = try JSONDecoder().decode(MediaSyncFileHeader.self, from: json)
        guard header.minReader <= formatVersion else {
            throw SyncFileError.newerFormat(header.device.name, header.format)
        }
        return try JSONDecoder().decode(MediaSyncFile.self, from: json)
    }
}

private struct MediaSyncFileHeader: Decodable {
    var format: Int
    var minReader: Int
    var device: SyncDevice

    enum CodingKeys: String, CodingKey {
        case format = "fv", minReader = "mr", device = "d"
    }
}
