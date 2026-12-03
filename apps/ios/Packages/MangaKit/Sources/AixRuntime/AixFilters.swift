import Foundation
import MangaCore

/// One filter a source declares, in `filters.json` or from `get_filters`.
struct AixFilter: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case text(placeholder: String?)
        case sort(canAscend: Bool, options: [String], defaultIndex: Int?, defaultAscending: Bool)
        case check(name: String?, canExclude: Bool, defaultValue: Bool?)
        case select(options: [String], ids: [String]?, defaultValue: String?)
        case multiSelect(
            canExclude: Bool,
            options: [String],
            ids: [String]?,
            included: [String],
            excluded: [String]
        )
        case note(String)
        case range(min: Float?, max: Float?, decimal: Bool)
    }

    let id: String
    let title: String?
    let kind: Kind

    /// What the filter sheet shows as its name.
    var displayName: String {
        title ?? id
    }
}

// MARK: - Decoding

extension AixFilter: Decodable {
    private enum Keys: String, CodingKey {
        case id, title, type, placeholder, canAscend, options, name, canExclude, ids, text, min, max, decimal
        case defaultValue = "default"
        case defaultIncluded, defaultExcluded
    }

    private struct SortDefault: Decodable {
        let index: Int?
        let ascending: Bool?
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        let type = try values.decode(String.self, forKey: .type)
        let title = try values.decodeIfPresent(String.self, forKey: .title)
        // "If not provided, it defaults to the title, and then the filter type."
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? title ?? type
        // Some lists label a filter with `name` instead of `title`; it is only a check box's label
        // by the schema, but it reads better than the type.
        self.title = try title ?? (type == "check" ? nil : values.decodeIfPresent(String.self, forKey: .name))
        let options = try values.decodeIfPresent([String].self, forKey: .options) ?? []
        let ids = try values.decodeIfPresent([String].self, forKey: .ids)
        let canExclude = try values.decodeIfPresent(Bool.self, forKey: .canExclude) ?? false
        switch type {
        case "text":
            kind = try .text(placeholder: values.decodeIfPresent(String.self, forKey: .placeholder))
        case "sort":
            let sortDefault = try values.decodeIfPresent(SortDefault.self, forKey: .defaultValue)
            kind = try .sort(
                canAscend: values.decodeIfPresent(Bool.self, forKey: .canAscend) ?? true,
                options: options,
                defaultIndex: sortDefault?.index,
                defaultAscending: sortDefault?.ascending ?? false
            )
        case "check":
            kind = try .check(
                name: values.decodeIfPresent(String.self, forKey: .name),
                canExclude: canExclude,
                defaultValue: values.decodeIfPresent(Bool.self, forKey: .defaultValue)
            )
        case "select":
            kind = try .select(
                options: options,
                ids: ids,
                defaultValue: values.decodeIfPresent(String.self, forKey: .defaultValue)
            )
        case "multi-select":
            kind = try .multiSelect(
                canExclude: canExclude,
                options: options,
                ids: ids,
                included: values.decodeIfPresent([String].self, forKey: .defaultIncluded) ?? [],
                excluded: values.decodeIfPresent([String].self, forKey: .defaultExcluded) ?? []
            )
        case "note":
            kind = try .note(values.decodeIfPresent(String.self, forKey: .text) ?? "")
        case "range":
            kind = try .range(
                min: values.decodeIfPresent(Float.self, forKey: .min),
                max: values.decodeIfPresent(Float.self, forKey: .max),
                decimal: values.decodeIfPresent(Bool.self, forKey: .decimal) ?? false
            )
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: values, debugDescription: "Unknown \(type)")
        }
    }

    /// A filter from `get_filters`, which serialises the same fields as `filters.json`, in order.
    init(from reader: inout PostcardReader) throws {
        let id = try reader.optionalString()
        title = try reader.optionalString()
        _ = try reader.optionalBool()
        let type = try reader.string()
        self.id = id ?? title ?? type
        kind = try Self.kind(type, from: &reader)
    }

    private static func kind(_ type: String, from reader: inout PostcardReader) throws -> Kind {
        switch type {
        case "text":
            return try .text(placeholder: reader.optionalString())
        case "sort":
            let canAscend = try reader.optionalBool() ?? true
            let options = try reader.strings()
            let sortDefault = try reader.optional { try ($0.int32(), $0.bool()) }
            return .sort(
                canAscend: canAscend,
                options: options,
                defaultIndex: sortDefault.map { Int($0.0) },
                defaultAscending: sortDefault?.1 ?? false
            )
        case "check":
            return try .check(
                name: reader.optionalString(),
                canExclude: reader.optionalBool() ?? false,
                defaultValue: reader.optionalBool()
            )
        case "select":
            _ = try reader.optionalBool()
            _ = try reader.optionalBool()
            return try .select(
                options: reader.strings(),
                ids: reader.optionalStrings(),
                defaultValue: reader.optionalString()
            )
        case "multi-select":
            _ = try reader.optionalBool()
            let canExclude = try reader.optionalBool() ?? false
            _ = try reader.optionalBool()
            return try .multiSelect(
                canExclude: canExclude,
                options: reader.strings(),
                ids: reader.optionalStrings(),
                included: reader.optionalStrings() ?? [],
                excluded: reader.optionalStrings() ?? []
            )
        case "note":
            return try .note(reader.string())
        case "range":
            return try .range(
                min: reader.optional { try $0.f32() },
                max: reader.optional { try $0.f32() },
                decimal: reader.optionalBool() ?? false
            )
        default:
            throw PostcardReader.Failure(description: "Unknown filter type \(type)")
        }
    }
}

