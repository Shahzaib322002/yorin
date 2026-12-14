import Foundation

/// A JSON value that keeps whatever it was given, so a row's unknown fields go back to the server unchanged
/// (`contracts/fixtures/sync/README.md`, "Row data").
public enum CloudJSON: Hashable, Sendable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([CloudJSON])
    case object([String: CloudJSON])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([CloudJSON].self) {
            self = .array(value)
        } else {
            self = try .object(container.decode([String: CloudJSON].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .number(value):
            // Whole numbers go out without a fraction ("1400000", not "1400000.0").
            if value.rounded() == value, abs(value) < 9e15 {
                try container.encode(Int64(value))
            } else {
                try container.encode(value)
            }
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }

    public var string: String? {
        if case let .string(value) = self {
            value
        } else {
            nil
        }
    }

    public var double: Double? {
        switch self {
        case let .number(value): value
        case let .string(value): Double(value)
        default: nil
        }
    }

    public var int64: Int64? {
        double.map { Int64($0) }
    }

    public var bool: Bool? {
        if case let .bool(value) = self {
            value
        } else {
            nil
        }
    }

    public var object: [String: CloudJSON]? {
        if case let .object(value) = self {
            value
        } else {
            nil
        }
    }

    public var array: [CloudJSON]? {
        if case let .array(value) = self {
            value
        } else {
            nil
        }
    }

    public subscript(key: String) -> CloudJSON? {
        object?[key]
    }

    /// `.string`, or `.null` for nil.
    public static func optional(_ value: String?) -> CloudJSON {
        value.map(CloudJSON.string) ?? .null
    }
}

/// The three synced tables (`library_items`, `progress`, `categories` on the server).
public enum CloudTable: String, Sendable, Codable, CaseIterable {
    case library, progress, categories
}

/// One row of the sync contract: its keys, its `data`, when it last changed (server clock, ms) and whether it is a
/// tombstone.
public struct CloudRow: Hashable, Sendable {
    public var table: CloudTable
    /// `manga:<sourceId>:<url>`, `media:<sourceId>:<url>` or `novel:<sourceId>:<url>` (library and progress).
    public var itemKey: String
    /// `ch:<url>` (manga and novel chapters) or `ep:<season>:<number>` (progress only).
    public var unitKey: String
    /// `<kind>:<lowercased name>` (categories only).
    public var categoryKey: String
    /// `manga`, `anime`, `movie`, `tv` or `novel` (library only).
    public var kind: String?
    public var data: [String: CloudJSON]
    public var updatedAt: Millis
    public var deleted: Bool

    public init(
        table: CloudTable,
        itemKey: String = "",
        unitKey: String = "",
        categoryKey: String = "",
        kind: String? = nil,
        data: [String: CloudJSON] = [:],
        updatedAt: Millis,
        deleted: Bool = false
    ) {
        self.table = table
        self.itemKey = itemKey
        self.unitKey = unitKey
        self.categoryKey = categoryKey
        self.kind = kind
        self.data = data
        self.updatedAt = updatedAt
        self.deleted = deleted
    }

    /// The row's identity within its table.
    public var key: String {
        switch table {
        case .library: itemKey
        case .progress: "\(itemKey)\n\(unitKey)"
        case .categories: categoryKey
        }
    }

    /// `data.position_ms`, 0 when missing (the progress tie-break).
    public var positionMs: Int64 {
        data["position_ms"]?.int64 ?? 0
    }

    /// A row as the server sends it (and as `merge-cases.json` writes it); nil without its keys or time.
    public init?(table: CloudTable, json: [String: CloudJSON]) {
        guard let time = json["updated_at"]?.string.flatMap(CloudTime.parse) else { return nil }
        self.init(
            table: table,
            itemKey: json["item_key"]?.string ?? "",
            unitKey: json["unit_key"]?.string ?? "",
            categoryKey: json["category_key"]?.string ?? "",
            kind: json["kind"]?.string,
            data: json["data"]?.object ?? [:],
            updatedAt: time,
            deleted: json["deleted"]?.bool ?? false
        )
        switch table {
        case .library: if itemKey.isEmpty {
                return nil
            }
        case .progress: if itemKey.isEmpty || unitKey.isEmpty {
                return nil
            }
        case .categories: if categoryKey.isEmpty {
                return nil
            }
        }
    }

    /// The row as `sync_push` takes it.
    public var json: [String: CloudJSON] {
        var json: [String: CloudJSON] = [
            "data": .object(data),
            "updated_at": .string(CloudTime.format(updatedAt)),
            "deleted": .bool(deleted),
        ]
        switch table {
        case .library:
            json["item_key"] = .string(itemKey)
            json["kind"] = .string(kind ?? "manga")
        case .progress:
            json["item_key"] = .string(itemKey)
            json["unit_key"] = .string(unitKey)
        case .categories:
            json["category_key"] = .string(categoryKey)
        }
        return json
    }
}

/// The merge rule every Yorin app and the server share (`contracts/fixtures/sync/README.md`, "Merge rule").
public enum CloudMerge {
    /// Whether `incoming` replaces `local`.
    public static func incomingWins(local: CloudRow?, incoming: CloudRow) -> Bool {
        guard let local else {
            // A tombstone for something this device never had is ignored.
            return !incoming.deleted
        }
        if incoming.updatedAt > local.updatedAt {
            return true
        }
        if incoming.table == .progress, incoming.updatedAt == local.updatedAt {
            return incoming.positionMs > local.positionMs
        }
        return false
    }
}

/// ISO 8601 times as the contract writes them (UTC, milliseconds) and as Postgres sends them back (any fraction,
/// `Z` or a `+hh:mm` offset).
public enum CloudTime {
    public static func format(_ millis: Millis) -> String {
        let seconds = Int64((Double(millis) / 1000).rounded(.down))
        let fraction = Int(millis - seconds * 1000)
        let days = Int64((Double(seconds) / 86400).rounded(.down))
        let secondOfDay = Int(seconds - days * 86400)
        let (year, month, day) = civil(days)
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ",
            year, month, day, secondOfDay / 3600, secondOfDay / 60 % 60, secondOfDay % 60, fraction
        )
    }

    /// Days since 1970-01-01 (Howard Hinnant's `days_from_civil`).
    static func daysFromCivil(_ year: Int, _ month: Int, _ day: Int) -> Int64 {
        let yearValue = Int64(month <= 2 ? year - 1 : year)
        let era = (yearValue >= 0 ? yearValue : yearValue - 399) / 400
        let yearOfEra = yearValue - era * 400
        let monthValue = Int64(month)
        let dayOfYear = (153 * (monthValue > 2 ? monthValue - 3 : monthValue + 9) + 2) / 5 + Int64(day) - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    /// The date of a day since 1970-01-01 (`civil_from_days`).
    static func civil(_ days: Int64) -> (Int, Int, Int) {
        let shifted = days + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let monthIndex = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * monthIndex + 2) / 5 + 1
        let month = monthIndex < 10 ? monthIndex + 3 : monthIndex - 9
        let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
        return (Int(year), Int(month), Int(day))
    }

    public static func parse(_ text: String) -> Millis? {
        // yyyy-MM-ddTHH:mm:ss[.fraction](Z|±hh[:mm]); Postgres may use a space for the T.
        let chars = Array(text.trimmingCharacters(in: .whitespaces))
        guard chars.count >= 19 else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            guard range.upperBound <= chars.count else { return nil }
            return Int(String(chars[range]))
        }
        guard let year = number(0 ..< 4), let month = number(5 ..< 7), let day = number(8 ..< 10),
              let hour = number(11 ..< 13), let minute = number(14 ..< 16), let second = number(17 ..< 19),
              (1 ... 12).contains(month), (1 ... 31).contains(day)
        else { return nil }
        var index = 19
        var millis = 0
        if index < chars.count, chars[index] == "." {
            index += 1
            var digits = ""
            while index < chars.count, chars[index].isASCII, chars[index].isNumber {
                digits.append(chars[index])
                index += 1
            }
            let padded = (digits + "000").prefix(3)
            millis = Int(padded) ?? 0
        }
        var offsetSeconds = 0
        if index < chars.count {
            let sign = chars[index]
            if sign == "+" || sign == "-" {
                let rest = String(chars[(index + 1)...]).replacingOccurrences(of: ":", with: "")
                let hours = Int(rest.prefix(2)) ?? 0
                let minutes = rest.count >= 4 ? Int(rest.dropFirst(2).prefix(2)) ?? 0 : 0
                offsetSeconds = (hours * 3600 + minutes * 60) * (sign == "-" ? -1 : 1)
            } else if sign != "Z", sign != "z" {
                return nil
            }
        }
        let seconds = daysFromCivil(year, month, day) * 86400 + Int64(hour * 3600 + minute * 60 + second)
            - Int64(offsetSeconds)
        return seconds * 1000 + Int64(millis)
    }
}

