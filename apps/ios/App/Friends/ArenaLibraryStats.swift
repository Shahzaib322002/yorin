import Foundation
import MangaData

/// A name with a count, for the top genres and sources.
struct NamedCount: Codable, Equatable, Sendable, Identifiable {
    var name: String
    var count: Int

    var id: String {
        name
    }
}

/// The `profile_stats.stats` JSON (backend/README.md, "v5"): the app's own library statistics.
/// Every key is always written (`mean_score` as null when nothing is scored); reading tolerates
/// missing keys, so an older or newer app's row still shows.
struct LibraryStatsPayload: Codable, Equatable, Sendable {
    var libraryCount = 0
    var completedCount = 0
    var startedCount = 0
    var localCount = 0
    var chaptersTotal = 0
    var chaptersRead = 0
    var chaptersDownloaded = 0
    var readSeconds = 0
    var trackedCount = 0
    /// 0…10, one decimal; nil when nothing is scored.
    var meanScore: Double?
    var trackersUsed = 0
    var topGenres: [NamedCount] = []
    var topSources: [NamedCount] = []
    var app = ""
    var appVersion = ""
    /// The device's IANA time zone (README v9: "today" is each player's own local day).
    var timezone = ""

    static let topCount = 5

    enum CodingKeys: String, CodingKey {
        case app, timezone
        case libraryCount = "library_count"
        case completedCount = "completed_count"
        case startedCount = "started_count"
        case localCount = "local_count"
        case chaptersTotal = "chapters_total"
        case chaptersRead = "chapters_read"
        case chaptersDownloaded = "chapters_downloaded"
        case readSeconds = "read_seconds"
        case trackedCount = "tracked_count"
        case meanScore = "mean_score"
        case trackersUsed = "trackers_used"
        case topGenres = "top_genres"
        case topSources = "top_sources"
        case appVersion = "app_version"
    }

