import Foundation

/// The show page's "Download…" menu for anime and TV, like manga's: which episodes each choice queues. Episodes come
/// in watching order (season, then number); the result keeps that order, so the queue downloads them in it.
public enum EpisodeBulkDownload: String, CaseIterable, Sendable {
    case next5
    case next10
    case unwatched
    case all

    public var title: String {
        switch self {
        case .next5: "Next 5"
        case .next10: "Next 10"
        case .unwatched: "All unwatched"
        case .all: "All"
        }
    }

    /// One episode as the choice sees it.
    public struct Entry: Equatable, Sendable {
        public var id: Int64
        public var seen: Bool
        /// Downloaded or already in the queue: never queued twice.
        public var downloaded: Bool

        public init(id: Int64, seen: Bool, downloaded: Bool = false) {
            self.id = id
            self.seen = seen
            self.downloaded = downloaded
        }
    }

    /// The episodes to queue, in order.
    ///
    /// - Next 5 / Next 10: the unwatched episodes after the last watched one (from the start when none is), the
    ///   next N to watch; the ones already downloaded count toward N but aren't queued again.
    /// - All unwatched: every unwatched episode.
    /// - All: every episode.
    public func episodes(_ entries: [Entry]) -> [Int64] {
        let chosen: ArraySlice<Entry> = switch self {
        case .next5: Self.upNext(entries).prefix(5)
        case .next10: Self.upNext(entries).prefix(10)
        case .unwatched: ArraySlice(entries.filter { !$0.seen })
        case .all: ArraySlice(entries)
        }
        return chosen.filter { !$0.downloaded }.map(\.id)
    }

    /// The unwatched episodes after the last watched one.
    static func upNext(_ entries: [Entry]) -> [Entry] {
        let start = entries.lastIndex(where: \.seen).map { $0 + 1 } ?? 0
        return entries[start...].filter { !$0.seen }
    }

    /// "Download selected": the picked episodes in watching order, skipping the downloaded ones.
    public static func selected(_ ids: Set<Int64>, from entries: [Entry]) -> [Int64] {
        entries.filter { ids.contains($0.id) && !$0.downloaded }.map(\.id)
    }
}
