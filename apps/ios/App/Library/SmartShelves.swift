import Foundation
import MangaData

/// The library's automatic, read-only shelves: rows of series picked by how far along they are.
/// Each is a library section, so it is shown, hidden and ordered on the sections page.
enum SmartShelf: String, CaseIterable, Sendable {
    case caughtUp
    case newChapters
    case untouched
    case almostFinished

    /// The section showing this shelf.
    var section: LibrarySection {
        switch self {
        case .caughtUp: .caughtUp
        case .newChapters: .newChapters
        case .untouched: .untouched
        case .almostFinished: .almostFinished
        }
    }
}

enum SmartShelfLogic {
    static let day: Millis = 86_400_000
    /// Series not opened for this long are "untouched".
    static let untouchedDays = 30
    /// The share of chapters read that makes a series "almost finished".
    static let almostFinishedShare = 0.8
    static let limit = 20

    static func matches(_ item: LibraryManga, _ shelf: SmartShelf, now: Millis) -> Bool {
        switch shelf {
        case .caughtUp:
            return item.totalChapters > 0 && item.read > 0 && item.unread == 0
        case .newChapters:
            // Started, with chapters that arrived after the last read.
            return item.lastRead > 0 && item.unread > 0 && item.latestFetch > item.lastRead
        case .untouched:
            // Chapters left and nothing read for a month; never-started series count from when
            // they were added.
            let since = item.lastRead > 0 ? item.lastRead : item.manga.dateAdded
            return item.unread > 0 && since > 0 && now - since >= Millis(untouchedDays) * day
        case .almostFinished:
            return item.unread > 0 && item.totalChapters > 0 && share(item) >= almostFinishedShare
        }
    }

    static func share(_ item: LibraryManga) -> Double {
        item.totalChapters > 0 ? Double(item.read) / Double(item.totalChapters) : 0
    }

    /// The shelf's series, in the order that suits it, at most `limit`.
    static func items(_ items: [LibraryManga], _ shelf: SmartShelf, now: Millis, limit: Int = limit) -> [LibraryManga] {
        let matching = items.filter { matches($0, shelf, now: now) }
        let sorted: [LibraryManga] = switch shelf {
        case .caughtUp: matching.sorted { $0.lastRead > $1.lastRead }
        case .newChapters: matching.sorted { $0.latestFetch > $1.latestFetch }
        // The longest forgotten first.
        case .untouched: matching.sorted { lastTouched($0) < lastTouched($1) }
        // The closest to the end first.
        case .almostFinished: matching.sorted { share($0) != share($1) ? share($0) > share($1) : $0.unread < $1.unread }
        }
        return Array(sorted.prefix(limit))
    }

    private static func lastTouched(_ item: LibraryManga) -> Millis {
        item.lastRead > 0 ? item.lastRead : item.manga.dateAdded
    }
}
