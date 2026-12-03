import Foundation
import MangaData

/// What a media library cell needs, mapped from `LibraryMedia` so grouping is testable without a database.
struct MediaLibraryItem: Identifiable, Hashable, Sendable {
    let id: Int64
    var title: String
    var kind: MediaKind
    var sourceID: Int64
    var url: String
    var coverURL: String?
    var seen: Int
    var unseen: Int
    var total: Int
    var lastSeen: Millis
    var latestFetch: Millis
    var dateAdded: Millis
    var categoryIDs: [Int64]
    /// Unseen episodes fetched after the last watch and after adding (never a first sync): the "new" badge.
    var newEpisodes = 0
    /// "Continue S2 · E5" on a franchise card (Group anime seasons).
    var seasonBadge: String?
    /// The library entries a franchise card stands for, itself included; empty when not grouped.
    var groupedIDs: [Int64] = []

    init(_ entry: LibraryMedia) {
        id = entry.id
        title = entry.media.title
        kind = entry.media.kind
        sourceID = entry.media.sourceID
        url = entry.media.url
        coverURL = entry.media.thumbnailURL
        seen = entry.seen
        unseen = entry.unseen
        total = entry.totalEpisodes
        lastSeen = entry.lastSeen
        latestFetch = entry.latestFetch
        dateAdded = entry.media.dateAdded
        categoryIDs = entry.categoryIDs
        newEpisodes = entry.newEpisodes
    }

    init(
        id: Int64,
        title: String,
        kind: MediaKind = .anime,
        seen: Int = 0,
        total: Int = 0,
        lastSeen: Millis = 0,
        categoryIDs: [Int64] = []
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        sourceID = 1
        url = "/\(id)"
        self.seen = seen
        unseen = max(0, total - seen)
        self.total = total
        self.lastSeen = lastSeen
        latestFetch = 0
        dateAdded = 0
        self.categoryIDs = categoryIDs
    }

    /// 0…1 of the episodes seen.
    var progress: Double {
        total > 0 ? min(1, Double(seen) / Double(total)) : 0
    }

    var target: MediaTarget {
        MediaTarget(sourceID: sourceID, url: url, title: title, coverURL: coverURL, kind: kind)
    }
}

/// The default status categories, created once in `media_category`; users add their own beside them.
enum MediaStatus: String, CaseIterable, Sendable {
    case watching = "Watching"
    case planToWatch = "Plan to watch"
    case completed = "Completed"
    case onHold = "On hold"
    case dropped = "Dropped"

    var systemImage: String {
        switch self {
        case .watching: "play.circle.fill"
        case .planToWatch: "bookmark.fill"
        case .completed: "checkmark.circle.fill"
        case .onHold: "pause.circle.fill"
        case .dropped: "xmark.circle.fill"
        }
    }

    /// Where an entry with no category of its own goes: by what was watched.
    static func derived(seen: Int, total: Int, lastSeen: Millis) -> MediaStatus {
        if total > 0, seen >= total {
            return .completed
        }
        return seen > 0 || lastSeen > 0 ? .watching : .planToWatch
    }
}

/// One capsule tab of the library.
struct MediaLibraryTab: Identifiable, Hashable {
    let id: Int64
    let name: String
    let status: MediaStatus?
    var items: [MediaLibraryItem]
}

/// Movies & TV's Shows / Movies chip.
enum MediaShelf: String, CaseIterable, Identifiable {
    case all = "All"
    case shows = "Shows"
    case movies = "Movies"

    var id: String {
        rawValue
    }

    func includes(_ kind: MediaKind) -> Bool {
        switch self {
        case .all: true
        case .shows: kind == .tv
        case .movies: kind == .movie
        }
    }
}

enum MediaLibraryGrouping {
    /// Categories as tabs, in their order. Entries in a category show there; entries in none are placed in the
    /// default status category that matches what was watched. Status tabs come first in their fixed order when the
    /// user hasn't reordered, and empty custom categories still show (so a new one can be seen).
    static func tabs(categories: [MediaCategoryRecord], items: [MediaLibraryItem]) -> [MediaLibraryTab] {
        let byName = Dictionary(categories.compactMap { category in
            category.id.flatMap { id in MediaStatus(rawValue: category.name).map { ($0, id) } }
        }, uniquingKeysWith: { first, _ in first })
        return categories.sorted { $0.order < $1.order }.compactMap { category in
            guard let id = category.id else { return nil }
            let status = MediaStatus(rawValue: category.name)
            let members = items.filter { item in
                if item.categoryIDs.contains(id) {
                    return true
                }
                guard let status, item.categoryIDs.allSatisfy({ !categoryExists($0, categories) }) else { return false }
                let derived = MediaStatus.derived(seen: item.seen, total: item.total, lastSeen: item.lastSeen)
                return derived == status && byName[derived] == id
            }
            return MediaLibraryTab(id: id, name: category.name, status: status, items: sorted(members))
        }
    }

    /// Recently watched first, then recently added, then by title.
    static func sorted(_ items: [MediaLibraryItem]) -> [MediaLibraryItem] {
        items.sorted { lhs, rhs in
            if lhs.lastSeen != rhs.lastSeen {
                return lhs.lastSeen > rhs.lastSeen
            }
            if lhs.dateAdded != rhs.dateAdded {
                return lhs.dateAdded > rhs.dateAdded
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    /// The status categories that are missing, to create (in order) before the library first shows.
    static func missingDefaults(in categories: [MediaCategoryRecord]) -> [MediaStatus] {
        let names = Set(categories.map(\.name))
        return MediaStatus.allCases.filter { !names.contains($0.rawValue) }
    }

    private static func categoryExists(_ id: Int64, _ categories: [MediaCategoryRecord]) -> Bool {
        categories.contains { $0.id == id }
    }
}

/// "S1·E5 · 12m left", "E5 · 40s left", "Movie · 1h 2m left".
enum MediaTimeText {
    static func left(_ remainingMs: Int64) -> String? {
        guard remainingMs > 0 else { return nil }
        return "\(duration(remainingMs)) left"
    }

    /// "1h 2m", "12m", "40s".
    static func duration(_ ms: Int64) -> String {
        let seconds = Int(ms / 1000)
        if seconds >= 3600 {
            return "\(seconds / 3600)h \((seconds % 3600) / 60)m"
        }
        if seconds >= 60 {
            return "\(seconds / 60)m"
        }
        return "\(seconds)s"
    }

    /// "5", "12.5".
    static func number(_ value: Double) -> String {
        value.rounded() == value ? "\(Int(value))" : String(format: "%g", value)
    }

    static func episodeLabel(number: Double, season: Double?) -> String {
        let episode = number.rounded() == number ? "E\(Int(number))" : "E" + String(format: "%g", number)
        guard let season, season > 0 else { return episode }
        let seasonText = season.rounded() == season ? "\(Int(season))" : String(format: "%g", season)
        return "S\(seasonText)·\(episode)"
    }

    /// The Continue watching caption.
    static func caption(kind: MediaKind, number: Double, season: Double?, remainingMs: Int64) -> String {
        let head = kind == .movie ? "Movie" : episodeLabel(number: number, season: season)
        return [head, left(remainingMs)].compactMap(\.self).joined(separator: " · ")
    }
}
