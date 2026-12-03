import Foundation
import MangaData

/// J2K's endless Recents (`RecentsPresenter`'s paging): history and updates load a page at a
/// time as the list's end appears. Raw rows accumulate and `RecentsLogic` groups them again,
/// so a manga's day (or week, or series) split across two pages becomes one row.
enum RecentsPaging {
    /// Rows per extra page.
    static let pageSize = 100
    /// Rows of the first load: enough for the grouped view's blocks without paging.
    static let firstPage = 300

    /// One paged list (history or updates): the rows loaded so far, and whether more exist.
    struct Stream<Entry: Identifiable & Sendable>: Sendable where Entry.ID: Sendable {
        var entries: [Entry] = []
        var hasMore = false

        /// Takes a full reload of `limit` rows from the start.
        mutating func replace(with page: [Entry], limit: Int) {
            entries = page
            hasMore = page.count >= limit
        }

        /// Adds the page after the loaded rows. Rows already there (offsets shift when rows
        /// are added at the top meanwhile) are not added twice.
        mutating func append(_ page: [Entry], limit: Int) {
            let known = Set(entries.map(\.id))
            entries += page.filter { !known.contains($0.id) }
            hasMore = page.count >= limit
        }

        /// How many rows a reload asks for: everything loaded so far, so pulling to refresh or
        /// marking a chapter read keeps the list as deep as it was.
        var reloadLimit: Int {
            max(RecentsPaging.firstPage, entries.count)
        }
    }

    /// Which lists the view type pages: history and updates show their own; the all view (and
    /// a search in the grouped one, which shows the same list) needs both. The grouped view's
    /// blocks are fixed-size and come from the first page.
    static func pagedStreams(type: RecentsViewType, query: String) -> (history: Bool, updates: Bool) {
        switch type {
        case .history: (true, false)
        case .updates: (false, true)
        case .all: (true, true)
        case .grouped: query.isEmpty ? (false, false) : (true, true)
        }
    }

    /// The oldest time down to which every paged list is fully loaded, for views mixing them
    /// (all): a row older than this might still be outranked by one on a page not loaded yet,
    /// so it waits. 0 when nothing is left to load.
    static func completeAfter(history: Stream<HistoryEntry>, updates: Stream<UpdateEntry>) -> Millis {
        let frontiers = [
            history.hasMore ? history.entries.last?.history.lastRead : nil,
            updates.hasMore ? updates.entries.last?.chapter.dateFetch : nil,
        ]
        return frontiers.compactMap(\.self).max() ?? 0
    }

    /// Which list to extend next for a mixed view: the one whose frontier is newest, as it is
    /// what holds the others back.
    static func nextStream(
        history: Stream<HistoryEntry>,
        updates: Stream<UpdateEntry>,
        type: RecentsViewType,
        query: String
    ) -> (history: Bool, updates: Bool) {
        let paged = pagedStreams(type: type, query: query)
        let wantsHistory = paged.history && history.hasMore
        let wantsUpdates = paged.updates && updates.hasMore
        guard wantsHistory, wantsUpdates else { return (wantsHistory, wantsUpdates) }
        let historyFrontier = history.entries.last?.history.lastRead ?? .max
        let updatesFrontier = updates.entries.last?.chapter.dateFetch ?? .max
        return historyFrontier >= updatesFrontier ? (true, false) : (false, true)
    }
}
