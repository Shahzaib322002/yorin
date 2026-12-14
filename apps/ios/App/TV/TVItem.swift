import Foundation
import MangaData
import MediaCore

/// One title as the TV shows it, whichever catalog it came from. Rows, the hero and the title page all take this.
struct TVItem: Identifiable, Hashable, Sendable {
    enum Origin: Hashable, Sendable {
        /// A library entry (`media._id`).
        case library(Int64)
        /// An AniList anime.
        case anilist(Int)
        /// A Cinemeta (or other Stremio add-on) title.
        case stremio(type: String, id: String)
        /// A manga row in the database (`mangas._id`): a library title or one opened from a source.
        case manga(Int64)
        /// The manga Browse page: the installed sources, and where to add more.
        case mangaSources
        /// One manga source's listing (popular, latest, search).
        case mangaSource(Int64)
        /// A manga repository's extensions, to install.
        case mangaRepo(String)
    }

    var origin: Origin
    var title: String
    var poster: String?
    /// A 16:9 picture for wide cards (an episode still, else the backdrop).
    var still: String?
    var backdrop: String?
    var logo: String?
    var overview: String?
    /// The metadata line: year, format, rating, genres.
    var facts: [String] = []
    /// The line under a card: "S1 E5 · 12 min left".
    var caption: String?
    /// Watched fraction 0...1 of the resume episode.
    var progress: Double?
    var mode: TVMode = .home
    /// The episode Continue watching resumes, in the library.
    var resumeEpisodeID: Int64?
    var eyebrow: String?
    /// An episode card the user has seen.
    var watched = false
    /// Set for episode cards, which share the title's origin.
    var idOverride: String?
    /// The `Referer` the poster needs (manga sources serve covers only to their own site).
    var posterReferer: String?

    var id: String {
        if let idOverride {
            return idOverride
        }
        return switch origin {
        case let .library(id): "lib:\(id)"
        case let .anilist(id): "al:\(id)"
        case let .stremio(type, id): "st:\(type):\(id)"
        case let .manga(id): "mg:\(id)"
        case .mangaSources: "mg.sources"
        case let .mangaSource(id): "mg.source:\(id)"
        case let .mangaRepo(url): "mg.repo:\(url)"
        }
    }

    var isLibrary: Bool {
        if case .library = origin {
            return true
        }
        return false
    }

    var factsLine: String {
        facts.joined(separator: "  ·  ")
    }
}

extension TVItem {
    init(_ media: CatalogMedia, eyebrow: String? = nil) {
        let score = media.averageScore.map { String(format: "★ %.1f", Double($0) / 10) }
        self.init(
            origin: .anilist(media.id),
            title: media.title,
            poster: media.cover,
            still: media.banner ?? media.cover,
            backdrop: media.banner ?? media.cover,
            overview: media.description,
            facts: [
                media.startYear.map(String.init),
                media.formatLabel,
                media.episodes.map { "\($0) ep" },
                score,
                media.genres.prefix(2).joined(separator: ", "),
            ].compactMap(\.self).filter { !$0.isEmpty },
            mode: .anime,
            eyebrow: eyebrow
        )
    }

    init(_ preview: StremioMetaPreview, eyebrow: String? = nil) {
        let movie = preview.type == "movie"
        self.init(
            origin: .stremio(type: preview.type, id: preview.id),
            title: preview.name,
            poster: preview.poster,
            still: preview.background ?? preview.poster,
            backdrop: preview.background,
            logo: preview.logo,
            overview: preview.description,
            facts: [
                preview.releaseInfo,
                movie ? "Movie" : "Series",
                preview.imdbRating.map { String(format: "★ %.1f", $0) },
                preview.genres.prefix(2).joined(separator: ", "),
            ].compactMap(\.self).filter { !$0.isEmpty },
            mode: .movies,
            eyebrow: eyebrow
        )
    }

    /// A library entry as a poster card.
    init(_ entry: LibraryMedia) {
        let media = entry.media
        self.init(library: media, eyebrow: nil)
        caption = entry.unseen > 0 ? "\(entry.unseen) to watch" : nil
        if entry.totalEpisodes > 0, entry.seen > 0, entry.seen < entry.totalEpisodes {
            progress = Double(entry.seen) / Double(entry.totalEpisodes)
        }
    }

    /// A Continue watching card: the episode's still, how far in, and what is left.
    init(_ history: MediaHistoryItem, eyebrow: String? = nil) {
        self.init(library: history.media, eyebrow: eyebrow)
        let episode = history.episode
        still = episode.previewURL ?? history.media.backgroundURL ?? history.media.thumbnailURL
        resumeEpisodeID = episode.id
        if episode.durationMs > 0 {
            progress = min(1, max(0, Double(episode.positionMs) / Double(episode.durationMs)))
        }
        let label = history.media.kind == .movie ? nil : Self.episodeLabel(episode)
        caption = [label, Self.remaining(history.remainingMs)].compactMap(\.self).joined(separator: " · ")
        if caption?.isEmpty == true {
            caption = nil
        }
    }

    private init(library media: MediaRecord, eyebrow: String?) {
        self.init(
            origin: .library(media.id ?? 0),
            title: media.title,
            poster: media.thumbnailURL,
            still: media.backgroundURL ?? media.thumbnailURL,
            backdrop: media.backgroundURL,
            overview: media.description,
            facts: [
                media.year.map(String.init),
                media.genres.prefix(2).joined(separator: ", "),
            ].compactMap(\.self).filter { !$0.isEmpty },
            mode: media.kind == .anime ? .anime : .movies,
            eyebrow: eyebrow
        )
    }

    static func episodeLabel(_ episode: MediaEpisodeRecord) -> String {
        let number = episode.episodeNumber.rounded() == episode.episodeNumber
            ? String(Int(episode.episodeNumber)) : String(episode.episodeNumber)
        return episode.seasonNumber > 0 ? "S\(Int(episode.seasonNumber)) · E\(number)" : "E\(number)"
    }

    static func remaining(_ ms: Int64) -> String? {
        guard ms > 0 else { return nil }
        let minutes = Int((Double(ms) / 60000).rounded(.up))
        if minutes >= 60 {
            return "\(minutes / 60) h \(minutes % 60) min left"
        }
        return "\(max(1, minutes)) min left"
    }
}
