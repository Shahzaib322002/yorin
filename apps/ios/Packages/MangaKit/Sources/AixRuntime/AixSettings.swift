import Foundation
import MangaCore

/// One setting a source declares, in `settings.json` or from `get_settings`. Groups and pages are
/// flattened: the app shows one form per source.
struct AixSetting: Hashable, Sendable, Codable {
    enum Kind: Hashable, Sendable, Codable {
        case select(values: [String], titles: [String]?, defaultValue: String?)
        case multiSelect(values: [String], titles: [String]?, defaultValue: [String]?)
        case toggle(subtitle: String?, defaultValue: Bool)
        case stepper(minimum: Double, maximum: Double, step: Double?, defaultValue: Double?)
        case segment(options: [String], defaultValue: Int?)
        case text(placeholder: String?, secure: Bool, defaultValue: String?)
        case editableList(defaultValue: [String]?)
        /// Buttons, links and logins: shown as unsupported, never stored.
        case unsupported(type: String)
    }

    let key: String
    let title: String
    let kind: Kind

    /// The type of value the source reads back with `defaults_get`.
    var valueKind: AixDefaults.Kind? {
        switch kind {
        case .select, .text: .string
        case .multiSelect, .editableList: .stringArray
        case .toggle: .bool
        case .stepper: .float
        case .segment: .int
        case .unsupported: nil
        }
    }

    /// The default as `defaults_get` returns it before the user changes anything.
    var defaultValue: AixDefaults.Value? {
        switch kind {
        case let .select(_, _, value): value.map { .string($0) }
        case let .multiSelect(_, _, value): value.map { .stringArray($0) }
        case let .toggle(_, value): .bool(value)
        case let .stepper(_, _, _, value): value.map { .float(Float($0)) }
        case let .segment(_, value): value.map { .int(Int32($0)) }
        case let .text(_, _, value): value.map { .string($0) }
        case let .editableList(value): value.map { .stringArray($0) }
        case .unsupported: nil
        }
    }
}

// MARK: - settings.json

/// A node of `settings.json`: a setting, or a group or page holding more.
private struct SettingNode: Decodable {
    let type: String
    let key: String?
    let title: String?
    let items: [SettingNode]?
    let values: [String]?
    let titles: [String]?
    let options: [String]?
    let subtitle: String?
    let placeholder: String?
    let secure: Bool?
    let minimumValue: Double?
    let maximumValue: Double?
    let stepValue: Double?
    let defaultValue: DefaultValue?

    enum DefaultValue: Decodable {
        case bool(Bool), number(Double), string(String), strings([String])

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Double.self) {
                self = .number(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else {
                self = try .strings(container.decode([String].self))
            }
        }

        var bool: Bool? {
            if case let .bool(value) = self {
                value
            } else {
                nil
            }
        }

        var number: Double? {
            if case let .number(value) = self {
                value
            } else {
                nil
            }
        }

        var string: String? {
            if case let .string(value) = self {
                value
            } else {
                nil
            }
        }

        var strings: [String]? {
            if case let .strings(value) = self {
                value
            } else {
                nil
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type, key, title, items, values, titles, options, subtitle, placeholder, secure
        case minimumValue, maximumValue, stepValue
        case defaultValue = "default"
    }

    var settings: [AixSetting] {
        if let items, type == "group" || type == "page" {
            return items.flatMap(\.settings)
        }
        guard let key else { return [] }
        return [AixSetting(key: key, title: title ?? key, kind: kind)]
    }

    private var kind: AixSetting.Kind {
        switch type {
        case "select", "picker":
            .select(values: values ?? [], titles: titles, defaultValue: defaultValue?.string)
        case "multi-select":
            .multiSelect(values: values ?? [], titles: titles, defaultValue: defaultValue?.strings)
        case "switch":
            .toggle(subtitle: subtitle, defaultValue: defaultValue?.bool ?? false)
        case "stepper":
            .stepper(
                minimum: minimumValue ?? 1,
                maximum: maximumValue ?? 10,
                step: stepValue,
                defaultValue: defaultValue?.number
            )
        case "segment":
            .segment(options: options ?? [], defaultValue: defaultValue?.number.map { Int($0) })
        case "text":
            .text(placeholder: placeholder, secure: secure ?? false, defaultValue: defaultValue?.string)
        case "editable-list":
            .editableList(defaultValue: defaultValue?.strings)
        default:
            .unsupported(type: type)
        }
    }
}

extension AixSetting {
    /// The settings in a `settings.json`, flattened.
    static func decode(json data: Data) throws -> [AixSetting] {
        try JSONDecoder().decode([SettingNode].self, from: data).flatMap(\.settings)
    }
}

// MARK: - Mapping to the app's preferences

extension AixSetting {
    /// The app's preference for this setting, or nil when the form cannot show it.
    var preference: SourcePreference? {
        switch kind {
        case let .select(values, titles, defaultValue):
            .list(key: key, title: title, entries: Self.entries(values, titles), defaultValue: defaultValue ?? "")
        case let .multiSelect(values, titles, defaultValue):
            .multiSelect(
                key: key,
                title: title,
                entries: Self.entries(values, titles),
                defaultValue: Set(defaultValue ?? [])
            )
        case let .toggle(subtitle, defaultValue):
            .toggle(key: key, title: title, summary: subtitle ?? "", defaultValue: defaultValue)
        case let .segment(options, defaultValue):
            .list(
                key: key,
                title: title,
                entries: options.enumerated().map { .init($0.element, value: String($0.offset)) },
                defaultValue: String(defaultValue ?? 0)
            )
        case let .stepper(minimum, maximum, step, defaultValue):
            .list(
                key: key,
                title: title,
                entries: Self.steps(minimum, maximum, step).map { .init(Self.format($0), value: Self.format($0)) },
                defaultValue: Self.format(defaultValue ?? minimum)
            )
        case let .text(placeholder, _, defaultValue):
            .text(key: key, title: title, summary: placeholder ?? "", defaultValue: defaultValue ?? "")
        case .editableList, .unsupported:
            nil
        }
    }

    private static func entries(_ values: [String], _ titles: [String]?) -> [SourcePreference.Entry] {
        values.enumerated().map { index, value in
            .init(titles.flatMap { $0.indices.contains(index) ? $0[index] : nil } ?? value, value: value)
        }
    }

    private static func steps(_ minimum: Double, _ maximum: Double, _ step: Double?) -> [Double] {
        let step = max(step ?? 1, 0.0001)
        let count = min(Int(((maximum - minimum) / step).rounded(.down)), 200)
        return (0 ... max(count, 0)).map { minimum + Double($0) * step }
    }

    private static func format(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }
}
