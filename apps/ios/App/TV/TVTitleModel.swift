import Foundation
import MangaData
import MediaCore
import Observation

/// An episode on the title page.
struct TVEpisode: Identifiable, Hashable, Sendable {
    var id: String
    var season: Int
    var number: Double
    var title: String
    var still: String?
    var runtime: String?
    var overview: String?
    var watched = false
    var progress: Double?
    /// The library episode (`media_episode._id`) when the title is in the library.
    var episodeID: Int64?

    var label: String {
        let text = number.rounded() == number ? String(Int(number)) : String(number)
        return "E\(text)"
    }
}

struct TVSeason: Identifiable, Hashable, Sendable {
    var number: Int
    var episodes: [TVEpisode]

    var id: Int {
        number
    }

    var name: String {
        number == 0 ? "Specials" : "Season \(number)"
    }
}

/// Everything the title page shows, from the library, AniList or the Stremio add-ons.
@MainActor
@Observable
final class TVTitleModel {
    var item: TVItem
    private(set) var phase = TVLoad<Void>.loading
    var seasons: [TVSeason] = []
    var selectedSeason = 1
    private(set) var cast: [TVCastMember] = []
    var mediaID: Int64?
    var inLibrary = false
    var isMovie = false
    var notice: String?
    /// The stored title once Play, Where to watch or Add to library needed rows to write to.
    var playable: TVPlayable?
    /// The media extension the anime plays from; nil until chosen (the first playable one, or the remembered one).
    var watchSourceID: Int64?
    /// "Matched on Source: Title", under Watch from.
    var matchNote: String?
    /// Working on something the viewer waits for ("Finding episodes…").
    var busy: String?
    var trailerID: String?
    var catalog: CatalogMedia?
    var anilistExternalID: Int?
    @ObservationIgnored var meta: StremioMeta?

    @ObservationIgnored private var imdbID: String?
    @ObservationIgnored private var started = false
    @ObservationIgnored private let service = TVCatalogService.shared

    init(item: TVItem) {
        self.item = item
        if case let .stremio(type, _) = item.origin {
            isMovie = type == "movie"
        }
    }

    var episodes: [TVEpisode] {
        seasons.first { $0.number == selectedSeason }?.episodes ?? seasons.first?.episodes ?? []
    }

    private var allEpisodes: [TVEpisode] {
        seasons.flatMap(\.episodes)
    }

    /// The episode Play starts: the one in progress, else the first unseen, else the first.
    var resumeEpisode: TVEpisode? {
        let all = allEpisodes
        return all.first { ($0.progress ?? 0) > 0 && !$0.watched } ?? all.first { !$0.watched } ?? all.first
    }

    var playTitle: String {
        guard let episode = resumeEpisode, !isMovie else {
            return (item.progress ?? 0) > 0 ? "Resume" : "Play"
        }
        let started = (episode.progress ?? 0) > 0 || allEpisodes.contains { $0.watched }
        let multi = seasons.count > 1
        let label = multi ? "S\(episode.season) \(episode.label)" : episode.label
        return started ? "Resume \(label)" : "Play \(label)"
    }

    // MARK: Loading

    func load(database: AppDatabase, reload: Bool = false) async {
        if reload {
            // After the player closed: the progress and watched marks as stored now.
            if let mediaID, started {
                await loadLibrary(id: mediaID, database: database)
            }
            return
        }
        guard !started else { return }
        started = true
        await fetch(database: database)
    }

    func retry(database: AppDatabase) async {
        phase = .loading
        await fetch(database: database)
    }

    private func fetch(database: AppDatabase) async {
        switch item.origin {
        case let .library(id):
            await loadLibrary(id: id, database: database)
        case let .anilist(id):
            if let record = try? await database.media(provider: "anilist", externalID: String(id)).first,
               let mediaID = record.id {
                await loadLibrary(id: mediaID, database: database)
            } else {
                await loadAniList(id: id)
            }
        case let .stremio(type, id):
            await loadStremio(type: type, id: id, database: database)
        case .manga, .mangaSources, .mangaSource, .mangaRepo:
            break
        }
        if seasons.isEmpty == false, !seasons.contains(where: { $0.number == selectedSeason }) {
            selectedSeason = resumeEpisode?.season ?? seasons[0].number
        } else if let season = resumeEpisode?.season, seasons.contains(where: { $0.number == season }) {
            selectedSeason = season
        }
        phase = .ready(())
    }

