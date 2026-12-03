import Foundation
import MangaData
import Observation
import SwiftUI

/// Library extras kept apart from `AppPreferences`: stalled series (the rule, its badge and
/// quick filter) and tracker status badges on covers. These sync (see `SyncedSettings`).
@MainActor
@Observable
final class LibraryInsightsSettings {
    static let shared = LibraryInsightsSettings()

    enum Keys {
        static let stalledEnabled = "library_stalled_enabled"
        static let stalledDays = "library_stalled_days"
        static let stalledFilter = "library_filter_stalled"
        static let statusBadges = "library_status_badges"
    }

    static let dayChoices = [14, 30, 60, 90]

    @ObservationIgnored private let defaults: UserDefaults

    /// Marks and filters series left unread for a while; on by default.
    var stalledEnabled: Bool {
        didSet { defaults.set(stalledEnabled, forKey: Keys.stalledEnabled) }
    }

    /// How long since the last read makes a series stalled.
    var stalledDays: Int {
        didSet { defaults.set(stalledDays, forKey: Keys.stalledDays) }
    }

    /// The library's "Stalled" quick filter.
    var stalledFilter: Bool {
        didSet { defaults.set(stalledFilter, forKey: Keys.stalledFilter) }
    }

    /// Tracker status (completed, dropped, …) on covers; on by default.
    var statusBadges: Bool {
        didSet { defaults.set(statusBadges, forKey: Keys.statusBadges) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        stalledEnabled = defaults.object(forKey: Keys.stalledEnabled) as? Bool ?? true
        let days = defaults.integer(forKey: Keys.stalledDays)
        stalledDays = Self.dayChoices.contains(days) ? days : 30
        stalledFilter = defaults.bool(forKey: Keys.stalledFilter)
        statusBadges = defaults.object(forKey: Keys.statusBadges) as? Bool ?? true
    }

    /// The stalled threshold when stalled series are on, else nil.
    var activeStalledDays: Int? {
        stalledEnabled ? stalledDays : nil
    }

    /// Whether the quick filter applies (it does nothing while stalled series are off).
    var stalledFilterActive: Bool {
        stalledEnabled && stalledFilter
    }

    /// Picks up values another device synced into the defaults.
    func reload() {
        let fresh = LibraryInsightsSettings(defaults: defaults)
        if stalledEnabled != fresh.stalledEnabled {
            stalledEnabled = fresh.stalledEnabled
        }
        if stalledDays != fresh.stalledDays {
            stalledDays = fresh.stalledDays
        }
        if stalledFilter != fresh.stalledFilter {
            stalledFilter = fresh.stalledFilter
        }
        if statusBadges != fresh.statusBadges {
            statusBadges = fresh.statusBadges
        }
    }
}

extension LibraryLogic {
    /// A series is stalled when it was read before but not for `days`, and still has unread
    /// chapters. Never-started series are not stalled: they were never going.
    static func isStalled(_ item: LibraryManga, days: Int, now: Millis) -> Bool {
        guard days > 0, item.lastRead > 0, item.unread > 0 else { return false }
        return now - item.lastRead >= Millis(days) * 86_400_000
    }

    static func isStalled(_ item: LibraryManga, _ context: Context) -> Bool {
        guard let days = context.stalledDays else { return false }
        return isStalled(item, days: days, now: context.now)
    }

    /// The last of `matches`: the stalled filter and the search query.
    static func matchesStalledAndQuery(_ item: LibraryManga, _ filters: Filters, context: Context) -> Bool {
        if filters.stalled, !isStalled(item, context) {
            return false
        }
        return filters.query.isEmpty || searchScore(item, FuzzySearch.Query(filters.query), context) != nil
    }

