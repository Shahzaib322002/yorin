import Foundation
import MangaData

/// One app install taking part in sync. Tachiyomi and Shiori on the same phone are two
/// devices, each with its own file.
public struct SyncDevice: Codable, Hashable, Sendable, Identifiable {
    /// Random, made once per install.
    public var installID: String
    public var name: String
    /// "Tachiyomi" or "Shiori".
    public var brand: String
    /// "iPhone", "iPad".
    public var model: String
    public var appVersion: String

    public var id: String {
        installID
    }

    public init(installID: String, name: String, brand: String, model: String = "", appVersion: String = "") {
        self.installID = installID
        self.name = name
        self.brand = brand
        self.model = model
        self.appVersion = appVersion
    }

    enum CodingKeys: String, CodingKey {
        case installID = "id", name = "n", brand = "b", model = "m", appVersion = "v"
    }
}

/// `Shiori Sync/devices/<installID>.json`: one device's snapshot and who wrote it.
///
/// Versioning: `format` is the version that wrote the file, `minReader` the oldest reader that
/// understands it. Additions that older readers can ignore keep `minReader`; a change older
/// readers would misread raises it, and they skip the file (and say so) instead of merging it.
public struct SyncFile: Codable, Sendable {
    /// 2 added `extras` (settings and covers) and category sorts, which older readers ignore.
    /// 3 added the device behind each chapter's reading position (`pd`), also ignored by them.
    public static let formatVersion = 3
    public static let minReaderVersion = 1

    public var format: Int
    public var minReader: Int
    public var device: SyncDevice
    /// When the file was written, in milliseconds.
    public var writtenAt: Millis
    public var snapshot: SyncSnapshot
    /// Settings and custom covers; files from older builds have none.
    public var extras: SyncExtras?

    public init(device: SyncDevice, writtenAt: Millis, snapshot: SyncSnapshot, extras: SyncExtras? = nil) {
        format = Self.formatVersion
        minReader = Self.minReaderVersion
        self.device = device
        self.writtenAt = writtenAt
        self.snapshot = snapshot
        self.extras = extras?.isEmpty == true ? nil : extras
    }

    enum CodingKeys: String, CodingKey {
        case format = "fv", minReader = "mr", device = "d", writtenAt = "at", snapshot = "s", extras = "x"
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// Reads a file, plain or gzipped JSON.
    public static func decode(_ data: Data) throws -> SyncFile {
        let json = Gzip.isGzip(data) ? try Gzip.decompress(data) : data
        let header = try JSONDecoder().decode(SyncFileHeader.self, from: json)
        guard header.minReader <= formatVersion else {
            throw SyncFileError.newerFormat(header.device.name, header.format)
        }
        return try JSONDecoder().decode(SyncFile.self, from: json)
    }
}

/// Just enough of a `SyncFile` to tell whether the rest can be read.
private struct SyncFileHeader: Decodable {
    var format: Int
    var minReader: Int
    var device: SyncDevice

    enum CodingKeys: String, CodingKey {
        case format = "fv", minReader = "mr", device = "d"
    }
}

public enum SyncFileError: Error, LocalizedError, Equatable {
    case newerFormat(String, Int)

    public var errorDescription: String? {
        switch self {
        case let .newerFormat(device, _):
            "\(device) uses a newer sync format. Update the app on this device to sync with it."
        }
    }
}
