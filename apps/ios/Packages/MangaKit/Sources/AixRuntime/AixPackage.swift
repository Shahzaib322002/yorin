import Foundation
import SourceRuntime

/// The `info` part of a package's `source.json`.
public struct AixSourceInfo: Codable, Hashable, Sendable {
    /// Unique ID, such as `en.mangakakalot`.
    public let id: String
    public let name: String
    public let altNames: [String]?
    public let version: Int
    public let url: String?
    public let urls: [String]?
    /// 0 no NSFW content, 1 some, 2 mostly.
    public let contentRating: Int?
    public let languages: [String]
    public let minAppVersion: String?
    public let maxAppVersion: String?

    /// The site, for "Open in browser" and the `Referer` of covers.
    public var baseURL: String? {
        url ?? urls?.first
    }
}

/// The `config` part of `source.json`.
public struct AixSourceConfig: Codable, Hashable, Sendable {
    /// "single" (the default) or "multi": whether several languages can be enabled at once.
    public let languageSelectType: String?
    public let supportsArtistSearch: Bool?
    public let supportsAuthorSearch: Bool?
    public let supportsTagSearch: Bool?
    /// Offer the `info.urls` as a "url" setting.
    public let allowsBaseUrlSelect: Bool?
    public let breakingChangeVersion: Int?
    public let hidesFiltersWhileSearching: Bool?
    public let maximumParallelRequests: Int?

    static let empty = AixSourceConfig(
        languageSelectType: nil,
        supportsArtistSearch: nil,
        supportsAuthorSearch: nil,
        supportsTagSearch: nil,
        allowsBaseUrlSelect: nil,
        breakingChangeVersion: nil,
        hidesFiltersWhileSearching: nil,
        maximumParallelRequests: nil
    )
}

/// An unpacked `.aix` file: a ZIP with `Payload/source.json`, `Payload/main.wasm`, and optionally
/// `Payload/filters.json`, `Payload/settings.json` and `Payload/icon.png`.
public struct AixPackage: Sendable {
    public let info: AixSourceInfo
    public let config: AixSourceConfig
    let listings: [AixListing]
    let filters: [AixFilter]
    let settings: [AixSetting]
    let wasm: [UInt8]
    public let icon: Data?

    public enum Failure: Error, LocalizedError, Equatable {
        case missing(String)
        case invalid(String, reason: String)

        public var errorDescription: String? {
            switch self {
            case let .missing(file): "The package has no \(file)."
            case let .invalid(file, reason): "The package's \(file) is invalid: \(reason)"
            }
        }
    }

    private struct SourceJSON: Decodable {
        let info: AixSourceInfo
        let listings: [AixListing]?
        let config: AixSourceConfig?
    }

    public init(data: Data) throws {
        let archive = try ZipArchive(data: data)
        func file(_ name: String) throws -> Data? {
            try archive.contents(of: "Payload/\(name)")
        }
        guard let sourceJSON = try file("source.json") else { throw Failure.missing("source.json") }
        guard let wasm = try file("main.wasm") else { throw Failure.missing("main.wasm") }
        let source = try Self.decode(SourceJSON.self, sourceJSON, file: "source.json")
        info = source.info
        config = source.config ?? .empty
        listings = source.listings ?? []
        filters = try file("filters.json").map { try Self.decode([AixFilter].self, $0, file: "filters.json") } ?? []
        settings = try file("settings.json").map { data in
            do {
                return try AixSetting.decode(json: data)
            } catch {
                throw Failure.invalid("settings.json", reason: error.localizedDescription)
            }
        } ?? []
        self.wasm = Array(wasm)
        icon = try file("icon.png")
    }

    private static func decode<T: Decodable>(_: T.Type, _ data: Data, file: String) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw Failure.invalid(file, reason: String(describing: error))
        }
    }
}
