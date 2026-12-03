import CryptoKit
import Foundation

// The Friends League's data, shaped as the Supabase tables and RPCs return it
// (backend/README.md). Field names follow the database's snake_case through `CodingKeys`.

/// Where the league's Supabase project lives, from Info.plist (`Config/Friends.xcconfig`).
struct FriendsConfig: Equatable, Sendable {
    static let urlKey = "FriendsSupabaseURL"
    static let keyKey = "FriendsSupabaseKey"

    let baseURL: URL
    let key: String

    /// The config in `info`, or nil while the URL or key is empty. A bare host
    /// (`abc.supabase.co`) gets `https://`, since `//` starts a comment in an xcconfig.
    static func from(info: [String: Any]?) -> FriendsConfig? {
        let rawURL = (info?[urlKey] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let key = (info?[keyKey] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawURL.isEmpty, !key.isEmpty, !rawURL.hasPrefix("$(") else { return nil }
        var text = rawURL.contains("://") ? rawURL : "https://\(rawURL)"
        while text.hasSuffix("/") {
            text.removeLast()
        }
        guard let url = URL(string: text), url.host != nil else { return nil }
        return FriendsConfig(baseURL: url, key: key)
    }

    static var current: FriendsConfig? {
        from(info: Bundle.main.infoDictionary)
    }
}

/// The signed-in player: tokens from Supabase's anonymous sign-in.
struct FriendsSession: Codable, Equatable, Sendable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userID: String
}

struct FriendsProfile: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var displayName: String
    var avatarURL: String?
    var app: String
    var title: String?

    enum CodingKeys: String, CodingKey {
        case id, app, title
        case displayName = "display_name"
        case avatarURL = "avatar_url"
    }

    /// The value of `app` for this build.
    static var appName: String {
        Brand.isShiori ? "shiori-ios" : "tachiyomi-ios"
    }

    /// A display name as the database accepts it (1…24 characters after trimming), or nil.
    static func validName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1 ... 24).contains(trimmed.count) ? trimmed : nil
    }
}

struct FriendsLeague: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var inviteCode: String
    var timezone: String
    /// Nil for the built-in Arena.
    var createdBy: String?
    var createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, name, timezone
        case inviteCode = "invite_code"
        case createdBy = "created_by"
        case createdAt = "created_at"
    }

    var timeZone: TimeZone {
        TimeZone(identifier: timezone) ?? TimeZone(identifier: "UTC") ?? .current
    }
}

/// A series in a player's top five for a period.
struct TopSeries: Codable, Equatable, Sendable, Identifiable {
    var key: String
    var title: String
    var cover: String?
    var chapters: Int
    var seconds: Int

    var id: String {
        key
    }
}

/// One player's totals for a period (`league_board`).
struct BoardEntry: Codable, Equatable, Sendable, Identifiable {
    var userID: String
    var displayName: String
    var avatarURL: String?
    var title: String?
    var app: String?
    var chapters: Int
    var seconds: Int
    var series: Int
    var genres: [String: Int]
    var topSeries: [TopSeries]

    var id: String {
        userID
    }

    enum CodingKeys: String, CodingKey {
        case title, app, chapters, seconds, series, genres
        case userID = "user_id"
        case displayName = "display_name"
        case avatarURL = "avatar_url"
        case topSeries = "top_series"
    }

    init(
        userID: String,
        displayName: String,
        avatarURL: String? = nil,
        title: String? = nil,
        app: String? = nil,
        chapters: Int = 0,
        seconds: Int = 0,
        series: Int = 0,
        genres: [String: Int] = [:],
        topSeries: [TopSeries] = []
    ) {
        self.userID = userID
        self.displayName = displayName
        self.avatarURL = avatarURL
        self.title = title
        self.app = app
        self.chapters = chapters
        self.seconds = seconds
        self.series = series
        self.genres = genres
        self.topSeries = topSeries
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        userID = try container.decode(String.self, forKey: .userID)
        displayName = try container.decode(String.self, forKey: .displayName)
        avatarURL = try container.decodeIfPresent(String.self, forKey: .avatarURL)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        app = try container.decodeIfPresent(String.self, forKey: .app)
        chapters = try container.decodeIfPresent(Int.self, forKey: .chapters) ?? 0
        seconds = try container.decodeIfPresent(Int.self, forKey: .seconds) ?? 0
        series = try container.decodeIfPresent(Int.self, forKey: .series) ?? 0
        genres = try container.decodeIfPresent([String: Int].self, forKey: .genres) ?? [:]
        topSeries = try container.decodeIfPresent([TopSeries].self, forKey: .topSeries) ?? []
    }
}