// MARK: - Mapping to the app's filters

extension AixFilter {
    /// The app's filter for this one, in its default state. Positions match, so
    /// `values(for:)` can pair them up again.
    var appFilter: Filter {
        let name = displayName
        switch kind {
        case .text:
            return .text(name: name)
        case let .sort(_, options, defaultIndex, ascending):
            return .sort(
                name: name,
                options: options,
                selection: defaultIndex.map { Filter.SortSelection(index: $0, ascending: ascending) }
            )
        case let .check(checkName, canExclude, defaultValue):
            let label = checkName ?? name
            return canExclude
                ? .triState(name: label, state: defaultValue.map { $0 ? .include : .exclude } ?? .ignore)
                : .checkBox(name: label, state: defaultValue ?? false)
        case let .select(options, ids, defaultValue):
            return .select(name: name, options: options, state: Self.index(of: defaultValue, options, ids) ?? 0)
        case let .multiSelect(canExclude, options, ids, included, excluded):
            let values = ids ?? options
            let children: [Filter] = zip(options, values).map { option, value in
                if canExclude {
                    let state: Filter.TriState = included.contains(value) ? .include
                        : excluded.contains(value) ? .exclude : .ignore
                    return .triState(name: option, state: state)
                }
                return .checkBox(name: option, state: included.contains(value))
            }
            return .group(name: name, filters: children)
        case let .note(text):
            return .header(text)
        case .range:
            return .group(name: name, filters: [.text(name: "From"), .text(name: "To")])
        }
    }

    private static func index(of value: String?, _ options: [String], _ ids: [String]?) -> Int? {
        guard let value else { return nil }
        return (ids ?? options).firstIndex(of: value) ?? options.firstIndex(of: value)
    }

    /// What to send for `filter` (this filter's counterpart), or nil when it is in its default
    /// state, which sources treat as "not set".
    func value(for filter: Filter) -> AixFilterValue? {
        switch (kind, filter) {
        case let (.text, .text(_, state)):
            return state.isEmpty ? nil : .text(id: id, value: state)
        case let (.sort, .sort(_, _, selection?)):
            return .sort(id: id, index: Int32(selection.index), ascending: selection.ascending)
        case let (.check, .checkBox(_, state)):
            return state ? .check(id: id, value: 1) : nil
        case let (.check, .triState(_, state)):
            return state == .ignore ? nil : .check(id: id, value: state == .include ? 1 : 0)
        case let (.select(options, ids, defaultValue), .select(_, _, state)):
            guard options.indices.contains(state),
                  state != Self.index(of: defaultValue, options, ids) ?? 0 else { return nil }
            return .select(id: id, value: (ids ?? options)[state])
        case let (.multiSelect(_, options, ids, _, _), .group(_, children)):
            return multiSelectValue(values: ids ?? options, children: children)
        case let (.range, .group(_, children)):
            let bounds = children.map { child -> Float? in
                if case let .text(_, text) = child {
                    return Float(text)
                }
                return nil
            }
            let from = bounds.first.flatMap(\.self)
            let to = bounds.count > 1 ? bounds[1] : nil
            return from == nil && to == nil ? nil : .range(id: id, from: from, to: to)
        default:
            return nil
        }
    }

    private func multiSelectValue(values: [String], children: [Filter]) -> AixFilterValue? {
        var included: [String] = []
        var excluded: [String] = []
        for (value, child) in zip(values, children) {
            switch child {
            case .checkBox(_, true), .triState(_, .include): included.append(value)
            case .triState(_, .exclude): excluded.append(value)
            default: break
            }
        }
        guard !included.isEmpty || !excluded.isEmpty else { return nil }
        return .multiSelect(id: id, included: included, excluded: excluded)
    }
}

extension [AixFilter] {
    /// The values to send for the app's `filters`, matched by position.
    func values(for filters: [Filter]) -> [AixFilterValue] {
        zip(self, filters).compactMap { definition, filter in definition.value(for: filter) }
    }
}
