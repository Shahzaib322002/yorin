import Foundation

/// The pure rules of "Import from Stremio" (docs/stremio-import.md), pinned by `contracts/fixtures/stremio-import`:
/// library items, the watched bitfield, merging into Yorin and which add-ons to add. Android's
/// `StremioImportRules.kt` is the reference; keep the two in step.
public enum StremioImportRules {
    public enum Kind: String, Sendable, CaseIterable {
        case movie, series, anime
    }

    public enum SkipReason: String, Sendable {
        case malformed, otherType, removed, unknownId, unsupportedType, noProgress
    }

    public struct Resume: Equatable, Sendable {
        public var videoId: String
        public var positionMs: Int64
        public var durationMs: Int64?

        public init(videoId: String, positionMs: Int64, durationMs: Int64?) {
            self.videoId = videoId
            self.positionMs = positionMs
            self.durationMs = durationMs
        }
    }

    public struct Entry: Equatable, Sendable {
        public var kind: Kind
        public var stremioType: String
        public var imdbId: String?
        public var kitsuId: Int64?
        /// `movie/tt…` or `series/tt…`; nil for Kitsu ids, which go through the Kitsu mapping.
        public var stremioUrl: String?
        public var title: String
        public var year: Int?
        public var poster: String?
        public var addedAt: Int64
        public var mtime: Int64
        public var lastWatched: Int64?
        /// Movies only.
        public var watched: Bool?
        /// Series only: Stremio's watched bitfield, decoded with `decodeWatched`.
        public var watchedField: String?
        public var resume: Resume?
    }

    public enum Item: Equatable, Sendable {
        case library(Entry)
        case history(Entry)
        case skipped(SkipReason)

        public var entry: Entry? {
            switch self {
            case let .library(entry), let .history(entry): entry
            case .skipped: nil
            }
        }
    }

    /// One `datastoreGet` library item.
    public static func classify(_ element: Any?) -> Item {
        guard let item = element as? [String: Any] else { return .skipped(.malformed) }
        let id = Lenient.string(item["_id"]).flatMap { $0.isEmpty ? nil : $0 }
        let type = Lenient.string(item["type"]).flatMap { $0.isEmpty ? nil : $0 }
        let mtime = Lenient.time(item["_mtime"])
        guard let id, let type, let mtime else { return .skipped(.malformed) }
        if type == "other" {
            return .skipped(.otherType)
        }
        let removed = Lenient.bool(item["removed"])
        let temp = Lenient.bool(item["temp"])
        if removed, !temp {
            return .skipped(.removed)
        }
        let imdbId = id.range(of: "^tt[0-9]+$", options: .regularExpression) != nil ? id : nil
        var kitsuId: Int64?
        if id.hasPrefix("kitsu:") {
            let digits = String(id.dropFirst("kitsu:".count))
            if !digits.isEmpty, digits.allSatisfy(\.isASCIIDigit) {
                kitsuId = Int64(digits)
            }
        }
        if imdbId == nil, kitsuId == nil {
            return .skipped(.unknownId)
        }
        if type != "movie", type != "series" {
            return .skipped(.unsupportedType)
        }

        let ids = Ids(id: id, type: type, imdb: imdbId, kitsu: kitsuId)
        let (entry, progress) = entry(item, ids: ids, mtime: mtime)
        if !removed {
            return .library(entry)
        }
        return progress ? .history(entry) : .skipped(.noProgress)
    }

    private struct Ids {
        var id: String
        var type: String
        var imdb: String?
        var kitsu: Int64?
    }