    // MARK: Library

    private func loadLibrary(id: Int64, database: AppDatabase) async {
        guard let record = try? await database.media(id: id) else {
            phase = .failed("This title is no longer in your library.")
            return
        }
        mediaID = id
        inLibrary = record.favorite
        isMovie = record.kind == .movie
        let stored = await (try? database.episodes(mediaID: id)) ?? []
        item = TVItem(libraryRecord: record, keeping: item)
        seasons = Self.seasons(from: stored)
        let external = await (try? database.externalIDs(mediaID: id)) ?? [:]
        imdbID = external["imdb"]
        anilistExternalID = external["anilist"].flatMap(Int.init)
        if record.kind == .anime, let anilist = external["anilist"].flatMap(Int.init) {
            await enrichFromAniList(id: anilist, title: record.title)
        } else if let imdb = external["imdb"] {
            await enrichFromStremio(type: isMovie ? "movie" : "series", id: imdb, database: database)
        }
    }

    static func seasons(from stored: [MediaEpisodeRecord]) -> [TVSeason] {
        let grouped = Dictionary(grouping: stored) { $0.seasonNumber >= 0 ? Int($0.seasonNumber) : 1 }
        return grouped.keys.sorted().map { number in
            let episodes = (grouped[number] ?? []).sorted { $0.episodeNumber < $1.episodeNumber }.map { record in
                TVEpisode(
                    id: "e\(record.id ?? 0)",
                    season: number,
                    number: record.episodeNumber,
                    title: record.name,
                    still: record.previewURL,
                    runtime: record.durationMs > 0 ? "\(Int((Double(record.durationMs) / 60000).rounded())) min" : nil,
                    overview: record.summary,
                    watched: record.seen,
                    progress: !record.seen && record.durationMs > 0 && record.positionMs > 0
                        ? Double(record.positionMs) / Double(record.durationMs) : nil,
                    episodeID: record.id
                )
            }
            return TVSeason(number: number, episodes: episodes)
        }
    }

    // MARK: AniList

    private func loadAniList(id: Int) async {
        await enrichFromAniList(id: id, title: item.title)
        if seasons.isEmpty, let count = item.episodeCountHint, count > 0 {
            seasons = [TVSeason(number: 1, episodes: (1 ... count).map {
                TVEpisode(id: "a\($0)", season: 1, number: Double($0), title: "Episode \($0)", still: nil)
            })]
        }
    }

    private func enrichFromAniList(id: Int, title: String) async {
        guard let show = await service.aniListShow(id: id, title: title) else { return }
        if item.overview?.isEmpty ?? true {
            item.overview = show.description
        }
        if item.backdrop == nil {
            item.backdrop = show.banner ?? show.cover
        }
        var facts = item.facts
        if let studio = show.studios.first, !facts.contains(studio) {
            facts.append(studio)
        }
        if let minutes = show.durationMinutes, !facts.contains("\(minutes) min") {
            facts.append("\(minutes) min")
        }
        item.facts = facts
        if seasons.isEmpty, let count = show.episodes, count > 0, count <= 400 {
            seasons = [TVSeason(number: 1, episodes: (1 ... count).map {
                TVEpisode(
                    id: "a\($0)",
                    season: 1,
                    number: Double($0),
                    title: "Episode \($0)",
                    still: nil,
                    runtime: show.durationMinutes.map { "\($0) min" }
                )
            })]
        }
        cast = show.characters.prefix(20).map {
            TVCastMember(
                id: "c\($0.person.id)",
                name: $0.person.name,
                role: $0.voiceActor?.name,
                image: $0.person.image
            )
        }
    }

    // MARK: Stremio

