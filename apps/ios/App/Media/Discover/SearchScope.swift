import MediaCore
import SwiftUI

/// What the Search tab searches while media is on.
enum SearchScope: String, CaseIterable, Identifiable, Sendable {
    case all, manga, anime, moviesTV, novels

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .all: "All"
        case .manga: "Manga"
        case .anime: "Anime"
        case .moviesTV: "Movies & TV"
        case .novels: "Books"
        }
    }

    /// A section's own scope: what searching from inside Manga, Anime or Movies & TV shows.
    static func `default`(for mode: MediaMode) -> SearchScope {
        switch mode {
        case .manga: .manga
        case .anime: .anime
        case .moviesTV: .moviesTV
        case .novels: .novels
        }
    }

    /// The capsules offered: All, and one per mode that is on.
    static func available(modes: [MediaMode]) -> [SearchScope] {
        allCases.filter { scope in
            scope == .all || modes.contains { SearchScope.default(for: $0) == scope }
        }
    }

    /// The result rows of the modes that are off, left out of every scope.
    static func hiddenSections(modes: [MediaMode]) -> Set<UnifiedSearch.Section> {
        var hidden: Set<UnifiedSearch.Section> = []
        for mode in MediaMode.allCases where !modes.contains(mode) {
            hidden.formUnion(SearchScope.default(for: mode).sections.subtracting([.library]))
        }
        return hidden
    }

    var includesManga: Bool {
        self == .all || self == .manga
    }

    var includesAnime: Bool {
        self == .all || self == .anime
    }

    /// The result rows the scope shows; "In your library" keeps only titles of these types.
    var sections: Set<UnifiedSearch.Section> {
        switch self {
        case .all: Set(UnifiedSearch.Section.allCases)
        case .manga: [.library, .manga]
        case .anime: [.library, .anime]
        case .moviesTV: [.library, .movies, .shows]
        case .novels: [.library, .books]
        }
    }
}

/// The tab's scope and query, shared by the manga and media search screens so switching keeps the query.
@MainActor
@Observable
final class SearchScopeState {
    var scope: SearchScope
    var query = ""
    /// Opened from inside a section: the scope stays the section's and the capsules are hidden.
    let locked: Bool

    let mode: MediaMode

    /// Search opens on the app's current mode (never on All, which stays a manual choice); a section's search
    /// (`locked`) on that section's scope.
    init(mode: MediaMode, locked: Bool = false) {
        self.mode = mode
        scope = .default(for: mode)
        self.locked = locked
        #if DEBUG
            query = DiscoverDebugSeed.searchQuery ?? ""
        #endif
    }
}

/// The Search tab while media is on: scope capsules over the search, opening on the current mode's kind (All is a
/// manual choice). A section's own search opens locked to that section's types.
struct ScopedSearchView: View {
    let mode: MediaMode

    @State private var state: SearchScopeState
    private var opens = SearchOpenSignal.shared

    /// `query` opens it already searching (Modern Browse's search field); `section` locks it to the mode's types.
    init(mode: MediaMode, query: String = "", section: Bool = false) {
        self.mode = mode
        let state = SearchScopeState(mode: mode, locked: section)
        if !query.isEmpty {
            state.query = query
        }
        _state = State(initialValue: state)
    }

    var body: some View {
        Group {
            if state.scope == .manga {
                SearchTabView(scopes: state)
            } else if state.scope == .novels {
                NovelSearchView(scopes: state)
            } else {
                // Split by type: In your library, Movies, TV shows, Anime, Manga (only the scope's).
                UnifiedSearchView(scopes: state).id(state.scope)
            }
        }
        .animation(nil, value: state.scope)
        // Reopening the Search tab, or a new mode, goes back to the mode's own kind.
        .onChange(of: opens.count) { state.scope = .default(for: mode) }
    }
}

/// Bumped each time the Search tab is selected, so a hand-picked kind lasts only for that visit.
@MainActor
@Observable
final class SearchOpenSignal {
    static let shared = SearchOpenSignal()
    private(set) var count = 0

    func opened() {
        count += 1
    }
}

/// The capsules All · Manga · Anime · Movies & TV; none in a section's own search.
struct SearchScopeChips: View {
    @Bindable var state: SearchScopeState

    var body: some View {
        if !state.locked {
            CapsuleTabs(
                items: SearchScope.available(modes: MediaModeStore.shared.visibleModes)
                    .map { CapsuleTabs.Item(id: $0, title: $0.title) },
                selection: $state.scope
            )
            .accessibilityIdentifier("search.scopes")
        }
    }
}