    init() {}

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func int(_ key: CodingKeys) -> Int {
            (try? values.decodeIfPresent(Double.self, forKey: key)).flatMap(\.self).map { Int($0) } ?? 0
        }
        libraryCount = int(.libraryCount)
        completedCount = int(.completedCount)
        startedCount = int(.startedCount)
        localCount = int(.localCount)
        chaptersTotal = int(.chaptersTotal)
        chaptersRead = int(.chaptersRead)
        chaptersDownloaded = int(.chaptersDownloaded)
        readSeconds = int(.readSeconds)
        trackedCount = int(.trackedCount)
        meanScore = (try? values.decodeIfPresent(Double.self, forKey: .meanScore)).flatMap(\.self)
        trackersUsed = int(.trackersUsed)
        topGenres = (try? values.decodeIfPresent([NamedCount].self, forKey: .topGenres)) ?? []
        topSources = (try? values.decodeIfPresent([NamedCount].self, forKey: .topSources)) ?? []
        app = (try? values.decodeIfPresent(String.self, forKey: .app)) ?? ""
        appVersion = (try? values.decodeIfPresent(String.self, forKey: .appVersion)) ?? ""
        timezone = (try? values.decodeIfPresent(String.self, forKey: .timezone)) ?? ""
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(libraryCount, forKey: .libraryCount)
        try values.encode(completedCount, forKey: .completedCount)
        try values.encode(startedCount, forKey: .startedCount)
        try values.encode(localCount, forKey: .localCount)
        try values.encode(chaptersTotal, forKey: .chaptersTotal)
        try values.encode(chaptersRead, forKey: .chaptersRead)
        try values.encode(chaptersDownloaded, forKey: .chaptersDownloaded)
        try values.encode(readSeconds, forKey: .readSeconds)
        try values.encode(trackedCount, forKey: .trackedCount)
        try values.encode(meanScore, forKey: .meanScore)
        try values.encode(trackersUsed, forKey: .trackersUsed)
        try values.encode(topGenres, forKey: .topGenres)
        try values.encode(topSources, forKey: .topSources)
        try values.encode(app, forKey: .app)
        try values.encode(appVersion, forKey: .appVersion)
        try values.encode(timezone, forKey: .timezone)
    }

    /// What the stats are made from.
    struct Input {
        /// The library (favourites) with chapter counts.
        var library: [LibraryManga]
        var sourceNames: [Int64: String]
        var localSourceID: Int64
        /// The Statistics screen's totals (`meanScore` is the tracker average 0…100).
        var stats: LibraryStats
        /// The whole history's time read.
        var readMillis: Millis
        var downloadedChapters: Int
        var app: String
        var appVersion: String
        /// Trackers the player is logged in to.
        var trackersLoggedIn: Int
    }

    /// The stats from the library and the totals the Statistics screen uses.
    static func make(_ input: Input) -> LibraryStatsPayload {
        let (library, sourceNames, stats) = (input.library, input.sourceNames, input.stats)
        var payload = LibraryStatsPayload()
        payload.libraryCount = library.count
        // As Mihon's Statistics: finished publishing (status 2) with nothing left unread.
        payload.completedCount = library.count { $0.manga.status == 2 && $0.unread == 0 }
        payload.startedCount = library.count { $0.read > 0 }
        payload.localCount = library.count { $0.manga.source == input.localSourceID }
        payload.chaptersTotal = library.reduce(0) { $0 + $1.totalChapters }
        payload.chaptersRead = library.reduce(0) { $0 + $1.read }
        payload.chaptersDownloaded = input.downloadedChapters
        payload.readSeconds = Int(max(input.readMillis, 0) / 1000)
        payload.trackedCount = stats.trackedManga
        payload.meanScore = stats.meanScore.map { $0.rounded() / 10 }
        payload.trackersUsed = input.trackersLoggedIn
        var genres: [String: Int] = [:]
        for item in library {
            for genre in Set(ReadUploadBuilder.genres(item.manga.genre, limit: nil)) {
                genres[genre, default: 0] += 1
            }
        }
        payload.topGenres = top(genres)
        var sources: [String: Int] = [:]
        for item in library {
            sources[sourceNames[item.manga.source] ?? "Source \(item.manga.source)", default: 0] += 1
        }
        payload.topSources = top(sources)
        payload.app = input.app
        payload.appVersion = input.appVersion
        return payload
    }

    /// The largest counts first, ties by name, at most five.
    static func top(_ counts: [String: Int]) -> [NamedCount] {
        Array(counts.map { NamedCount(name: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
            .prefix(topCount))
    }
}

/// A `profile_stats` row.
struct ProfileStatsRow: Codable, Equatable, Sendable {
    var userID: String
    var stats: LibraryStatsPayload
    var updatedAt: Date?

    enum CodingKeys: String, CodingKey {
        case stats
        case userID = "user_id"
        case updatedAt = "updated_at"
    }
}

/// One day of a player's activity in the Arena time zone.
struct ActivityDay: Equatable, Identifiable {
    /// `yyyy-MM-dd` in the Arena time zone.
    var id: String
    var date: Date
    var rows: [FeedRow]

    var chapters: Int {
        rows.count
    }

    var seconds: Int {
        rows.reduce(0) { $0 + ($1.durationS ?? 0) }
    }

    /// Groups newest-first rows by day, newest day first, rows newest first.
    static func group(_ rows: [FeedRow], zone: TimeZone) -> [ActivityDay] {
        var days: [ActivityDay] = []
        for row in rows.sorted(by: { $0.readAt > $1.readAt }) {
            let key = LeagueCalendar.dayKey(row.readAt, zone: zone)
            if days.last?.id == key {
                days[days.count - 1].rows.append(row)
            } else {
                days.append(ActivityDay(id: key, date: row.readAt, rows: [row]))
            }
        }
        return days
    }

    /// "Today", "Yesterday", else "Tuesday, 10 Nov".
    func label(now: Date, zone: TimeZone) -> String {
        if id == LeagueCalendar.dayKey(now, zone: zone) {
            return "Today"
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           id == LeagueCalendar.dayKey(yesterday, zone: zone) {
            return "Yesterday"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = zone
        formatter.dateFormat = "EEEE, d MMM"
        return formatter.string(from: date)
    }

    /// "Today · 12 chapters · 48 min".
    func header(now: Date, zone: TimeZone) -> String {
        "\(label(now: now, zone: zone)) · \(LeagueFormat.chapters(chapters)) · \(Self.minutes(seconds))"
    }

    /// "48 min", "1 h 12 min", "0 min".
    static func minutes(_ seconds: Int) -> String {
        let minutes = max(seconds, 0) / 60
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }
}
