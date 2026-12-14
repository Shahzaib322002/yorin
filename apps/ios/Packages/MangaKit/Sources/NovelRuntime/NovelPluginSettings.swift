import Foundation

/// One setting a plugin declares in `describe().pluginSettings` (LNReader `PluginSettings`), ready for a form.
public struct NovelSettingDefinition: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable {
        /// `Text` (and every type the app does not know): the value is a string.
        case text
        /// `Switch`: the value is a bool.
        case toggle
        /// `Select`: one of the options, the value is a string.
        case select
        /// `CheckboxGroup`: any of the options, the value is an array of strings.
        case checkboxGroup
    }

    public var key: String
    public var label: String
    public var kind: Kind
    public var options: [NovelFilterOption]
    /// The declared `value`: what the plugin reads while nothing is saved.
    public var defaultValue: NovelJSON

    public var id: String {
        key
    }
}

public enum NovelPluginSettings {
    /// The declared settings in key order. An empty list means the plugin has no settings screen.
    public static func definitions(from pluginSettings: NovelJSON) -> [NovelSettingDefinition] {
        guard case let .object(object) = pluginSettings else { return [] }
        return object.keys.sorted().compactMap { key in
            guard let entry = object[key], case .object = entry else { return nil }
            let kind: NovelSettingDefinition.Kind = switch entry["type"]?.string {
            case "Switch": .toggle
            case "Select": .select
            case "CheckboxGroup": .checkboxGroup
            default: .text
            }
            var options: [NovelFilterOption] = []
            if case let .array(list)? = entry["options"] {
                options = list.compactMap { option in
                    guard let value = option["value"]?.string else { return nil }
                    return NovelFilterOption(label: option["label"]?.string ?? value, value: value)
                }
            }
            return NovelSettingDefinition(
                key: key,
                label: entry["label"]?.string ?? key,
                kind: kind,
                options: options,
                defaultValue: entry["value"] ?? fallback(for: kind)
            )
        }
    }

    static func fallback(for kind: NovelSettingDefinition.Kind) -> NovelJSON {
        switch kind {
        case .text, .select: .string("")
        case .toggle: .bool(false)
        case .checkboxGroup: .array([])
        }
    }
}

/// Reads and writes one plugin's saved setting values in its own storage (per plugin id, so two plugins may use the
/// same key). A value is saved as the JSON text `{"created": <ISO date>, "value": v}`; no entry means the default.
public struct NovelPluginSettingsStore: Sendable {
    public let pluginID: String
    private let storage: any NovelPluginStorage

    public init(pluginID: String, storage: any NovelPluginStorage) {
        self.pluginID = pluginID
        self.storage = storage
    }

    /// The saved value, or nil when nothing (or something unreadable) is saved.
    public func saved(_ key: String) -> NovelJSON? {
        guard let text = storage.get(key, plugin: pluginID),
              let envelope = try? JSONDecoder().decode(NovelJSON.self, from: Data(text.utf8)),
              case .object = envelope else { return nil }
        return envelope["value"]
    }

    /// The saved value, or the declared default.
    public func value(for definition: NovelSettingDefinition) -> NovelJSON {
        saved(definition.key) ?? definition.defaultValue
    }

    public func save(_ value: NovelJSON, for key: String, now: Date = Date()) {
        let envelope = NovelJSON.object(["created": .string(Self.iso(now)), "value": value])
        guard let data = try? JSONEncoder().encode(envelope) else { return }
        storage.set(key, json: String(bytes: data, encoding: .utf8) ?? "", plugin: pluginID)
    }

    /// Deletes the saved values of these settings; the plugin reads its declared defaults again.
    public func reset(_ definitions: [NovelSettingDefinition]) {
        for definition in definitions {
            storage.set(definition.key, json: "", plugin: pluginID)
        }
    }

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}
