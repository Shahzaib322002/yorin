import Foundation

/// One filter a plugin declares in `describe().filters` (LNReader filter types), ready for a filter sheet.
public struct NovelFilterDefinition: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable {
        /// `Picker`: one of the options, the value is a string.
        case picker
        /// `Switch`: the value is a bool.
        case toggle
        /// `Checkbox`: any of the options, the value is an array of strings.
        case checkbox
        /// `XCheckbox`: each option included or excluded, the value is `{include: [], exclude: []}`.
        case excludable
        /// `Text`: the value is a string.
        case text
    }

    public var key: String
    public var label: String
    public var kind: Kind
    /// The `type` string the plugin expects back.
    public var typeName: String
    public var options: [NovelFilterOption]
    public var defaultValue: NovelJSON

    public var id: String {
        key
    }
}

public enum NovelFilters {
    /// The definitions in key order; filter types the app cannot show (`MultiText` and unknown ones) are left out.
    public static func definitions(from filters: NovelJSON) -> [NovelFilterDefinition] {
        guard case let .object(object) = filters else { return [] }
        return object.keys.sorted().compactMap { key in
            guard let entry = object[key], let typeName = entry["type"]?.string else { return nil }
            let kind: NovelFilterDefinition.Kind
            switch typeName {
            case "Picker": kind = .picker
            case "Switch": kind = .toggle
            case "Checkbox": kind = .checkbox
            case "XCheckbox": kind = .excludable
            case "Text": kind = .text
            default: return nil
            }
            var options: [NovelFilterOption] = []
            if case let .array(list)? = entry["options"] {
                options = list.compactMap { option in
                    guard let value = option["value"]?.string else { return nil }
                    return NovelFilterOption(label: option["label"]?.string ?? value, value: value)
                }
            }
            return NovelFilterDefinition(
                key: key,
                label: entry["label"]?.string ?? key,
                kind: kind,
                typeName: typeName,
                options: options,
                defaultValue: entry["value"] ?? defaultValue(for: kind)
            )
        }
    }

    static func defaultValue(for kind: NovelFilterDefinition.Kind) -> NovelJSON {
        switch kind {
        case .picker, .text: .string("")
        case .toggle: .bool(false)
        case .checkbox: .array([])
        case .excludable: .object(["include": .array([]), "exclude": .array([])])
        }
    }

    /// The values to send: only the ones that differ from the defaults (the plugin fills in the rest).
    public static func changed(
        _ values: [String: NovelJSON],
        definitions: [NovelFilterDefinition]
    ) -> [String: NovelFilterValue] {
        var result: [String: NovelFilterValue] = [:]
        for definition in definitions {
            guard let value = values[definition.key], value != definition.defaultValue else { continue }
            if definition.kind == .text, value == .string("") {
                continue
            }
            result[definition.key] = NovelFilterValue(type: definition.typeName, value: value)
        }
        return result
    }
}
