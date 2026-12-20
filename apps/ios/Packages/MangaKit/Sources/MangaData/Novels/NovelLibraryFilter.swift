import Foundation

public enum NovelLibrarySort: String, CaseIterable, Sendable {
    case title, lastRead, dateAdded, unread

    public var label: String {
        switch self {
        case .title: "Title"
        case .lastRead: "Last read"
        case .dateAdded: "Date added"
        case .unread: "Unread chapters"
        }
    }
}

/// What the Novels library shows: filter chips (kinds, downloaded, unread), a category, a search text and a sort.
public struct NovelLibraryFilter: Equatable, Sendable {
    /// Empty means every kind.
    public var kinds: Set<NovelKind> = []
    public var downloadedOnly = false
    public var unreadOnly = false
    /// `nil`: every category.
    public var categoryID: Int64?
    public var query = ""
    public var sort: NovelLibrarySort = .title

    public init() {}

    public var isActive: Bool {
        !kinds.isEmpty || downloadedOnly || unreadOnly || categoryID != nil || !query.isEmpty
    }

    /// `downloaded` holds the novels with a downloaded chapter; imported books count as downloaded (they are whole on
    /// the device).
    public func apply(
        to items: [LibraryNovel],
        downloaded: Set<Int64>,
        localSourceID: Int64
    ) -> [LibraryNovel] {
        let text = query.trimmingCharacters(in: .whitespaces)
        let filtered = items.filter { item in
            if !kinds.isEmpty, !kinds.contains(item.novel.kind) {
                return false
            }
            if unreadOnly, item.unread == 0 {
                return false
            }
            if downloadedOnly, !downloaded.contains(item.id), item.novel.sourceID != localSourceID,
               !NovelBookSources.contains(item.novel.sourceID) {
                return false
            }
            if let categoryID, !item.categoryIDs.contains(categoryID) {
                return false
            }
            if !text.isEmpty,
               ![item.novel.title, item.novel.author ?? ""].contains(where: {
                   $0.localizedCaseInsensitiveContains(text)
               }) {
                return false
            }
            return true
        }
        func byTitle(_ lhs: LibraryNovel, _ rhs: LibraryNovel) -> Bool {
            lhs.novel.title.localizedCaseInsensitiveCompare(rhs.novel.title) == .orderedAscending
        }
        return filtered.sorted { lhs, rhs in
            switch sort {
            case .title: byTitle(lhs, rhs)
            case .lastRead: lhs.lastRead == rhs.lastRead ? byTitle(lhs, rhs) : lhs.lastRead > rhs.lastRead
            case .dateAdded:
                lhs.novel.dateAdded == rhs.novel.dateAdded ? byTitle(lhs, rhs) : lhs.novel.dateAdded > rhs.novel
                    .dateAdded
            case .unread: lhs.unread == rhs.unread ? byTitle(lhs, rhs) : lhs.unread > rhs.unread
            }
        }
    }
}

/// Which novels a library update (or one category's update) refreshes: the ones with a plugin source, that is web and
/// light novels. Books, imported files and tracker imports have nothing to fetch.
public enum NovelLibraryUpdate {
    /// `categoryID` nil: the whole library. `trackerSourceID` is the source of novels imported from a tracker.
    public static func candidates(
        in items: [LibraryNovel],
        categoryID: Int64? = nil,
        trackerSourceID: Int64
    ) -> [NovelRecord] {
        items.filter { item in
            if let categoryID, !item.categoryIDs.contains(categoryID) {
                return false
            }
            return item.novel.filePath == nil && item.novel.sourceID != trackerSourceID
                && (item.novel.kind == .web || item.novel.kind == .light)
        }.map(\.novel)
    }

    /// "5 new chapters in 2 novels", "Nothing new", with the failures counted: the line the library shows when done.
    public static func summary(newChapters: [Int], failed: Int) -> String {
        let fresh = newChapters.filter { $0 > 0 }
        var line = fresh.isEmpty ? "Nothing new" : "\(fresh.reduce(0, +)) new "
            + "\(fresh.reduce(0, +) == 1 ? "chapter" : "chapters") in \(fresh.count) "
            + "\(fresh.count == 1 ? "novel" : "novels")"
        if failed > 0 {
            line += " \u{B7} \(failed) couldn't update"
        }
        return line
    }

    /// A random novel to open: one that is started and not finished first, then unread ones, then any. `random` picks
    /// an index below its argument (injectable for tests).
    public static func surprise(
        in items: [LibraryNovel],
        random: (Int) -> Int = { Int.random(in: 0 ..< $0) }
    ) -> LibraryNovel? {
        let started = items.filter { $0.readCount > 0 && $0.unread > 0 }
        let unread = items.filter { $0.unread > 0 }
        for pool in [started, unread, items] where !pool.isEmpty {
            return pool[min(pool.count - 1, max(0, random(pool.count)))]
        }
        return nil
    }
}
