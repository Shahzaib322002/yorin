import Foundation
import MangaData
import MediaCore

/// The show page for a title on a media server: the item and its episodes from the server, stored like any source's
/// entry, with the server's watch state merged in; streams from `PlaybackInfo`.
extension MediaDetailModel {
    var isJellyfin: Bool {
        JellyfinHub.current?.isServer(target.sourceID) ?? false
    }

    func loadJellyfin(app: AppModel) async {
        loading = true
        defer { loading = false }
        do {
            let client = try app.media.jellyfin.client(target.sourceID)
            let item = try await client.item(target.url)
            guard let details = JellyfinMapping.details(base: client.base, item) else {
                throw JellyfinError.http(status: 404)
            }
            let list: [JellyfinEpisode] = if details.kind == .tv {
                try await client.episodes(series: target.url)
            } else {
                JellyfinMapping.movieEpisode(item).map { [$0] } ?? []
            }
            stremioMeta = CinemetaMeta(jellyfin: details, id: target.url, episodes: list)
            let result = try await JellyfinEntryStore.store(
                details,
                episodes: list,
                target: target,
                database: app.database
            )
            media = result.media
            if let id = result.media.id {
                episodes = try await app.database.episodes(mediaID: id)
            }
            if result.added > 0 {
                MediaModeStore.shared.libraryChanged()
            }
            error = nil
        } catch is CancellationError {
            return
        } catch {
            if media == nil || episodes.isEmpty {
                self.error = error.localizedDescription
            }
        }
        await loadInfo(app: app)
    }

    /// The stream loader and the progress reports for a server title.
    func jellyfinPlayback(app: AppModel, incognito: Bool) throws
        -> (loader: MediaPlaybackBuilder.StreamLoader, reporter: JellyfinReporter?) {
        try JellyfinEntryStore.playback(app: app, sourceID: target.sourceID, records: episodes, incognito: incognito)
    }
}

@MainActor
extension JellyfinEntryStore {
    static func playback(
        app: AppModel,
        sourceID: Int64,
        records: [MediaEpisodeRecord],
        incognito: Bool
    ) throws -> (loader: MediaPlaybackBuilder.StreamLoader, reporter: JellyfinReporter?) {
        let client = try app.media.jellyfin.client(sourceID)
        let items = Dictionary(records.compactMap { r in r.id.map { ($0, r.url) } }) { first, _ in first }
        let reporter = incognito ? nil : JellyfinReporter(client: client, items: items)
        return (JellyfinHub.loader(client: client, reporter: reporter), reporter)
    }
}

extension CinemetaMeta {
    /// The show page's view of a server title (cast, genres, rating, episode stills and dates), so the page needs
    /// nothing from Cinemeta.
    init(jellyfin details: JellyfinDetails, id: String, episodes: [JellyfinEpisode]) {
        self.init(imdbID: details.externalIDs["imdb"] ?? "jellyfin:\(id)")
        cast = details.cast.map(\.name)
        directors = details.director.map { [$0] } ?? []
        genres = details.genres
        imdbRating = details.rating
        runtime = details.runtimeMinutes.map { "\($0) min" }
        releaseInfo = details.year.map(String.init)
        background = details.backdropURL
        name = details.title
        poster = details.posterURL
        description = details.description
        tmdbID = details.externalIDs["tmdb"].flatMap { Int($0) }
        for episode in episodes {
            guard let season = episode.season else { continue }
            videos[Key(season: season, episode: Int(episode.number))] = EpisodeExtra(
                airDate: episode.airDateMs.map { Date(timeIntervalSince1970: Double($0) / 1000) },
                rating: nil,
                title: episode.title,
                image: episode.stillURL
            )
        }
    }
}
