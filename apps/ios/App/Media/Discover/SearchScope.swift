import SwiftUI

/// What the Search tab searches while media is on.
enum SearchScope: String, CaseIterable, Identifiable, Sendable {
    case all, manga, anime, moviesTV

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .all: "All"
        case .manga: "Manga"
        case .anime: "Anime"
        case .moviesTV: "Movies & TV"
        }
    }

    /// The scope the tab opens with: the current mode's.
    static func `default`(for mode: MediaMode) -> SearchScope {
        switch mode {
        case .manga: .manga
        case .anime: .anime
        case .moviesTV: .moviesTV
        }
    }

    var includesManga: Bool {
        self == .all || self == .manga
    }

    var includesAnime: Bool {
        self == .all || self == .anime
    }
}

/// The tab's scope and query, shared by the manga and media search screens so switching keeps the query.
@MainActor
@Observable
final class SearchScopeState {
    var scope: SearchScope
    var query = ""

    init(mode: MediaMode) {
        scope = .default(for: mode)
        #if DEBUG
            query = DiscoverDebugSeed.searchQuery ?? ""
        #endif
    }
}

/// The Search tab while media is on: scope capsules over the manga or media search, opening on the mode's scope.
struct ScopedSearchView: View {
    let mode: MediaMode

    @State private var state: SearchScopeState

    /// `query` opens it already searching (Modern Browse's search field).
    init(mode: MediaMode, query: String = "") {
        self.mode = mode
        let state = SearchScopeState(mode: mode)
        if !query.isEmpty {
            state.query = query
        }
        _state = State(initialValue: state)
    }

    var body: some View {
        Group {
            if state.scope == .manga {
                SearchTabView(scopes: state)
            } else {
                MediaSearchView(mode: state.scope == .moviesTV ? .moviesTV : .anime, scopes: state)
            }
        }
        .animation(nil, value: state.scope)
    }
}

/// The capsules All · Manga · Anime · Movies & TV.
struct SearchScopeChips: View {
    @Bindable var state: SearchScopeState

    var body: some View {
        CapsuleTabs(
            items: SearchScope.allCases.map { CapsuleTabs.Item(id: $0, title: $0.title) },
            selection: $state.scope
        )
        .accessibilityIdentifier("search.scopes")
    }
}
