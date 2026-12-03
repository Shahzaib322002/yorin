import Foundation

/// Any JSON value. Media sources may return fields the app does not know yet (a source's
/// `subtitleSkewSeconds`, say); models keep them in `extra` as `JSONValue`s.
public enum JSONValue: Sendable, Hashable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else if let number = try? container.decode(Double.self) {
            self = .number(number)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else if let array = try? container.decode([JSONValue].self) {
            self = .array(array)
        } else {
            self = try .object(container.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }

    /// Parses JSON text (any top-level value).
    public static func parse(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    /// Compact JSON text.
    public var jsonString: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self) else { return "null" }
        return String(bytes: data, encoding: .utf8) ?? "null"
    }

    // MARK: Accessors

    public subscript(key: String) -> JSONValue? {
        if case let .object(object) = self {
            return object[key]
        }
        return nil
    }

    public subscript(index: Int) -> JSONValue? {
        if case let .array(array) = self, array.indices.contains(index) {
            return array[index]
        }
        return nil
    }

    /// A string, or a number written as one (`12`, not `12.0`). Nil for anything else.
    public var string: String? {
        switch self {
        case let .string(value): value
        case let .number(value): Self.format(value)
        default: nil
        }
    }

    /// A non-empty `string`.
    public var nonEmptyString: String? {
        string.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func format(_ number: Double) -> String {
        if number.rounded() == number, abs(number) < 1e15 {
            return String(Int64(number))
        }
        return String(number)
    }

    public var double: Double? {
        switch self {
        case let .number(value): value
        case let .string(value): Double(value.trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }

    public var int: Int? {
        double.flatMap { $0.isFinite ? Int($0) : nil }
    }

    public var bool: Bool? {
        switch self {
        case let .bool(value): value
        case let .number(value): value != 0
        case let .string(value): ["true", "1", "yes"].contains(value.lowercased())
        default: nil
        }
    }

    public var array: [JSONValue]? {
        if case let .array(value) = self {
            return value
        }
        return nil
    }

    public var object: [String: JSONValue]? {
        if case let .object(value) = self {
            return value
        }
        return nil
    }

    public var isNull: Bool {
        self == .null
    }

    /// Strings of an array, skipping anything that is not one.
    public var strings: [String] {
        array?.compactMap(\.string) ?? []
    }

    /// The value at a dotted path (`episodes.0.url`), as the extension repo's tests.json paths.
    public func value(atPath path: String) -> JSONValue? {
        guard !path.isEmpty else { return self }
        var current: JSONValue? = self
        for part in path.split(separator: ".").map(String.init) {
            if let index = Int(part), case .array = current {
                current = current?[index]
            } else if part == "length", let array = current?.array {
                current = .number(Double(array.count))
            } else {
                current = current?[part]
            }
        }
        return current
    }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral {
    public init(stringLiteral value: String) {
        self = .string(value)
    }

    public init(booleanLiteral value: Bool) {
        self = .bool(value)
    }

    public init(integerLiteral value: Int) {
        self = .number(Double(value))
    }
}

extension [String: JSONValue] {
    /// The object without `keys`: what a model keeps as `extra`.
    func removing(_ keys: Set<String>) -> [String: JSONValue] {
        filter { !keys.contains($0.key) }
    }
}
