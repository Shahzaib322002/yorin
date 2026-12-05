import Foundation
import MangaData

/// The library's sort (the Display sheet).
enum MediaLibrarySort: String, CaseIterable, Identifiable {
    case title
    case lastWatched
    case dateAdded
    case newEpisodes

    var id: String {
        rawValue
    }

    var label: String {
        switch self {
        case .title: "Title"
        case .lastWatched: "Last watched"
        case .dateAdded: "Date added"
        case .newEpisodes: "New episodes"
        }
    }

    /// Titles A–Z, most recently watched, most recently added, or most new episodes first; `reversed` flips it.
    func sorted(_ items: [MediaLibraryItem], reversed: Bool) -> [MediaLibraryItem] {
        let byTitle = { (lhs: MediaLibraryItem, rhs: MediaLibraryItem) in
            lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
        let ordered = items.sorted { lhs, rhs in
            switch self {
            case .title:
                byTitle(lhs, rhs)
            case .lastWatched where lhs.lastSeen != rhs.lastSeen:
                lhs.lastSeen > rhs.lastSeen
            case .dateAdded where lhs.dateAdded != rhs.dateAdded:
                lhs.dateAdded > rhs.dateAdded
            case .newEpisodes where lhs.newEpisodes != rhs.newEpisodes:
                lhs.newEpisodes > rhs.newEpisodes
            default:
                byTitle(lhs, rhs)
            }
        }
        return reversed ? ordered.reversed() : ordered
    }
}

/// The Display sheet's settings, in `UserDefaults`.
enum MediaLibraryDisplayKeys {
    static let sort = "pref_media_library_sort"
    static let reversed = "pref_media_library_sort_reversed"
    static let continueWatching = "pref_media_library_continue"
    static let counts = "pref_media_library_counts"

    /// Library's Source filter (`LibrarySourceFilter.rawValue`), one per mode.
    static func source(_ mode: MediaMode) -> String {
        "pref_media_library_source_\(mode.rawValue)"
    }
}

/// A category's check in the categories sheet for the selected titles.
enum MediaCategoryCheck: Hashable {
    case on
    case off
    /// Some of the titles have it; left alone unless tapped.
    case mixed

    /// A tap sets a dash or off on, and on off.
    var tapped: MediaCategoryCheck {
        self == .on ? .off : .on
    }
}

/// The three-state categories sheet: what each category shows for the selected titles, and the titles' new
/// categories once it closes.
enum MediaCategorySelection {
    static func checks(categories: [Int64], items: [MediaLibraryItem]) -> [Int64: MediaCategoryCheck] {
        var result: [Int64: MediaCategoryCheck] = [:]
        for category in categories {
            let having = items.count { $0.categoryIDs.contains(category) }
            result[category] = having == 0 ? .off : having == items.count ? .on : .mixed
        }
        return result
    }

    /// Each title's categories after the sheet: checked ones added, unchecked removed, dashes left as they were. Only
    /// titles whose categories change are returned.
    static func apply(_ checks: [Int64: MediaCategoryCheck], to items: [MediaLibraryItem]) -> [Int64: [Int64]] {
        var result: [Int64: [Int64]] = [:]
        for item in items {
            var categories = item.categoryIDs
            for (category, check) in checks.sorted(by: { $0.key < $1.key }) {
                switch check {
                case .on where !categories.contains(category): categories.append(category)
                case .off: categories.removeAll { $0 == category }
                default: break
                }
            }
            if Set(categories) != Set(item.categoryIDs) {
                result[item.id] = categories
            }
        }
        return result
    }
}

enum MediaCategoryNames {
    /// The trimmed name, or nil when it's empty or another category already has it (ignoring case).
    static func validated(_ name: String, existing: [MediaCategoryRecord], excluding id: Int64? = nil) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let taken = existing.contains { category in
            category.id != id && category.name.compare(trimmed, options: .caseInsensitive) == .orderedSame
        }
        return taken ? nil : trimmed
    }
}

extension AppDatabase {
    /// Marks every episode of these titles watched or unwatched.
    func setAllSeen(mediaIDs: [Int64], _ seen: Bool) async throws {
        for id in mediaIDs {
            let episodes = try await episodes(mediaID: id).filter { $0.seen != seen }.compactMap(\.id)
            if !episodes.isEmpty {
                try await setSeen(episodeIDs: episodes, seen)
            }
        }
    }
}
