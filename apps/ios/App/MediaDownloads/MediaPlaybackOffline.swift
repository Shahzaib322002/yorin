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
            let title = session.title
            session.fallback = { episode in
                let result = await animeAddonStreams(
                    app: app,
                    mediaID: mediaID,
                    episode: episode,
                    movie: animeFilm,
                    title: title
                )
                // Their torrents too (TorBox, Real-Debrid or P2P, started only when one plays), as for Stremio titles.
                return await result.streams + StreamOffers.offers(result.torrents, episode: nil)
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

    /// Anime episodes from the Stremio add-ons that answer anime ids (`docs/stremio-anime.md`): the Kitsu id from
    /// Kitsu's mappings (else the stored or ani.zip one), IMDb + TVDB numbering from ani.zip, each add-on asked for the
    /// id it takes; streams get Sub/Dub from their release text (`asked` decides dual-audio ones). Nothing is looked up
    /// when no add-on answers anime ids.
    static func animeAddonStreams(
        app: AppModel,
        mediaID: Int64?,
        episode: PlayerEpisode,
        movie: Bool,
        title: String? = nil,
        asked: StreamKind? = nil,
        anilistID: Int64? = nil,
        seasonEpisode: Int? = nil
    ) async -> StremioStreamResult {
        let hub = app.media.stremio
        await hub.start()
        guard !hub.animeRefs.isEmpty,
              let ids = await animeIDs(
                  app: app,
                  mediaID: mediaID,
                  episode: episode,
                  movie: movie,
                  anilistID: anilistID,
                  seasonEpisode: seasonEpisode,
                  title: title
              ),
              !ids.refs.isEmpty else { return StremioStreams.merge([]) }
        let result = await hub.bridgeStreams(refs: ids.refs)
        return AnimeStremio.classified(result, title: title, asked: asked)
    }

    /// What an anime episode is asked by: the Stremio video ids the add-ons take (Kitsu, MAL, IMDb) and, when ani.zip
    /// maps the entry to TMDB, the plugins' request. The AniList id of the season the page is on wins over the stored
    /// one (Kitsu ids are per season); a title not saved yet (`mediaID` nil) is looked up by that AniList id alone.
    /// A title with no anime id at all (opened from a source's search) is identified by AniList from its `title`
    /// first, and the ids found are saved on it; when AniList is unavailable or unsure, nothing is asked as before.
    static func animeIDs(
        app: AppModel,
        mediaID: Int64?,
        episode: PlayerEpisode,
        movie: Bool,
        anilistID: Int64?,
        seasonEpisode: Int?,
        title: String? = nil
    ) async -> AnimeLookupIDs? {
        var ids: [String: String] = [:]
        if let mediaID {
            ids = await app.mediaTracking.externalIDs(mediaID: mediaID)
        }
        var anilist = anilistID ?? ids["anilist"].flatMap { Int64($0) }
        var identified: CatalogMedia?
        if anilist == nil, ids["mal"] == nil, ids["kitsu"] == nil, ids["imdb"] == nil,
           let title, !title.isEmpty,
           let catalog = await AnimeSourceMatch.basis(anilistID: nil, title: title).catalog {
            identified = catalog
            anilist = Int64(catalog.id)
            var found = ["anilist": String(catalog.id)]
            found["mal"] = catalog.idMal.map(String.init)
            ids.merge(found) { stored, _ in stored }
            if let mediaID {
                try? await app.database.setExternalIDs(mediaID: mediaID, found)
            }
        }
        guard anilist != nil || ids["mal"] != nil || ids["kitsu"] != nil || ids["imdb"] != nil else { return nil }
        let mal = ids["mal"].flatMap { Int64($0) }
        // ani.zip by the season's own AniList id when the page knows it (its TMDB id and TVDB numbering are that
        // season's), or by the one AniList just identified.
        let mappings: AniZipMappings? = if let byID = anilistID ?? (identified == nil ? nil : anilist) {
            await app.mediaTracking.service.mappings(["anilist": String(byID)])
        } else if let mediaID {
            await app.mediaTracking.mappings(mediaID: mediaID)
        } else {
            nil
        }
        var all = ids.merging(mappings?.ids ?? [:]) { stored, _ in stored }
        let kitsu = await KitsuMappingClient.shared.entry(anilist: anilist, mal: mal)
        // Last resort when AniList identified it but neither Kitsu nor ani.zip map it: Cinemeta's search, accepted
        // only on the exact title and year.
        if let identified, kitsu == nil, all["kitsu"] == nil, all["imdb"] == nil,
           let imdb = await cinemetaIMDb(identified, movie: movie) {
            all["imdb"] = imdb
            if let mediaID {
                try? await app.database.setExternalIDs(mediaID: mediaID, ["imdb": imdb])
            }
        }
        let (bridgeIDs, isMovie) = AnimeStremio.ids(
            known: AnimeStremio.Known(mal: mal, imdb: all["imdb"], movie: movie),
            kitsu: kitsu,
            aniZip: AnimeStremioBridge.IDs(kitsu: all["kitsu"].flatMap { Int64($0) })
        )
        let mapper = mappings?.mapper
        // Sources that number episodes absolutely get the entry's own number: the season row's renumbering when the
        // page knows it, else ani.zip's.
        let number = max(1, Int(episode.number))
        let entryEpisode = seasonEpisode ?? mapper?.resolveSourceNumber(number) ?? number
        let refs = bridgeIDs.isEmpty ? [] : AnimeStremioBridge.videoRefs(
            bridgeIDs,
            entryEpisode: entryEpisode,
            mapper: mapper,
            movie: isMovie
        )
        var request: NuvioStreamRequest?
        if let tmdb = all["tmdb"].flatMap({ Int($0) }).map(String.init) {
            if isMovie {
                request = .movie(tmdb)
            } else {
                let mapping = mapper?.forEntry(entryEpisode)
                let season = mapping?.tvdbSeason.flatMap { $0 > 0 ? $0 : nil } ?? 1
                request = .episode(tmdb, season: season, episode: mapping?.tvdbEpisode ?? entryEpisode)
            }
        }
        return AnimeLookupIDs(refs: refs, pluginRequest: request, imdb: all["imdb"])
    }
}

extension MediaPlaybackBuilder {
    /// Cinemeta's IMDb id for an AniList entry, searched by its English then romaji title.
    static func cinemetaIMDb(_ entry: CatalogMedia, movie: Bool) async -> String? {
        let titles = [entry.english, entry.romaji].compactMap(\.self).filter { !$0.isEmpty }
        let year = entry.seasonYear ?? entry.year
        for title in titles {
            guard let url = AnimeStremio.cinemetaSearchURL(title: title, movie: movie),
                  let (data, response) = try? await TrackerHTTP.session.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            if let imdb = AnimeStremio.cinemetaIMDb(searchJSON: data, titles: titles, year: year) {
                return imdb
            }
        }
        return nil
    }
}

/// An anime episode's ids for add-ons and plugins (`MediaPlaybackBuilder.animeIDs`).
struct AnimeLookupIDs {
    var refs: [StremioRef]
    var pluginRequest: NuvioStreamRequest?
    var imdb: String?
}
