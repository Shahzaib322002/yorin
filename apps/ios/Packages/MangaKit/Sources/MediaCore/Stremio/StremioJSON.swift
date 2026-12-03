import Foundation

/// Lenient readers over `JSONSerialization` output, shared by the Stremio parsers. Blank strings read as missing,
/// numbers may come as strings and strings as numbers, as add-ons are inconsistent.
enum StremioJSON {
    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func text(_ obj: [String: Any], _ key: String) -> String? {
        switch obj[key] {
        case let value as String:
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : value
        case let value as NSNumber where !isBool(value):
            return value.stringValue
        default:
            return nil
        }
    }

    static func bool(_ obj: [String: Any], _ key: String) -> Bool? {
        switch obj[key] {
        case let value as NSNumber: value.boolValue
        case let value as String: value == "true" ? true : (value == "false" ? false : nil)
        default: nil
        }
    }

    static func int(_ obj: [String: Any], _ key: String) -> Int? {
        switch obj[key] {
        case let value as NSNumber where !isBool(value): value.intValue
        case let value as String: Int(value.trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }

    static func int64(_ obj: [String: Any], _ key: String) -> Int64? {
        switch obj[key] {
        case let value as NSNumber where !isBool(value): value.int64Value
        case let value as String: Int64(value.trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }

    static func number(_ obj: [String: Any], _ key: String) -> Double? {
        switch obj[key] {
        case let value as NSNumber where !isBool(value): value.doubleValue
        case let value as String: Double(value.trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }

    /// A string list; nil when the key is missing. A single string reads as a one-item list.
    static func strings(_ obj: [String: Any], _ key: String) -> [String]? {
        switch obj[key] {
        case let values as [Any]:
            values.compactMap { item in
                switch item {
                case let value as String: value.isEmpty ? nil : value
                case let value as NSNumber where !isBool(value): value.stringValue
                default: nil
                }
            }
        case let value as String:
            [value]
        default:
            nil
        }
    }

    /// A display list: arrays, or a comma-separated string ("Drama, Crime"). Empty when missing.
    static func list(_ obj: [String: Any], _ key: String) -> [String] {
        switch obj[key] {
        case let values as [Any]:
            values.compactMap { item in
                guard let value = item as? String else { return nil }
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
        case let value as String:
            value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        default:
            []
        }
    }

    static func objects(_ obj: [String: Any]?, _ key: String) -> [[String: Any]] {
        (obj?[key] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    private static func isBool(_ value: NSNumber) -> Bool {
        CFGetTypeID(value) == CFBooleanGetTypeID()
    }

    /// Milliseconds since 1970 from an ISO 8601 date or date-time ("2008-01-21T05:00:00.000Z", "2010-07-16").
    static func dateMs(_ text: String?) -> Int64? {
        guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        let full = ISO8601DateFormatter()
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = full.date(from: text) {
            return Int64(date.timeIntervalSince1970 * 1000)
        }
        full.formatOptions = [.withInternetDateTime]
        if let date = full.date(from: text) {
            return Int64(date.timeIntervalSince1970 * 1000)
        }
        full.formatOptions = [.withFullDate]
        if let date = full.date(from: String(text.prefix(10))) {
            return Int64(date.timeIntervalSince1970 * 1000)
        }
        return nil
    }

    /// The first four-digit run in `text` ("2008–2013" → 2008).
    static func year(_ text: String?) -> Int? {
        guard let text else { return nil }
        var digits = ""
        for char in text {
            if char.isASCII, char.isNumber {
                digits.append(char)
                if digits.count == 4 {
                    return Int(digits)
                }
            } else {
                digits = ""
            }
        }
        return nil
    }
}
