import Foundation
import Observation

/// The fixed Discover rows; each installed source adds a "Latest" row with the id `source:<sourceId>`. The ids match
/// Android's so a future settings sync can share them.
enum DiscoverRow: String, CaseIterable, Sendable {
    case featured
    case continueWatching = "continue"
    case trending
    case season
    case airingToday = "airing_today"
    case because
    case popular
    case topRated = "top_rated"
    case genres

    var title: String {
        switch self {
        case .featured: "Featured"
        case .continueWatching: "Continue watching"
        case .trending: "Trending now"
        case .season: "This season"
        case .airingToday: "Airing today"
        case .because: "Because you watched"
        case .popular: "Popular"
        case .topRated: "Top rated"
        case .genres: "Genres"
        }
    }

    /// The rows that are one AniList browse query.
    static let catalogRows: [DiscoverRow] = [.trending, .season, .popular, .topRated]
}

/// Order and visibility of Discover rows, as the user arranged them in Edit Discover.
enum DiscoverLayout {
    static let sourcePrefix = "source:"

    static let defaultOrder = DiscoverRow.allCases.map(\.rawValue)

    static func sourceRowID(_ sourceID: Int64) -> String {
        "\(sourcePrefix)\(sourceID)"
    }

    static func sourceID(of rowID: String) -> Int64? {
        guard rowID.hasPrefix(sourcePrefix) else { return nil }
        return Int64(rowID.dropFirst(sourcePrefix.count))
    }

    /// Every `available` row in the stored order. Rows the user never placed (new sources, rows added in an update)
    /// go where the default order puts them relative to their neighbours, or at the end; rows that are gone drop out.
    static func ordered(stored: [String], available: [String]) -> [String] {
        var known: [String] = []
        for id in stored where available.contains(id) && !known.contains(id) {
            known.append(id)
        }
        for id in available where !known.contains(id) {
            let defaultIndex = defaultOrder.firstIndex(of: id)
            if defaultIndex == 0 {
                known.insert(id, at: 0)
            } else if let defaultIndex,
                      let before = defaultOrder[..<defaultIndex].last(where: { known.contains($0) }),
                      let position = known.firstIndex(of: before) {
                known.insert(id, at: position + 1)
            } else {
                known.append(id)
            }
        }
        return known
    }

    /// What Discover shows, top to bottom.
    static func visible(stored: [String], hidden: Set<String>, available: [String]) -> [String] {
        ordered(stored: stored, available: available).filter { !hidden.contains($0) }
    }

    static func move(_ order: [String], from source: IndexSet, to destination: Int) -> [String] {
        var result = order
        result.move(fromOffsets: source, toOffset: destination)
        return result
    }

    static func toggle(_ hidden: Set<String>, _ id: String) -> Set<String> {
        hidden.contains(id) ? hidden.subtracting([id]) : hidden.union([id])
    }

    static func encode(_ order: [String]) -> String {
        order.joined(separator: ",")
    }

    static func decode(_ raw: String) -> [String] {
        raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// Discover's settings and one-time flags, in the user defaults under Android's names.
@MainActor
@Observable
final class DiscoverPreferences {
    static let shared = DiscoverPreferences()

    enum Keys {
        static let order = "pref_discover_order"
        static let hidden = "pref_discover_hidden"
        static let adult = "pref_discover_adult"
        static let browseSegment = "pref_discover_browse_segment"
        static let scheduleLibraryOnly = "pref_schedule_library_only"
        static let reminders = "schedule_reminders"
        static let onboarded = "media_onboarded"
        static let chipCoachShown = "media_chip_coach"
    }

    /// Row ids; empty means the default order.
    var order: [String] {
        didSet { defaults.set(DiscoverLayout.encode(order), forKey: Keys.order) }
    }

    var hidden: Set<String> {
        didSet { defaults.set(hidden.sorted(), forKey: Keys.hidden) }
    }

    /// AniList's adult titles in Discover, Schedule and search; off unless turned on.
    var adult: Bool {
        didSet { defaults.set(adult, forKey: Keys.adult) }
    }

    /// 0 = Discover, 1 = Sources in Browse.
    var browseSegment: Int {
        didSet { defaults.set(browseSegment, forKey: Keys.browseSegment) }
    }

    /// Schedule's "My library" filter.
    var scheduleLibraryOnly: Bool {
        didSet { defaults.set(scheduleLibraryOnly, forKey: Keys.scheduleLibraryOnly) }
    }

    /// `anilistId:episode` of each episode with a reminder.
    var reminders: Set<String> {
        didSet { defaults.set(reminders.sorted(), forKey: Keys.reminders) }
    }

    var onboarded: Bool {
        didSet { defaults.set(onboarded, forKey: Keys.onboarded) }
    }

    var chipCoachShown: Bool {
        didSet { defaults.set(chipCoachShown, forKey: Keys.chipCoachShown) }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        order = DiscoverLayout.decode(defaults.string(forKey: Keys.order) ?? "")
        hidden = Set(defaults.stringArray(forKey: Keys.hidden) ?? [])
        adult = defaults.bool(forKey: Keys.adult)
        browseSegment = defaults.integer(forKey: Keys.browseSegment)
        scheduleLibraryOnly = defaults.bool(forKey: Keys.scheduleLibraryOnly)
        reminders = Set(defaults.stringArray(forKey: Keys.reminders) ?? [])
        onboarded = defaults.bool(forKey: Keys.onboarded)
        chipCoachShown = defaults.bool(forKey: Keys.chipCoachShown)
    }

    func resetLayout() {
        order = []
        hidden = []
        defaults.removeObject(forKey: Keys.order)
        defaults.removeObject(forKey: Keys.hidden)
    }
}
