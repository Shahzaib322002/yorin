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
