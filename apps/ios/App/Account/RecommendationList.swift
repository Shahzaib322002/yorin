import Foundation
import YorinAccount

/// The type filters of Settings › Friends › For you.
enum RecommendationFilter: String, CaseIterable, Identifiable {
    case all, anime, manga, moviesTV, books

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .all: "All"
        case .anime: "Anime"
        case .manga: "Manga"
        case .moviesTV: "Movies & TV"
        case .books: "Books"
        }
    }

    /// The type a recommendation falls under (never `.all`).
    static func type(of recommendation: AccountRecommendation) -> RecommendationFilter {
        switch recommendation.kind {
        case "anime": .anime
        case "movie", "tv": .moviesTV
        case "book", "novel": .books
        default: .manga
        }
    }
}

/// The "For you" list as the screen shows it: counts per filter, then "New" (unseen) and "Earlier", each newest
/// first. Pure, so grouping, sorting, filtering and counts are tested without a screen.
struct RecommendationList: Equatable {
    var counts: [RecommendationFilter: Int]
    var new: [AccountRecommendation]
    var earlier: [AccountRecommendation]

    /// The chips to show: "All", then every type that has something.
    var filters: [RecommendationFilter] {
        RecommendationFilter.allCases.filter { $0 == .all || (counts[$0] ?? 0) > 0 }
    }

    var isEmpty: Bool {
        new.isEmpty && earlier.isEmpty
    }

    init(_ inbox: [AccountRecommendation], filter: RecommendationFilter = .all, dismissed: Set<String> = []) {
        let kept = inbox.filter { !dismissed.contains($0.id) }
        var counts: [RecommendationFilter: Int] = [.all: kept.count]
        for recommendation in kept {
            counts[RecommendationFilter.type(of: recommendation), default: 0] += 1
        }
        self.counts = counts
        let shown = kept
            .filter { filter == .all || RecommendationFilter.type(of: $0) == filter }
            .sorted { Self.newer($0, $1) }
        new = shown.filter { !$0.seen }
        earlier = shown.filter(\.seen)
    }

    /// Newest first; the id breaks ties so the order is stable.
    private static func newer(_ lhs: AccountRecommendation, _ rhs: AccountRecommendation) -> Bool {
        let (x, y) = (lhs.createdAt ?? .distantPast, rhs.createdAt ?? .distantPast)
        return x == y ? lhs.id < rhs.id : x > y
    }
}

/// Recommendations the user swiped away on this device. The backend has no delete or hide for a recommendation, so
/// the ids are kept here; a dismissed one is also marked seen.
enum DismissedRecommendations {
    static let key = "account_dismissed_recommendations"

    static func load(_ defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    static func add(_ id: String, _ defaults: UserDefaults = .standard) {
        defaults.set(load(defaults).union([id]).sorted(), forKey: key)
    }
}