    /// The mapped entry of a placeable item, and whether it carries any progress.
    private static func entry(
        _ item: [String: Any], ids: Ids, mtime: Int64
    ) -> (Entry, Bool) {
        let state = item["state"] as? [String: Any] ?? [:]
        let timesWatched = Lenient.long(state["timesWatched"])
        let flaggedWatched = Lenient.long(state["flaggedWatched"])
        let timeOffset = Lenient.long(state["timeOffset"])
        let watchedText = Lenient.string(state["watched"]).flatMap { $0.isEmpty ? nil : $0 }
        let videoId = Lenient.string(state["video_id"]).flatMap { $0.isEmpty ? nil : $0 }
        let movie = ids.type == "movie"
        let duration = Lenient.long(state["duration"])
        let name = Lenient.string(item["name"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        var resume: Resume?
        if timeOffset > 0, let videoId {
            resume = Resume(videoId: videoId, positionMs: timeOffset, durationMs: duration > 0 ? duration : nil)
        }
        let entry = Entry(
            kind: ids.kitsu != nil ? .anime : (movie ? .movie : .series),
            stremioType: ids.type,
            imdbId: ids.imdb,
            kitsuId: ids.kitsu,
            stremioUrl: ids.imdb.map { "\(ids.type)/\($0)" },
            title: name.flatMap { $0.isEmpty ? nil : $0 } ?? ids.id,
            year: Lenient.year(item["year"]),
            poster: Lenient.string(item["poster"]).flatMap { $0.isEmpty ? nil : $0 },
            addedAt: Lenient.time(item["_ctime"]) ?? mtime,
            mtime: mtime,
            lastWatched: Lenient.time(state["lastWatched"]),
            watched: movie ? (timesWatched > 0 || flaggedWatched == 1) : nil,
            watchedField: movie ? nil : watchedText,
            resume: resume
        )
        return (entry, timesWatched > 0 || flaggedWatched == 1 || timeOffset > 0 || watchedText != nil)
    }

    /// How a library, history and skipped set reads in the preview.
    public struct Summary: Equatable, Sendable {
        public var library = 0
        public var history = 0
        public var skipped: [SkipReason: Int] = [:]
        public var kinds: [Kind: Int] = [:]
        public var inProgress = 0

        public init(_ items: [Item]) {
            for item in items {
                switch item {
                case .library: library += 1
                case .history: history += 1
                case let .skipped(reason): skipped[reason, default: 0] += 1
                }
                if let entry = item.entry {
                    kinds[entry.kind, default: 0] += 1
                    if entry.resume != nil {
                        inProgress += 1
                    }
                }
            }
        }
    }

    /// `last import` time kept after an import that read items changed at `mtimes`.
    public static func watermark(previous: Int64?, mtimes: [Int64]) -> Int64? {
        (previous.map { [$0] } ?? []).appending(contentsOf: mtimes).max()
    }

    public static let cinemetaId = "com.linvo.cinemeta"
}

private extension Array {
    func appending(contentsOf other: [Element]) -> [Element] {
        self + other
    }
}

/// JSON readers matching the reference's strictness: strings must be strings, numbers numbers.
enum Lenient {
    static func string(_ value: Any?) -> String? {
        value as? String
    }

    static func bool(_ value: Any?) -> Bool {
        switch value {
        case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID(): number.boolValue
        case let text as String: text == "true"
        default: false
        }
    }

    static func long(_ value: Any?) -> Int64 {
        switch value {
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID():
            number.int64Value
        case let text as String:
            Int64(text) ?? Double(text).map { Int64($0) } ?? 0
        default: 0
        }
    }

    static func year(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID():
            number.intValue
        case let text as String:
            text.range(of: "^\\s*[0-9]{4}", options: .regularExpression)
                .flatMap { Int(text[$0].trimmingCharacters(in: .whitespaces)) }
        default: nil
        }
    }

    /// An ISO-8601 instant as milliseconds since 1970.
    static func time(_ value: Any?) -> Int64? {
        guard let text = value as? String else { return nil }
        for formatter in [withFraction, withoutFraction] {
            if let date = formatter.date(from: text) {
                return Int64((date.timeIntervalSince1970 * 1000).rounded())
            }
        }
        return nil
    }

    private nonisolated(unsafe) static let withFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private nonisolated(unsafe) static let withoutFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}
