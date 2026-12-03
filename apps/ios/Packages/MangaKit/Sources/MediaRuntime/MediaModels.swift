import Foundation

// What media sources return (mediaApi 1, the extension repo's sdk/media/models.ts). Models are
// read leniently from JSON: a number written as a string is still a number, unknown fields are kept
// in `extra`, and a missing optional field is nil.

/// `getInfo()`: the source's own description.
public struct MediaSourceInfo: Sendable, Hashable {
    public var name: String
    public var lang: String
    public var baseUrl: String
    public var logo: String?
    /// `anime`, `movie` or `tv`.
    public var type: String
    public var version: String

    public init(json: JSONValue) {
        name = json["name"]?.string ?? ""
        lang = json["lang"]?.string ?? ""
        baseUrl = json["baseUrl"]?.string ?? ""
        logo = json["logo"]?.nonEmptyString
        type = json["type"]?.string ?? json["type"]?.strings.first ?? "anime"
        version = json["version"]?.string ?? ""
    }
}

/// Options passed to browse and detail calls.
public struct MediaCallOptions: Sendable, Hashable {
    /// The cut the user picked (`sub` or `dub`); sources listing them separately use it.
    public var category: String?
    /// Anything later mediaApi levels add.
    public var extra: [String: JSONValue]

    public init(category: String? = nil, extra: [String: JSONValue] = [:]) {
        self.category = category
        self.extra = extra
    }

    public static let none = MediaCallOptions()

    var json: JSONValue {
        var object = extra
        if let category {
            object["category"] = .string(category)
        }
        return .object(object)
    }
}

/// A card: one show or movie in a list.
public struct MediaItem: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    /// What the app passes back to `getDetail`.
    public var url: String
    public var cover: String?
    public var englishTitle: String?
    public var type: String?
    /// The year as the source wrote it (some write `"2023"`, some `2023`).
    public var year: String?
    public var genres: [String]
    public var subCount: Int?
    public var dubCount: Int?
    public var sourceId: String?
    public var extra: [String: JSONValue]

    static let keys: Set<String> = [
        "id", "title", "url", "cover", "englishTitle", "type", "year", "genres", "subCount", "dubCount", "sourceId",
    ]

    public init(json: JSONValue) {
        url = json["url"]?.string ?? ""
        id = json["id"]?.nonEmptyString ?? url
        title = json["title"]?.string ?? ""
        cover = json["cover"]?.nonEmptyString
        englishTitle = json["englishTitle"]?.nonEmptyString
        type = json["type"]?.nonEmptyString
        year = json["year"]?.nonEmptyString
        genres = json["genres"]?.strings ?? []
        subCount = json["subCount"]?.int
        dubCount = json["dubCount"]?.int
        sourceId = json["sourceId"]?.nonEmptyString
        extra = json.object?.removing(Self.keys) ?? [:]
    }

    static func list(_ json: JSONValue) -> [MediaItem] {
        (json.array ?? []).filter { $0.object != nil }.map(MediaItem.init(json:))
    }
}

/// A row of the source's home screen. A row with an `id` pages through `getHomePage`.
public struct MediaHomeSection: Sendable, Hashable {
    public var title: String
    public var id: String?
    public var items: [MediaItem]

    public init(json: JSONValue) {
        title = json["title"]?.string ?? ""
        id = json["id"]?.nonEmptyString
        items = MediaItem.list(json["items"] ?? .null)
    }
}

/// One episode of a show (a movie has one).
public struct MediaEpisode: Sendable, Hashable, Identifiable {
    public var id: String
    /// The source's number; the app maps it to tracker numbering.
    public var number: Double
    public var title: String?
    /// What the app passes to `getVideoSources`.
    public var url: String
    public var thumbnail: String?
    public var airDate: String?
    public var filler: Bool
    public var extra: [String: JSONValue]

    static let keys: Set<String> = ["id", "number", "title", "url", "thumbnail", "airDate", "filler"]

