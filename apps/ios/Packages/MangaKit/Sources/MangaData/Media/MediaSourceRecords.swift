import Foundation
import GRDB

/// A row of `stremio_addon`: an installed add-on, by its transport URL (the manifest URL minus
/// `/manifest.json`).
public struct StremioAddonRecord: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "stremio_addon"

    public var transportURL: String
    public var manifestJSON: String
    public var position: Int
    public var enabled: Bool
    public var addedAt: Millis

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case transportURL = "transport_url"
        case manifestJSON = "manifest_json"
        case position, enabled
        case addedAt = "added_at"
    }

    public init(
        transportURL: String,
        manifestJSON: String = "",
        position: Int = 0,
        enabled: Bool = true,
        addedAt: Millis = 0
    ) {
        self.transportURL = transportURL
        self.manifestJSON = manifestJSON
        self.position = position
        self.enabled = enabled
        self.addedAt = addedAt
    }
}

/// A row of `media_source_repo`. `kind` is `shiori` (our signed index) or `zangetsu`.
public struct MediaSourceRepoRecord: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "media_source_repo"

    public var url: String
    public var name: String
    public var kind: String
    public var signingKey: String?

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case url, name, kind
        case signingKey = "signing_key"
    }

    public init(url: String, name: String = "", kind: String = "shiori", signingKey: String? = nil) {
        self.url = url
        self.name = name
        self.kind = kind
        self.signingKey = signingKey
    }
}

/// A row of `media_mapping`: catalog entry (`anilist` + id, `cinemeta` + imdb id, …) → the url
/// of the same series on one source.
public struct MediaMappingRecord: Codable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "media_mapping"

    public var id: Int64?
    public var catalogProvider: String
    public var catalogID: String
    public var sourceID: Int64
    public var url: String
    /// Chosen by the user ("change"), so the matcher leaves it alone.
    public var manual: Bool
    public var updatedAt: Millis

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id = "_id"
        case catalogProvider = "catalog_provider"
        case catalogID = "catalog_id"
        case sourceID = "source_id"
        case url, manual
        case updatedAt = "updated_at"
    }

    public init(
        catalogProvider: String,
        catalogID: String,
        sourceID: Int64,
        url: String,
        manual: Bool = false,
        updatedAt: Millis = 0
    ) {
        self.catalogProvider = catalogProvider
        self.catalogID = catalogID
        self.sourceID = sourceID
        self.url = url
        self.manual = manual
        self.updatedAt = updatedAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