/// The contract's keys (`contracts/fixtures/sync/README.md`, "Keys"), the same identities the backup format and the
/// folder sync use: source id + the source's relative URL.
public enum CloudKeys {
    public static func manga(source: Int64, url: String) -> String {
        "manga:\(source):\(url)"
    }

    public static func media(source: Int64, url: String) -> String {
        "media:\(source):\(url)"
    }

    public static func novel(source: Int64, url: String) -> String {
        "novel:\(source):\(url)"
    }

    /// A novel item key's source id and URL (which may itself hold colons, `sha256:<hex>` for a local book).
    public static func parseNovel(_ key: String) -> (source: Int64, url: String)? {
        let parts = key.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "novel", let source = Int64(parts[1]) else { return nil }
        return (source, String(parts[2]))
    }

    public static func chapter(url: String) -> String {
        "ch:\(url)"
    }

    /// Movies are always `ep:0:1`.
    public static let movie = "ep:0:1"

    /// `ep:<season>:<number>`, shared by sub, dub and every URL of one episode (Android's `episodeKey` rule).
    /// Without a season (Aniyomi's -1) the episode is season 1. Nil when the episode has no number.
    public static func episode(kind: MediaKind, season: Double, mediaSeason: Double = -1, number: Double) -> String? {
        if kind == .movie {
            return movie
        }
        guard number >= 0 else { return nil }
        let resolved = season >= 0 ? season : mediaSeason >= 0 ? mediaSeason : 1
        return "ep:\(Int(resolved)):\(format(number))"
    }

