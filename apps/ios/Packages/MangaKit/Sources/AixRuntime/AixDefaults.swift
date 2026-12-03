import Foundation

/// A source's stored settings as the `defaults` imports see them. Values live in the same
/// `UserDefaults` keys as every other source's preferences (`source_<id>_<key>`), so the app's
/// settings form and the source read and write the same values.
///
/// `UserDefaults` does not remember whether a number was an integer or a float, and the form
/// stores choices as strings, so each read is converted to the type the source declared for
/// that key in its settings.
public final class AixDefaults: @unchecked Sendable {
    // UserDefaults is thread-safe; the other properties are immutable.

    /// Raw values of the `kind` argument of `defaults.set`.
    enum Kind: UInt8, Sendable {
        case data = 0, bool, int, float, string, stringArray, null
    }

    enum Value: Hashable, Sendable {
        /// Already postcard-encoded by the source (`defaults_set_data`).
        case data([UInt8])
        case bool(Bool)
        case int(Int32)
        case float(Float)
        case string(String)
        case stringArray([String])

        /// The postcard encoding `defaults_get` hands to the source.
        var encoded: [UInt8] {
            PostcardWriter.encode { writer in
                switch self {
                case let .data(bytes): writer.append(raw: bytes)
                case let .bool(value): writer.bool(value)
                case let .int(value): writer.int(Int64(value))
                case let .float(value): writer.f32(value)
                case let .string(value): writer.string(value)
                case let .stringArray(values): writer.strings(values)
                }
            }
        }

        /// Decodes what `defaults.set` received.
        init?(kind: Kind, encoded: [UInt8]) {
            var reader = PostcardReader(encoded)
            do {
                switch kind {
                case .data: self = .data(encoded)
                case .bool: self = try .bool(reader.bool())
                case .int: self = try .int(reader.int32())
                case .float: self = try .float(reader.f32())
                case .string: self = try .string(reader.string())
                case .stringArray: self = try .stringArray(reader.strings())
                case .null: return nil
                }
            } catch {
                return nil
            }
        }
    }

    private let store: UserDefaults
    private let prefix: String
    private let kinds: [String: Kind]
    private let fallbacks: [String: Value]

    /// - Parameters:
    ///   - kinds: the type of each declared setting.
    ///   - fallbacks: what a setting reads as before anything is stored.
    init(defaults: UserDefaults, sourceID: Int64, kinds: [String: Kind], fallbacks: [String: Value]) {
        store = defaults
        prefix = "source_\(sourceID)_"
        self.kinds = kinds
        self.fallbacks = fallbacks
    }

    func get(_ key: String) -> Value? {
        guard let object = store.object(forKey: prefix + key) else { return fallbacks[key] }
        return Self.convert(object, to: kinds[key]) ?? fallbacks[key]
    }

    func set(_ key: String, _ value: Value?) {
        let storageKey = prefix + key
        switch value {
        case nil: store.removeObject(forKey: storageKey)
        case let .data(bytes): store.set(Data(bytes), forKey: storageKey)
        case let .bool(flag): store.set(flag, forKey: storageKey)
        case let .int(number): store.set(Int(number), forKey: storageKey)
        case let .float(number): store.set(Double(number), forKey: storageKey)
        case let .string(text): store.set(text, forKey: storageKey)
        case let .stringArray(texts): store.set(texts, forKey: storageKey)
        }
    }

    // MARK: Conversion

    private static func convert(_ object: Any, to kind: Kind?) -> Value? {
        guard let kind else { return infer(object) }
        switch kind {
        case .data: return (object as? Data).map { .data(Array($0)) }
        case .bool: return bool(object).map { .bool($0) }
        case .int: return double(object).map { .int(Int32(clamping: Int($0))) }
        case .float: return double(object).map { .float(Float($0)) }
        case .string: return string(object).map { .string($0) }
        case .stringArray: return ((object as? [String]) ?? (object as? String).map { [$0] }).map { .stringArray($0) }
        case .null: return nil
        }
    }

    private static func infer(_ object: Any) -> Value? {
        switch object {
        case let data as Data: return .data(Array(data))
        case let strings as [String]: return .stringArray(strings)
        case let text as String: return .string(text)
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            return CFNumberIsFloatType(number) ? .float(number.floatValue) : .int(number.int32Value)
        default: return nil
        }
    }

    private static func bool(_ object: Any) -> Bool? {
        switch object {
        case let number as NSNumber: number.boolValue
        case let text as String: ["true", "1", "yes"].contains(text.lowercased())
        default: nil
        }
    }

    private static func double(_ object: Any) -> Double? {
        switch object {
        case let number as NSNumber: number.doubleValue
        case let text as String: Double(text)
        default: nil
        }
    }

    private static func string(_ object: Any) -> String? {
        switch object {
        case let text as String: text
        case let number as NSNumber: number.stringValue
        default: nil
        }
    }
}