    private func loadStremio(type: String, id: String, database: AppDatabase) async {
        isMovie = type == "movie"
        imdbID = id.hasPrefix("tt") ? id : nil
        if let record = try? await database.media(provider: "imdb", externalID: id).first, let mediaID = record.id {
            self.mediaID = mediaID
            inLibrary = record.favorite
        }
        await enrichFromStremio(type: type, id: id, database: database)
        if let mediaID, let stored = try? await database.episodes(mediaID: mediaID), !stored.isEmpty {
            // Library progress wins over the add-on's plain episode list.
            let progress = Dictionary(
                uniqueKeysWithValues: Self.seasons(from: stored).flatMap(\.episodes).map { (
                    "\($0.season)-\($0.number)",
                    $0
                ) }
            )
            seasons = seasons.map { season in
                var copy = season
                copy.episodes = season.episodes.map { episode in
                    guard let stored = progress["\(episode.season)-\(episode.number)"] else { return episode }
                    var merged = episode
                    merged.watched = stored.watched
                    merged.progress = stored.progress
                    merged.episodeID = stored.episodeID
                    return merged
                }
                return copy
            }
        }
    }

    private func enrichFromStremio(type: String, id: String, database: AppDatabase) async {
        let addons = await TVCatalogService.addons(database)
        let meta = await service.stremioMeta(type: type, id: id, addons: addons)
        self.meta = meta
        trailerID = meta?.trailers.first
        if let meta {
            item.logo = meta.logo ?? item.logo
            item.backdrop = meta.background ?? item.backdrop
            if let description = meta.description, !description.isEmpty {
                item.overview = description
            }
            item.facts = [
                meta.releaseInfo,
                meta.runtime,
                meta.imdbRating.map { String(format: "★ %.1f", $0) },
                meta.genres.prefix(3).joined(separator: ", "),
            ].compactMap(\.self).filter { !$0.isEmpty }
            if type != "movie" {
                seasons = Self.seasons(from: meta.videos)
            }
            cast = meta.cast.prefix(20).enumerated().map { TVCastMember(id: "n\($0.offset)", name: $0.element) }
        }
        let photos = await service.tmdbCast(imdbID: imdbID, isTV: type != "movie")
        if !photos.isEmpty {
            cast = photos
        }
        if meta == nil, item.overview == nil {
            phase = .failed("Couldn't load this title.")
        }
    }

    static func seasons(from videos: [StremioVideo]) -> [TVSeason] {
        let numbered = videos.filter { $0.episode != nil }
        let grouped = Dictionary(grouping: numbered) { $0.season ?? 1 }
        return grouped.keys.sorted().map { number in
            let episodes = (grouped[number] ?? []).sorted { ($0.episode ?? 0) < ($1.episode ?? 0) }.map { video in
                TVEpisode(
                    id: video.id,
                    season: number,
                    number: Double(video.episode ?? 0),
                    title: video.title ?? "Episode \(video.episode ?? 0)",
                    still: video.thumbnail,
                    overview: video.overview
                )
            }
            return TVSeason(number: number, episodes: episodes)
        }
        // Specials (season 0) last.
        .sorted { ($0.number == 0 ? Int.max : $0.number) < ($1.number == 0 ? Int.max : $1.number) }
    }
}

extension TVItem {
    /// A library record's details on top of what the card already knew (the logo and caption stay).
    init(libraryRecord media: MediaRecord, keeping old: TVItem) {
        var next = old
        next.title = media.title
        next.poster = media.thumbnailURL ?? old.poster
        next.backdrop = media.backgroundURL ?? old.backdrop
        next.overview = media.description ?? old.overview
        let facts = [media.year.map(String.init), media.genres.prefix(3).joined(separator: ", ")]
            .compactMap(\.self).filter { !$0.isEmpty }
        if !facts.isEmpty {
            next.facts = facts
        }
        next.mode = media.kind == .anime ? .anime : .movies
        self = next
    }

    /// "12 ep" in the facts, read back as a count for an anime without sources.
    var episodeCountHint: Int? {
        facts.compactMap { fact -> Int? in
            fact.hasSuffix(" ep") ? Int(fact.dropLast(3)) : nil
        }.first
    }
}