    /// What a series is searched by: its title, its tracker entries' titles (often another
    /// language's name for it; sources keep no alternative titles), author, artist and genres.
    static func searchFields(_ item: LibraryManga, _ context: Context) -> [FuzzySearch.Field] {
        var fields = [FuzzySearch.Field(text: item.manga.title, weight: 1)]
        let title = FuzzySearch.normalize(item.manga.title)
        var seen: Set = [title]
        if let english = context.englishTitles[item.id], seen.insert(FuzzySearch.normalize(english)).inserted {
            fields.append(FuzzySearch.Field(text: english, weight: 1))
        }
        for track in context.tracks[item.id] ?? [] {
            let normalized = FuzzySearch.normalize(track.title)
            if seen.insert(normalized).inserted {
                fields.append(FuzzySearch.Field(text: track.title, weight: 0.95))
            }
        }
        for person in [item.manga.author, item.manga.artist].compactMap(\.self) {
            fields.append(FuzzySearch.Field(text: person, weight: 0.7))
        }
        if let genre = item.manga.genre {
            fields.append(FuzzySearch.Field(text: genre, weight: 0.5, allowsTypos: false))
        }
        return fields
    }

    static func searchScore(_ item: LibraryManga, _ query: FuzzySearch.Query, _ context: Context) -> Double? {
        FuzzySearch.score(query, fields: searchFields(item, context))
    }

    /// While searching, each group's matches best first; equal scores keep the group's sort.
    static func ranked(_ groups: [Group], query: String, context: Context) -> [Group] {
        let parsed = FuzzySearch.Query(query)
        guard !parsed.words.isEmpty else { return groups }
        return groups.map { group in
            let scored = group.items.enumerated().map { index, item in
                (item, searchScore(item, parsed, context) ?? 0, index)
            }
            let items = scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }.map(\.0)
            return Group(category: group.category, items: items)
        }
    }
}

/// A tracker status as a cover badge, the same across trackers.
enum TrackStatusBadge: Int, CaseIterable, Comparable {
    /// Raw values rank which wins when trackers disagree: the more settled status.
    case planToRead = 0, reading, onHold, dropped, completed

    static func < (lhs: TrackStatusBadge, rhs: TrackStatusBadge) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var title: String {
        switch self {
        case .planToRead: "Plan to read"
        case .reading: "Reading"
        case .onHold: "On hold"
        case .dropped: "Dropped"
        case .completed: "Completed"
        }
    }

    var systemImage: String {
        switch self {
        case .planToRead: "bookmark.fill"
        case .reading: "book.fill"
        case .onHold: "pause.fill"
        case .dropped: "xmark"
        case .completed: "checkmark"
        }
    }

    var color: Color {
        switch self {
        case .planToRead: .blue
        case .reading: .teal
        case .onHold: .orange
        case .dropped: .red
        case .completed: .green
        }
    }

    /// Reading is what a library mostly is; marking it on every cover would be noise.
    var isShownOnCovers: Bool {
        self != .reading
    }

    /// A tracker's stored status as a badge (each tracker numbers its statuses its own way).
    static func from(syncID: Int, status: Int) -> TrackStatusBadge? {
        switch TrackerID(rawValue: syncID) {
        case .mangaUpdates:
            // Reading list, wish list, complete, unfinished, on hold.
            [0: .reading, 1: .planToRead, 2: .completed, 3: .dropped, 4: .onHold][status]
        case .myAnimeList:
            [1: .reading, 2: .completed, 3: .onHold, 4: .dropped, 6: .planToRead, 7: .reading][status]
        case .kitsu:
            [1: .reading, 2: .completed, 3: .onHold, 4: .dropped, 5: .planToRead][status]
        default:
            // AniList's numbering, which the other trackers share here.
            [1: .reading, 2: .completed, 3: .onHold, 4: .dropped, 5: .planToRead, 6: .reading][status]
        }
    }

    /// The badge for a series' tracker entries: the most settled status among them.
    static func summary(_ tracks: [LibraryTrack]) -> TrackStatusBadge? {
        tracks.compactMap { from(syncID: $0.syncID, status: $0.status) }.max()
    }
}