    public static func category(kind: String, name: String) -> String {
        "\(kind):\(name.lowercased())"
    }

    /// `3` for 3.0, `12.5` for 12.5.
    public static func format(_ number: Double) -> String {
        if number.rounded() == number, abs(number) < 1e15 {
            return String(Int64(number))
        }
        return String(number)
    }

    /// An item key's parts: whether it is manga, the source id and the URL (which may itself hold colons).
    public static func parseItem(_ key: String) -> (manga: Bool, source: Int64, url: String)? {
        let parts = key.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, let source = Int64(parts[1]) else { return nil }
        switch parts[0] {
        case "manga": return (true, source, String(parts[2]))
        case "media": return (false, source, String(parts[2]))
        default: return nil
        }
    }

    /// A category key's kind and lowercased name.
    public static func parseCategory(_ key: String) -> (kind: String, name: String)? {
        guard let colon = key.firstIndex(of: ":") else { return nil }
        return (String(key[..<colon]), String(key[key.index(after: colon)...]))
    }

    /// The contract's kind for a media entry. "Other" has no kind of its own and travels as anime.
    public static func kind(_ kind: MediaKind) -> String {
        switch kind {
        case .anime, .other: "anime"
        case .tv: "tv"
        case .movie: "movie"
        }
    }

    public static func mediaKind(_ kind: String?) -> MediaKind {
        switch kind {
        case "tv": .tv
        case "movie": .movie
        default: .anime
        }
    }

    /// The kind media categories use in their keys: one set covers anime, movies and TV here.
    public static let mediaCategoryKind = "anime"
    public static let mangaCategoryKind = "manga"
    public static let novelCategoryKind = "novel"
}
