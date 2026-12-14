import Foundation

/// Top-level field 7700: what Shiori backs up that no Tachiyomi fork has a field for.
public struct ShioriExtras: Equatable, Sendable {
    public var formatVersion = BackupFieldPlan.extrasFormatVersion
    /// Which app wrote it: `shiori-ios` here, `shiori-android` on Android.
    public var appID = ShioriExtras.iosAppID
    public var stremioAddons: [BackupStremioAddon] = []
    public var mediaSourceRepos: [BackupMediaSourceRepo] = []
    /// Media (watching) settings, by preference key.
    public var settings: [BackupSetting] = []
    /// LNReader plugin repos (field 6), never mixed into `mediaSourceRepos`.
    public var novelRepos: [BackupNovelSourceRepo] = []
    /// Manga source repos (field 7): Yorin JS repos and Aidoku source lists, never APK repos.
    public var mangaRepos: [BackupMangaSourceRepo] = []

    public static let iosAppID = "shiori-ios"

    public init(
        stremioAddons: [BackupStremioAddon] = [],
        mediaSourceRepos: [BackupMediaSourceRepo] = [],
        settings: [BackupSetting] = [],
        novelRepos: [BackupNovelSourceRepo] = [],
        mangaRepos: [BackupMangaSourceRepo] = []
    ) {
        self.stremioAddons = stremioAddons
        self.mediaSourceRepos = mediaSourceRepos
        self.settings = settings
        self.novelRepos = novelRepos
        self.mangaRepos = mangaRepos
    }

    public var isEmpty: Bool {
        stremioAddons.isEmpty && mediaSourceRepos.isEmpty && settings.isEmpty && novelRepos.isEmpty
            && mangaRepos.isEmpty
    }

    init(protobuf data: Data) throws {
        typealias Field = BackupFieldPlan.Extras
        formatVersion = 0
        appID = ""
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case Field.formatVersion: formatVersion = value.int
            case Field.appID: appID = value.string
            case Field.stremioAddons: try stremioAddons.append(BackupStremioAddon(protobuf: value.data))
            case Field.mediaSourceRepos: try mediaSourceRepos.append(BackupMediaSourceRepo(protobuf: value.data))
            case Field.settings: try settings.append(BackupSetting(protobuf: value.data))
            case Field.novelRepos: try novelRepos.append(BackupNovelSourceRepo(protobuf: value.data))
            case Field.mangaRepos: try mangaRepos.append(BackupMangaSourceRepo(protobuf: value.data))
            default: break
            }
        }
    }

    func protobuf() -> Data {
        typealias Field = BackupFieldPlan.Extras
        var writer = Protobuf.Writer()
        writer.int(Field.formatVersion, formatVersion, always: true)
        writer.string(Field.appID, appID)
        for addon in stremioAddons {
            writer.bytes(Field.stremioAddons, addon.protobuf())
        }
        for repo in mediaSourceRepos {
            writer.bytes(Field.mediaSourceRepos, repo.protobuf())
        }
        for setting in settings {
            writer.bytes(Field.settings, setting.protobuf())
        }
        for repo in novelRepos {
            writer.bytes(Field.novelRepos, repo.protobuf())
        }
        for repo in mangaRepos {
            writer.bytes(Field.mangaRepos, repo.protobuf())
        }
        return writer.data
    }
}

/// A Stremio add-on (`stremio_addon`). `enabled` is always written, so a reader that defaults
/// it either way gets the same answer.
public struct BackupStremioAddon: Equatable, Sendable {
    public var transportURL: String
    public var manifestJSON = ""
    public var position = 0
    public var enabled = true
    public var addedAt: Int64 = 0

    public init(
        transportURL: String,
        manifestJSON: String = "",
        position: Int = 0,
        enabled: Bool = true,
        addedAt: Int64 = 0
    ) {
        self.transportURL = transportURL
        self.manifestJSON = manifestJSON
        self.position = position
        self.enabled = enabled
        self.addedAt = addedAt
    }

