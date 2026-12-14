import Foundation
import MangaData

/// `Shiori Sync/novels/<installID>.json.gz`: one device's novel snapshot (web novels, light novels, books)
/// and who wrote it, gzipped JSON, as `MediaSyncFile` with the novels under `s.n`. Builds without Novels never
/// read it. Format: `docs/media-sync.md`, "Novels".
public struct NovelSyncFile: Codable, Sendable {
    public static let formatVersion = 1
    public static let minReaderVersion = 1

    public var format: Int
    public var minReader: Int
    public var device: SyncDevice
    /// When the file was written, in milliseconds.
    public var writtenAt: Millis
    public var snapshot: NovelSyncSnapshot

    public init(device: SyncDevice, writtenAt: Millis, snapshot: NovelSyncSnapshot) {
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
    public static func decode(_ data: Data) throws -> NovelSyncFile {
        let json = Gzip.isGzip(data) ? try Gzip.decompress(data) : data
        let header = try JSONDecoder().decode(Header.self, from: json)
        guard header.minReader <= formatVersion else {
            throw SyncFileError.newerFormat(header.device.name, header.format)
        }
        return try JSONDecoder().decode(NovelSyncFile.self, from: json)
    }

    private struct Header: Decodable {
        var format: Int
        var minReader: Int
        var device: SyncDevice

        // swiftlint:disable:next nesting
        enum CodingKeys: String, CodingKey {
            case format = "fv", minReader = "mr", device = "d"
        }
    }
}
