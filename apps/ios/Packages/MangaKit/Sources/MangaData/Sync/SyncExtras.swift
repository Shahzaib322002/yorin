import Foundation

// What a device syncs besides its database: app settings and custom covers. They live outside
// the database (settings in UserDefaults, covers as files), so they have no triggers; instead a
// ledger remembers each value with when this device last saw it change.

/// A setting's value. Tagged in JSON (`{"i": 2}`), because a plain number cannot tell an
/// integer from a decimal; a tag a build doesn't know makes just that entry unreadable.
public enum SyncSettingValue: SyncValue {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case strings([String])

    enum CodingKeys: String, CodingKey {
        case bool = "b", int = "i", double = "d", string = "s", strings = "a"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try container.decodeIfPresent(Bool.self, forKey: .bool) {
            self = .bool(value)
        } else if let value = try container.decodeIfPresent(Int.self, forKey: .int) {
            self = .int(value)
        } else if let value = try container.decodeIfPresent(Double.self, forKey: .double) {
            self = .double(value)
        } else if let value = try container.decodeIfPresent(String.self, forKey: .string) {
            self = .string(value)
        } else if let value = try container.decodeIfPresent([String].self, forKey: .strings) {
            self = .strings(value)
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown value"))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .bool(value): try container.encode(value, forKey: .bool)
        case let .int(value): try container.encode(value, forKey: .int)
        case let .double(value): try container.encode(value, forKey: .double)
        case let .string(value): try container.encode(value, forKey: .string)
        case let .strings(value): try container.encode(value, forKey: .strings)
        }
    }
}

/// Settings by key, and custom covers by manga key (`source \n url`): a cover is the name of a
/// small JPEG in the sync folder (`covers/<name>.jpg`), nil once it was reset.
public struct SyncExtras: Hashable, Sendable {
    public var settings: [String: Stamped<SyncSettingValue>]
    public var covers: [String: Stamped<String?>]

    public init(settings: [String: Stamped<SyncSettingValue>] = [:], covers: [String: Stamped<String?>] = [:]) {
        self.settings = settings
        self.covers = covers
    }

    public var isEmpty: Bool {
        settings.isEmpty && covers.isEmpty
    }

    /// Per key, the latest change wins; the same result in any order.
    public static func merge(_ all: [SyncExtras]) -> SyncExtras {
        var result = SyncExtras()
        for extras in all {
            for (key, value) in extras.settings {
                result.settings[key] = result.settings[key].map { $0.merged(with: value) } ?? value
            }
            for (key, value) in extras.covers {
                result.covers[key] = result.covers[key].map { $0.merged(with: value) } ?? value
            }
        }
        return result
    }

    /// The manga key covers are stored under.
    public static func coverKey(source: Int64, url: String) -> String {
        SyncMangaKey(source: source, url: url).stored
    }

    /// A manga key back as source and URL.
    public static func mangaKey(_ key: String) -> SyncMangaKey? {
        guard let split = key.firstIndex(of: "\n"), let source = Int64(key[..<split]) else { return nil }
        return SyncMangaKey(source: source, url: String(key[key.index(after: split)...]))
    }
}

extension SyncExtras: Codable {
    enum CodingKeys: String, CodingKey {
        case settings = "st", covers = "cv"
    }

    /// Entries this build cannot read (a value type added later) are skipped, not fatal.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        settings = try (container.decodeIfPresent([String: Lenient<Stamped<SyncSettingValue>>].self, forKey: .settings)
            ?? [:]).compactMapValues(\.value)
        covers = try (container.decodeIfPresent([String: Lenient<Stamped<String?>>].self, forKey: .covers) ?? [:])
            .compactMapValues(\.value)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if !settings.isEmpty {
            try container.encode(settings, forKey: .settings)
        }
        if !covers.isEmpty {
            try container.encode(covers, forKey: .covers)
        }
    }
}

/// A value decoded if possible, nil otherwise.
private struct Lenient<Value: Decodable>: Decodable {
    var value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// This device's settings as last seen, each with when it changed. `note` records what changed
/// since; `adopt` takes in a merge and says what to write back.
public struct SyncSettingsLedger: Codable, Hashable, Sendable {
    public private(set) var entries: [String: Stamped<SyncSettingValue>] = [:]
    /// False until the first `note`: values from before sync was tracking carry time 0, so a
    /// real change on any device beats them.
    public private(set) var started = false

    public init() {}

    /// Records the current values. Returns whether anything changed.
    @discardableResult
    public mutating func note(_ current: [String: SyncSettingValue], now: Millis) -> Bool {
        var changed = false
        for (key, value) in current where entries[key]?.value != value {
            entries[key] = Stamped(value, at: started ? now : 0)
            changed = true
        }
        if !started {
            started = true
            changed = true
        }
        return changed
    }

    /// Takes in merged settings and returns the values to write here: those that differ from
    /// what this device has. `accepts` filters out keys or values this build does not use.
    public mutating func adopt(
        _ merged: [String: Stamped<SyncSettingValue>],
        accepts: (String, SyncSettingValue) -> Bool
    ) -> [String: SyncSettingValue] {
        var writes: [String: SyncSettingValue] = [:]
        for (key, stamped) in merged where accepts(key, stamped.value) {
            let local = entries[key]
            guard local != stamped else { continue }
            if let local, local.merged(with: stamped) == local {
                continue
            }
            if local?.value != stamped.value {
                writes[key] = stamped.value
            }
            entries[key] = stamped
        }
        return writes
    }
}
