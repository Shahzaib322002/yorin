import SwiftUI

/// The side menu's sections, in the order of Android TV's `TvSection`.
enum TVSection: String, CaseIterable, Identifiable, Hashable {
    case home, search, library, anime, moviesTV, manga, sources, settings

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .home: "Home"
        case .search: "Search"
        case .library: "Library"
        case .anime: "Anime"
        case .moviesTV: "Movies & TV"
        case .manga: "Manga"
        case .sources: "Sources"
        case .settings: "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "safari.fill"
        case .search: "magnifyingglass"
        case .library: "play.square.stack.fill"
        case .anime: "play.rectangle.fill"
        case .moviesTV: "film.fill"
        case .manga: "books.vertical.fill"
        case .sources: "point.3.connected.trianglepath.dotted"
        case .settings: "gearshape.fill"
        }
    }

    /// Anime and Movies & TV keep their mode's accent colour (`MediaMode.tint` on iOS).
    var mode: TVMode {
        switch self {
        case .anime: .anime
        case .moviesTV: .movies
        default: .home
        }
    }

    var accent: Color {
        mode.accent
    }

    @MainActor @ViewBuilder
    var content: some View {
        switch self {
        case .home: TVHomeView()
        case .search: TVSearchView()
        case .library: TVLibraryView()
        case .anime: TVAnimeView()
        case .moviesTV: TVMoviesView()
        case .manga: TVMangaView()
        case .sources: TVSourcesView()
        case .settings: TVSettingsView()
        }
    }
}
