import Foundation

/// Titles removed from Continue watching with the X. Removing hides the title only there (history, progress and the
/// library keep everything) and remembers when; watching it again after that brings it back.
public struct ContinueWatchingHides: Codable, Equatable, Sendable {
    /// Media id → when it was hidden (ms since 1970).
    public private(set) var hiddenAt: [Int64: Int64]

    /// At most this many are kept; the oldest go first (they have long been watched past or forgotten).
    public static let limit = 500

    public init(hiddenAt: [Int64: Int64] = [:]) {
        self.hiddenAt = hiddenAt
    }

    public mutating func hide(_ mediaID: Int64, at ms: Int64) {
        hiddenAt[mediaID] = ms
        if hiddenAt.count > Self.limit {
            let oldest = hiddenAt.sorted { $0.value < $1.value }.prefix(hiddenAt.count - Self.limit)
            for (id, _) in oldest {
                hiddenAt[id] = nil
            }
        }
    }

    public mutating func unhide(_ mediaID: Int64) {
        hiddenAt[mediaID] = nil
    }

    /// Hidden unless it was watched after being hidden.
    public func isHidden(_ mediaID: Int64, lastWatched: Int64) -> Bool {
        guard let at = hiddenAt[mediaID] else { return false }
        return lastWatched <= at
    }

    /// The items still shown, in order.
    public func visible<Item>(
        _ items: [Item],
        mediaID: (Item) -> Int64,
        lastWatched: (Item) -> Int64
    ) -> [Item] {
        guard !hiddenAt.isEmpty else { return items }
        return items.filter { !isHidden(mediaID($0), lastWatched: lastWatched($0)) }
    }

    /// Drops hides that no longer hide anything (the title was watched again), so the list stays small.
    public mutating func prune(lastWatched: [Int64: Int64]) {
        for (id, at) in hiddenAt {
            if let watched = lastWatched[id], watched > at {
                hiddenAt[id] = nil
            }
        }
    }
}
