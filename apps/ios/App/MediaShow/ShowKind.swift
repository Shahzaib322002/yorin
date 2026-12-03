import MangaData
import SwiftUI

/// Which part of the app a show page belongs to, recognisable at a glance through its accent, its hero and its kind
/// label (media-detail-v2 "Per-kind identity"). Manga keeps the theme.
enum ShowKind: Hashable, Sendable {
    case anime
    /// An anime film: the movie layout with the anime identity.
    case animeFilm
    case tv
    case movie

    init(kind: MediaKind, aniListFormat: String? = nil, episodeCount: Int = 0) {
        switch kind {
        case .movie: self = .movie
        case .tv, .other: self = .tv
        case .anime: self = aniListFormat == "MOVIE" && episodeCount <= 1 ? .animeFilm : .anime
        }
    }

    /// The kind as it is known before anything loads: Stremio urls start with `movie/` or `series/`.
    static func guess(target: MediaTarget) -> MediaKind {
        if target.sourceID == MediaRecord.stremioSourceID {
            return target.url.hasPrefix("movie/") ? .movie : .tv
        }
        return target.kind
    }

    /// The cinematic layout: a wide hero, one big Play, no Episodes tab.
    var usesMovieLayout: Bool {
        self == .movie || self == .animeFilm
    }

    var isAnime: Bool {
        self == .anime || self == .animeFilm
    }

    var label: String {
        switch self {
        case .anime, .animeFilm: "ANIME"
        case .tv: "TV SERIES"
        case .movie: "MOVIE"
        }
    }

    var accent: Color {
        switch self {
        case .anime, .animeFilm: Color(red: 1, green: 45 / 255, blue: 85 / 255)
        case .tv: Color(red: 175 / 255, green: 82 / 255, blue: 222 / 255)
        case .movie: Color(red: 229 / 255, green: 176 / 255, blue: 69 / 255)
        }
    }

    var onAccent: Color {
        switch self {
        case .movie: Color(red: 31 / 255, green: 22 / 255, blue: 6 / 255)
        default: .white
        }
    }

    /// The page's palette: the theme with the kind's accent as its primary.
    func palette(_ base: Palette) -> Palette {
        var palette = base
        palette.primary = accent
        palette.secondary = accent
        palette.onPrimary = onAccent
        return palette
    }
}

extension View {
    /// The kind's accent for this view and everything it opens (sheets get it again explicitly).
    func showKind(_ kind: ShowKind, base: Palette) -> some View {
        environment(\.palette, kind.palette(base)).tint(kind.accent)
    }
}