    public init(json: JSONValue) {
        url = json["url"]?.string ?? ""
        id = json["id"]?.nonEmptyString ?? url
        number = json["number"]?.double ?? 0
        title = json["title"]?.nonEmptyString
        thumbnail = json["thumbnail"]?.nonEmptyString
        airDate = json["airDate"]?.nonEmptyString
        filler = json["filler"]?.bool ?? false
        extra = json.object?.removing(Self.keys) ?? [:]
    }

    static func list(_ json: JSONValue) -> [MediaEpisode] {
        (json.array ?? []).filter { $0.object != nil }.map(MediaEpisode.init(json:))
    }
}

/// `getDetail`: the item plus its description, ids and episodes.
public struct MediaDetail: Sendable, Hashable {
    public var item: MediaItem
    public var description: String?
    public var status: String?
    public var studios: [String]
    public var episodes: [MediaEpisode]
    public var malId: Int?
    public var anilistId: Int?
    public var tmdbId: Int?
    public var tmdbIsTv: Bool?
    /// Fields neither `MediaItem` nor `MediaDetail` know.
    public var extra: [String: JSONValue]

    static let keys: Set<String> = [
        "description", "status", "studios", "episodes", "malId", "anilistId", "tmdbId", "tmdbIsTv",
    ]

    public init(json: JSONValue) {
        item = MediaItem(json: json)
        description = json["description"]?.nonEmptyString
        status = json["status"]?.nonEmptyString
        studios = json["studios"]?.strings ?? []
        episodes = MediaEpisode.list(json["episodes"] ?? .null)
        malId = json["malId"]?.int
        anilistId = json["anilistId"]?.int
        tmdbId = json["tmdbId"]?.int
        tmdbIsTv = json["tmdbIsTv"]?.bool
        extra = item.extra.removing(Self.keys)
    }

    public var title: String {
        item.title
    }
}

/// A user setting the source declares in `getSettings()`. Values reach the script as
/// `__settings[__SOURCE_ID][key]`.
public struct MediaSettingDef: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable {
        case text, secret, bool, `enum`
    }

    public struct Option: Sendable, Hashable {
        public var value: String
        public var label: String
    }

    public var key: String
    public var label: String
    public var kind: Kind
    public var defaultValue: JSONValue?
    public var options: [Option]
    /// Kept in the Keychain, never in `UserDefaults` or backups: `type: "secret"` or `secret: true`.
    public var isSecret: Bool

    public var id: String {
        key
    }

    public init(json: JSONValue) {
        key = json["key"]?.string ?? ""
        label = json["label"]?.string ?? key
        kind = Kind(rawValue: json["type"]?.string ?? "text") ?? .text
        defaultValue = json["default"]
        options = (json["options"]?.array ?? []).compactMap { option in
            guard let value = option["value"]?.string else { return nil }
            return Option(value: value, label: option["label"]?.string ?? value)
        }
        isSecret = kind == .secret || json["secret"]?.bool == true
    }

    static func list(_ json: JSONValue) -> [MediaSettingDef] {
        (json.array ?? []).map(MediaSettingDef.init(json:)).filter { !$0.key.isEmpty }
    }
}

/// What `__mediaRuntime.describe()` reports once the script is loaded.
public struct MediaSourceDescription: Sendable, Hashable {
    /// `sdk` (a `defineMediaExtension` bundle) or `zangetsu` (plain global functions).
    public var format: String
    public var mediaApi: Int
    public var info: MediaSourceInfo
    public var settings: [MediaSettingDef]
    /// The methods the script defines itself (missing optional ones still answer `[]`).
    public var methods: [String]

    public init(json: JSONValue) {
        format = json["format"]?.string ?? "sdk"
        mediaApi = json["mediaApi"]?.int ?? 1
        info = MediaSourceInfo(json: json["info"] ?? .null)
        settings = MediaSettingDef.list(json["settings"] ?? .null)
        methods = json["methods"]?.strings ?? []
    }
}