/// One player's reading on one day of the league's time zone (`league_daily`).
struct DailyRow: Codable, Equatable, Sendable {
    var userID: String
    /// `yyyy-MM-dd` in the league's time zone.
    var day: String
    var chapters: Int
    var seconds: Int

    enum CodingKeys: String, CodingKey {
        case day, chapters, seconds
        case userID = "user_id"
    }
}

/// Chapters a player read in one hour of the day (`league_hours`).
struct HourRow: Codable, Equatable, Sendable {
    var userID: String
    var hour: Int
    var chapters: Int

    enum CodingKeys: String, CodingKey {
        case hour, chapters
        case userID = "user_id"
    }
}

/// A recent read, for the activity feed (`league_feed`).
struct FeedRow: Codable, Equatable, Sendable {
    var userID: String
    var readAt: Date
    var seriesTitle: String
    var coverURL: String?
    var chapterName: String?
    var chapterNumber: Double?
    var sourceName: String?
    /// Since v4; older servers leave it out.
    var seriesKey: String?
    /// Only `player_feed` (v5) returns it.
    var durationS: Int?
    /// Since v6 (reactions and comments are keyed by it).
    var clientID: String?

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case readAt = "read_at"
        case seriesTitle = "series_title"
        case coverURL = "cover_url"
        case chapterName = "chapter_name"
        case chapterNumber = "chapter_number"
        case sourceName = "source_name"
        case seriesKey = "series_key"
        case durationS = "duration_s"
        case clientID = "client_id"
    }
}

/// One uploaded chapter read (`reads`).
struct ReadRow: Codable, Equatable, Sendable {
    var clientID: String
    var readAt: Date
    var seriesKey: String
    var seriesTitle: String
    var coverURL: String?
    var sourceName: String?
    var chapterName: String?
    var chapterNumber: Double?
    var genres: [String]
    var durationS: Int

    enum CodingKeys: String, CodingKey {
        case genres
        case clientID = "client_id"
        case readAt = "read_at"
        case seriesKey = "series_key"
        case seriesTitle = "series_title"
        case coverURL = "cover_url"
        case sourceName = "source_name"
        case chapterName = "chapter_name"
        case chapterNumber = "chapter_number"
        case durationS = "duration_s"
    }
}

/// The contract's stable keys: lowercase hex SHA-256, first 32 characters.
enum FriendsHash {
    static func key(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return String(digest.map { String(format: "%02x", $0) }.joined().prefix(32))
    }

    /// `"<sourceId>|<manga url>"`.
    static func seriesKey(sourceID: Int64, mangaURL: String) -> String {
        key("\(sourceID)|\(mangaURL)")
    }

    /// `"<sourceId>|<manga url>|<chapter url>"`.
    static func clientID(sourceID: Int64, mangaURL: String, chapterURL: String) -> String {
        key("\(sourceID)|\(mangaURL)|\(chapterURL)")
    }
}

/// Supabase's JSON: timestamps as Postgres writes them (`2026-11-11T10:00:00.123456+00:00`).
enum FriendsJSON {
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = parseDate(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Bad date \(text)")
            }
            return date
        }
        return decoder
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(formatDate(date))
        }
        return encoder
    }

    static func formatDate(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    /// Parses ISO 8601 with any number of fractional digits, a space or `T`, and `Z` or an
    /// offset. Fractions are cut to milliseconds, which is all `ISO8601DateFormatter` reads.
    static func parseDate(_ raw: String) -> Date? {
        var text = raw.replacingOccurrences(of: " ", with: "T")
        if let dot = text.firstIndex(of: ".") {
            let digitsEnd = text[text.index(after: dot)...].firstIndex { !$0.isNumber } ?? text.endIndex
            let digits = text[text.index(after: dot) ..< digitsEnd]
            let millis = String((digits + "000").prefix(3))
            text = String(text[..<dot]) + "." + millis + String(text[digitsEnd...])
        }
        if text.range(of: #"T.*[+-]\d\d$"#, options: .regularExpression) != nil {
            text += ":00"
        } else if !text.hasSuffix("Z"), text.range(of: #"T.*[+-]\d\d:?\d\d$"#, options: .regularExpression) == nil {
            text += "Z"
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}