    init(protobuf data: Data) throws {
        typealias Field = BackupFieldPlan.StremioAddon
        transportURL = ""
        enabled = false
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case Field.transportURL: transportURL = value.string
            case Field.manifestJSON: manifestJSON = value.string
            case Field.position: position = value.int
            case Field.enabled: enabled = value.bool
            case Field.addedAt: addedAt = value.int64
            default: break
            }
        }
    }

    func protobuf() -> Data {
        typealias Field = BackupFieldPlan.StremioAddon
        var writer = Protobuf.Writer()
        writer.string(Field.transportURL, transportURL, always: true)
        writer.string(Field.manifestJSON, manifestJSON)
        writer.int(Field.position, position)
        writer.bool(Field.enabled, enabled, always: true)
        writer.int(Field.addedAt, addedAt)
        return writer.data
    }
}

/// A media source repo (`media_source_repo`). `kind` is `shiori` (our signed `kind:"media"`
/// index) or `zangetsu` (a Zangetsu `{sources:[…]}` repo, trust on first use).
public struct BackupMediaSourceRepo: Equatable, Sendable {
    public var url: String
    public var name = ""
    public var kind = "shiori"
    public var signingKey: String?

    public init(url: String, name: String = "", kind: String = "shiori", signingKey: String? = nil) {
        self.url = url
        self.name = name
        self.kind = kind
        self.signingKey = signingKey
    }

    init(protobuf data: Data) throws {
        typealias Field = BackupFieldPlan.MediaSourceRepo
        url = ""
        kind = ""
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case Field.url: url = value.string
            case Field.name: name = value.string
            case Field.kind: kind = value.string
            case Field.signingKey: signingKey = value.string
            default: break
            }
        }
    }

    func protobuf() -> Data {
        typealias Field = BackupFieldPlan.MediaSourceRepo
        var writer = Protobuf.Writer()
        writer.string(Field.url, url, always: true)
        writer.string(Field.name, name)
        writer.string(Field.kind, kind)
        writer.string(Field.signingKey, signingKey)
        return writer.data
    }
}

/// One setting: a key and exactly one value. The value field is always written, even when it
/// is false, 0 or empty, since its field number is what says the type.
public struct BackupSetting: Equatable, Sendable {
    public enum Value: Equatable, Sendable {
        case bool(Bool)
        case int(Int64)
        case double(Double)
        case string(String)
        case strings([String])
    }

    public var key: String
    public var value: Value

    public init(key: String, value: Value) {
        self.key = key
        self.value = value
    }

    init(protobuf data: Data) throws {
        typealias Field = BackupFieldPlan.Setting
        key = ""
        value = .strings([])
        var strings: [String] = []
        var reader = Protobuf.Reader(data)
        for (field, item) in try reader.fields() {
            switch field {
            case Field.key: key = item.string
            case Field.bool: value = .bool(item.bool)
            case Field.int: value = .int(item.sint64)
            case Field.double: value = .double(item.double)
            case Field.string: value = .string(item.string)
            case Field.strings:
                strings.append(item.string)
                value = .strings(strings)
            default: break
            }
        }
    }

    func protobuf() -> Data {
        typealias Field = BackupFieldPlan.Setting
        var writer = Protobuf.Writer()
        writer.string(Field.key, key, always: true)
        switch value {
        case let .bool(flag): writer.bool(Field.bool, flag, always: true)
        case let .int(number): writer.sint64(Field.int, number, always: true)
        case let .double(number): writer.double(Field.double, number, always: true)
        case let .string(text): writer.string(Field.string, text, always: true)
        case let .strings(texts):
            // An empty list can't be told apart from "no value"; it decodes as `.strings([])`.
            for text in texts {
                writer.string(Field.strings, text, always: true)
            }
        }
        return writer.data
    }
}
