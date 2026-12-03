import Foundation
import MangaCore
import MangaData

/// J2K's library update restrictions (`PreferenceValues.kt`), plus this app's tracker rule.
enum UpdateRestriction: String, CaseIterable, Identifiable {
    case completed = "manga_ongoing"
    case hasUnread = "manga_fully_read"
    case notStarted = "manga_started"
    /// Not J2K's: series marked completed or dropped on a tracker.
    case trackerFinished = "manga_tracker_finished"

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .completed: "Skip completed series"
        case .hasUnread: "Skip series with unread chapters"
        case .notStarted: "Skip series not started"
        case .trackerFinished: "Skip completed or dropped on a tracker"
        }
    }
}

/// Why a library update leaves a series alone. Cases are in precedence order: a series skipped
/// for several reasons is listed under the first.
enum LibraryUpdateSkipReason: Int, CaseIterable, Comparable, Identifiable, Sendable {
    /// Updating one category, and the series is not in it.
    case outsideCategory
    case excludedCategory
    case notIncluded
    case completed
    case trackerFinished
    case hasUnread
    case notStarted
    case onlyFetchOnce

    var id: Self {
        self
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var title: String {
        switch self {
        case .outsideCategory: "Other categories"
        case .excludedCategory: "Excluded category"
        case .notIncluded: "Not in included categories"
        case .completed: "Completed"
        case .trackerFinished: "Completed or dropped on a tracker"
        case .hasUnread: "Has unread chapters"
        case .notStarted: "Not started"
        case .onlyFetchOnce: "Never updated"
        }
    }

    var explanation: String {
        switch self {
        case .outsideCategory: "Not in the category being updated."
        case .excludedCategory: "In a category excluded from library updates. Exclusions win over inclusions."
        case .notIncluded: "Library updates only check the categories you included, and these are in none of them."
        case .completed: "The source lists these as completed, so no new chapters are expected."
        case .trackerFinished: "You marked these completed or dropped on a tracker."
        case .hasUnread: "These still have unread chapters."
        case .notStarted: "You haven't started reading these."
        case .onlyFetchOnce: "Set to never update. Use \"Always update\" on a series to check it again."
        }
    }

    /// The restriction that causes this skip, if it is one of the switchable restrictions.
    var restriction: UpdateRestriction? {
        switch self {
        case .completed: .completed
        case .trackerFinished: .trackerFinished
        case .hasUnread: .hasUnread
        case .notStarted: .notStarted
        default: nil
        }
    }
}

enum LibraryUpdateDecision: Hashable, Sendable {
    case willUpdate
    case skipped(LibraryUpdateSkipReason)

    var skipReason: LibraryUpdateSkipReason? {
        if case let .skipped(reason) = self {
            return reason
        }
        return nil
    }
}

/// Everything that decides which series a library update checks, with categories as this
/// device's row IDs (0 is the default category).
struct LibraryUpdateRules: Hashable, Sendable {
    var restrictions: Set<String> = []
    /// With any included, only series in them are checked.
    var includedCategories: Set<Int64> = []
    /// Series in any of these are never checked, even when also in an included one.
    var excludedCategories: Set<Int64> = []
    /// Updating one category (pull to refresh in it): only its series, ignoring include and
    /// exclude, as J2K does.
    var categoryID: Int64?

    func restricts(_ restriction: UpdateRestriction) -> Bool {
        restrictions.contains(restriction.rawValue)
    }
}

extension LibraryUpdateLogic {
    /// Whether a library update checks `item`, and if not, the first reason why.
    /// `trackStatus` is the series' tracker status summary (`TrackStatusBadge.summary`).
    static func decision(
        for item: LibraryManga,
        rules: LibraryUpdateRules,
        trackStatus: TrackStatusBadge? = nil
    ) -> LibraryUpdateDecision {
        let categories = item.categoryIDs.isEmpty ? [CategoryRecord.defaultID] : item.categoryIDs
        if let categoryID = rules.categoryID {
            guard categories.contains(categoryID) else { return .skipped(.outsideCategory) }
        } else {
            if categories.contains(where: rules.excludedCategories.contains) {
                return .skipped(.excludedCategory)
            }
            if !rules.includedCategories.isEmpty, !categories.contains(where: rules.includedCategories.contains) {
                return .skipped(.notIncluded)
            }
        }
        if rules.restricts(.completed), item.manga.status == MangaStatus.completed.rawValue {
            return .skipped(.completed)
        }
        if rules.restricts(.trackerFinished), trackStatus == .completed || trackStatus == .dropped {
            return .skipped(.trackerFinished)
        }
        if rules.restricts(.hasUnread), item.unread > 0 {
            return .skipped(.hasUnread)
        }
        if rules.restricts(.notStarted), item.totalChapters > 0, item.read == 0 {
            return .skipped(.notStarted)
        }
        if item.manga.updateStrategy == UpdateStrategy.onlyFetchOnce.rawValue, item.manga.initialized {
            return .skipped(.onlyFetchOnce)
        }
        return .willUpdate
    }

    /// Library entries to update under `rules`; `tracks` are the library's tracker entries.
    static func candidates(
        _ items: [LibraryManga],
        rules: LibraryUpdateRules,
        tracks: [Int64: [LibraryTrack]] = [:]
    ) -> [LibraryManga] {
        items.filter { item in
            decision(for: item, rules: rules, trackStatus: TrackStatusBadge.summary(tracks[item.id] ?? []))
                == .willUpdate
        }
    }

    /// Library entries to update, honouring J2K's manga restrictions and "only fetch once".
    static func candidates(
        _ items: [LibraryManga],
        restrictions: Set<String>,
        categoryID: Int64? = nil
    ) -> [LibraryManga] {
        candidates(items, rules: LibraryUpdateRules(restrictions: restrictions, categoryID: categoryID))
    }
}
