import Foundation

/// How one source's search stands, for ordering the rows of the global search.
public enum NovelSearchStanding: Sendable, Equatable {
    case loading
    case results
    /// A browser check that did not pass by itself: the row asks for a quick check.
    case needsCheck
    /// Any other failure: a compact "Couldn't search" line with Retry.
    case failed
    case empty
}

public enum NovelSearchOrder {
    /// The source ids in row order: sources with results first (in the order their answers arrived), then those still
    /// loading, then those needing a check, then other failures, and last the ones with no results. Ties keep the
    /// installed order. `arrival` lists the ids in the order the answers came in.
    public static func order(
        _ rows: [(id: Int64, standing: NovelSearchStanding)],
        arrival: [Int64]
    ) -> [Int64] {
        func rank(_ standing: NovelSearchStanding) -> Int {
            switch standing {
            case .results: 0
            case .loading: 1
            case .needsCheck: 2
            case .failed: 3
            case .empty: 4
            }
        }
        func arrived(_ id: Int64) -> Int {
            arrival.firstIndex(of: id) ?? Int.max
        }
        return rows.enumerated().sorted { first, second in
            let (left, right) = (first.element, second.element)
            if rank(left.standing) != rank(right.standing) {
                return rank(left.standing) < rank(right.standing)
            }
            if left.standing == .results, arrived(left.id) != arrived(right.id) {
                return arrived(left.id) < arrived(right.id)
            }
            return first.offset < second.offset
        }.map(\.element.id)
    }
}
