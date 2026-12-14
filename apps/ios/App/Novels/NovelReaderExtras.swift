import Foundation
import MangaData
import NovelCore
import Observation

/// The tabs of the reader's sheet.
enum NovelReaderSheetTab: String, CaseIterable, Identifiable {
    case contents, bookmarks, highlights

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .contents: "Contents"
        case .bookmarks: "Bookmarks"
        case .highlights: "Highlights"
        }
    }
}

/// What the title page asks the reader to do when it opens (its "Your reading" rows open the sheet at a tab).
@MainActor
enum NovelReaderLaunch {
    static var sheet: NovelReaderSheetTab?

    static func take() -> NovelReaderSheetTab? {
        defer { sheet = nil }
        return sheet
    }
}

/// Where the next `open` lands.
struct NovelReaderPending {
    var locator: [String: Any]?
    var progression: Double?
    /// A search match to step to once the chapter is open.
    var search: (query: String, ordinal: Int)?
    var sheetOnOpen: NovelReaderSheetTab?
}

/// The reader's annotations, whole-book words, search and sheet state, apart from the chapter and position that
/// `NovelReaderModel` owns.
@MainActor
@Observable
final class NovelReaderExtras {
    var annotations: [NovelAnnotationRecord] = []
    /// The page on view holds a bookmark (the ribbon shows).
    var bookmarked = false
    /// The reader's estimate of the page in the whole book (`position.bookPage` of `bookPages`).
    var bookPage: Int?
    var bookPages: Int?
    var words: [Int64: Int] = [:]
    var sheet: NovelReaderSheetTab?
    /// A short line over the page ("Bookmark added").
    var toast: String?

    // Search in the book.
    var searchOpen = false
    var searchBarVisible = false
    var query = ""
    var results: [NovelBookSearch.ChapterHits] = []
    var searchDone = 0
    var searchTotal = 0
    var searching = false
    var searchFailed = 0
    var matchCount = 0
    var matchAt = -1
    @ObservationIgnored var searchTask: Task<Void, Never>?
    @ObservationIgnored var targetOrdinal: Int?
    /// "Read aloud from here": the sentence the speaker starts at once the chapter's sentences arrive.
    @ObservationIgnored var speakFrom: Int?
    @ObservationIgnored var toastTask: Task<Void, Never>?
}
