import Foundation

/// The Anime and Movies & TV library's sort (Display sheet > Sort).
public enum MediaLibrarySort: String, CaseIterable, Identifiable, Sendable {
    case title
    case lastWatched
    case dateAdded
    case newEpisodes
    case unwatched

    public var id: String {
        rawValue
    }

    public var label: String {
        switch self {
        case .title: "Title"
        case .lastWatched: "Last watched"
        case .dateAdded: "Date added"
        case .newEpisodes: "New episodes"
        case .unwatched: "Unwatched episodes"
        }
    }

    /// What a sort reads from a title.
    public struct Fields: Sendable {
        public var title: String
        public var lastSeen: Int64
        public var dateAdded: Int64
        public var newEpisodes: Int
        public var unseen: Int

        public init(title: String, lastSeen: Int64, dateAdded: Int64, newEpisodes: Int, unseen: Int) {
            self.title = title
            self.lastSeen = lastSeen
            self.dateAdded = dateAdded
            self.newEpisodes = newEpisodes
            self.unseen = unseen
        }
    }

    /// Titles A-Z, most recently watched, most recently added, most new episodes or most unwatched episodes first;
    /// ties fall back to A-Z. `reversed` flips the whole order.
    public func sorted<T>(_ items: [T], reversed: Bool, fields: (T) -> Fields) -> [T] {
        let keyed = items.map { (item: $0, fields: fields($0)) }
        let byTitle = { (lhs: Fields, rhs: Fields) in
            lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
        let ordered = keyed.sorted { lhs, rhs in
            let (left, right) = (lhs.fields, rhs.fields)
            switch self {
            case .title:
                return byTitle(left, right)
            case .lastWatched where left.lastSeen != right.lastSeen:
                return left.lastSeen > right.lastSeen
            case .dateAdded where left.dateAdded != right.dateAdded:
                return left.dateAdded > right.dateAdded
            case .newEpisodes where left.newEpisodes != right.newEpisodes:
                return left.newEpisodes > right.newEpisodes
            case .unwatched where left.unseen != right.unseen:
                return left.unseen > right.unseen
            default:
                return byTitle(left, right)
            }
        }.map(\.item)
        return reversed ? ordered.reversed() : ordered
    }
}

/// How the library lays its titles out (Display sheet > Layout).
public enum MediaLibraryLayout: String, CaseIterable, Identifiable, Sendable {
    case compactGrid
    case comfortableGrid
    case coverOnlyGrid
    case list

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .compactGrid: "Compact grid"
        case .comfortableGrid: "Comfortable grid"
        case .coverOnlyGrid: "Cover-only grid"
        case .list: "List"
        }
    }

    public var isGrid: Bool {
        self != .list
    }
}

/// How the library shows its categories: one at a time under tabs, or all in one scrolling list under headers.
public enum MediaLibraryCategoryLayout: String, CaseIterable, Identifiable, Sendable {
    case tabs
    case sections

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .tabs: "Tabs"
        case .sections: "Sections"
        }
    }
}

/// The Display sheet's settings in `UserDefaults`: one set per mode (`anime`, `moviesTV`). The values that were global
/// before (sort, reverse, Continue watching, counts) become the starting value of both modes.
public enum MediaLibraryDisplaySettings {
    public enum Setting: String, CaseIterable, Sendable {
        case sort, reversed, continueWatching, counts
        case layout, gridSize, unwatchedBadge, downloadedBadge, languageBadge, categoryLayout

        /// The key the setting had while it was one value for every mode; nil for settings added with per-mode keys.
        var legacyKey: String? {
            switch self {
            case .sort: "pref_media_library_sort"
            case .reversed: "pref_media_library_sort_reversed"
            case .continueWatching: "pref_media_library_continue"
            case .counts: "pref_media_library_counts"
            default: nil
            }
        }
    }

    public static let defaultGridSize = 1.0
    /// The manga library's grid size range.
    public static let gridSizeRange: ClosedRange<Double> = 0.6 ... 2

    public static func key(_ setting: Setting, mode: String) -> String {
        "pref_media_library_\(setting.rawValue)_\(mode)"
    }

    /// Copies each old global value to the modes that have none yet. Safe to run on every launch.
    public static func migrate(defaults: UserDefaults = .standard, modes: [String]) {
        for setting in Setting.allCases {
            guard let legacy = setting.legacyKey, let value = defaults.object(forKey: legacy) else { continue }
            for mode in modes where defaults.object(forKey: key(setting, mode: mode)) == nil {
                defaults.set(value, forKey: key(setting, mode: mode))
            }
        }
    }

    /// How many covers a row holds: SwiftUI's adaptive grid fits as many as the minimum width allows.
    public static func itemsPerRow(
        gridSize: Double,
        width: Double,
        coverScale: Double = 1,
        base: Double = 120,
        spacing: Double = 10
    ) -> Int {
        let minimum = base * coverScale * max(0.5, min(gridSize, 3))
        guard width > 0, minimum > 0 else { return 1 }
        return max(1, Int(((width + spacing) / (minimum + spacing)).rounded(.down)))
    }
}
