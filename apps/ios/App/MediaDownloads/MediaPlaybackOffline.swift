import Foundation
import MangaData
import MediaCore

@MainActor
extension MediaPlaybackBuilder {
    /// Offline and failover hooks for a title's session: downloaded copies play first, anime asks the Stremio
    /// add-ons (by Kitsu, MAL or IMDb id) once every stream failed, Delete after watching runs when the player moves
    /// on, and the watch position is offered to folder sync when the player closes.
    static func withOffline(_ session: PlaybackSession, app: AppModel, animeFilm: Bool = false) -> PlaybackSession {
        var session = session
        let downloads = MediaDownloadCenter.shared
        session.localCopy = { downloads.localStream(episodeID: $0) }
        #if DEBUG
            if MediaDownloadDebug.offline {
                session.resolve = { _ in throw URLError(.notConnectedToInternet) }
                return session
            }
        #endif
        if session.kind == .anime, let mediaID = session.mediaID {
            session.fallback = { episode in
                await animeAddonStreams(app: app, mediaID: mediaID, episode: episode, movie: animeFilm).streams
            }
        }
        let previousLeft = session.callbacks.onEpisodeLeft
        session.callbacks.onEpisodeLeft = { episode, watched in
            previousLeft?(episode, watched)
            if watched {
                downloads.watchedAndLeft(episodeID: episode.id)
            }
        }
        let previousClose = session.callbacks.onClose
        let incognito = session.incognito
        session.callbacks.onClose = {
            previousClose?()
            if !incognito {
                app.sync.watchPositionChanged(app: app)
            }
        }
        return session
    }

    /// Anime episodes from the Stremio add-ons on for anime (`docs/stremio-anime.md`): the Kitsu id from Kitsu's
    /// mappings (else the stored or ani.zip one), IMDb + TVDB numbering from ani.zip, each add-on asked for the id it
    /// takes; streams get Sub/Dub from their release text (`asked` decides dual-audio ones). Nothing is looked up
    /// when no add-on is on for anime.
    static func animeAddonStreams(
        app: AppModel,
        mediaID: Int64,
        episode: PlayerEpisode,
        movie: Bool,
        title: String? = nil,
        asked: StreamKind? = nil,
        anilistID: Int64? = nil,
        seasonEpisode: Int? = nil
    ) async -> StremioStreamResult {
        let hub = app.media.stremio
        await hub.start()
        guard !hub.animeRefs.isEmpty else { return StremioStreams.merge([]) }
        let ids = await app.mediaTracking.externalIDs(mediaID: mediaID)
        // The season the page is on (the season row's entry) wins over the stored id: Kitsu ids are per season.
        let anilist = anilistID ?? ids["anilist"].flatMap { Int64($0) }
        let mal = ids["mal"].flatMap { Int64($0) }
        let kitsu = await KitsuMappingClient.shared.entry(anilist: anilist, mal: mal)
        let (bridgeIDs, isMovie) = AnimeStremio.ids(
            known: AnimeStremio.Known(mal: mal, imdb: ids["imdb"], movie: movie),
            kitsu: kitsu,
            aniZip: AnimeStremioBridge.IDs(kitsu: ids["kitsu"].flatMap { Int64($0) })
        )
        guard !bridgeIDs.isEmpty else { return StremioStreams.merge([]) }
        let mapper = await app.mediaTracking.mappings(mediaID: mediaID)?.mapper
        // Sources that number episodes absolutely get the entry's own number: the season row's renumbering when the
        // page knows it, else ani.zip's.
        let number = max(1, Int(episode.number))
        let refs = AnimeStremioBridge.videoRefs(
            bridgeIDs,
            entryEpisode: seasonEpisode ?? mapper?.resolveSourceNumber(number) ?? number,
            mapper: mapper,
            movie: isMovie
        )
        let result = await hub.bridgeStreams(refs: refs)
        return AnimeStremio.classified(result, title: title, asked: asked)
    }
}
