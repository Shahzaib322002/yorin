import Foundation
import MangaData
import MediaCore

/// The show page for a Stremio item (`series/tt…`, `movie/tt…`): the first meta add-on that answers fills the
/// entry and its episodes (season 0 left out), and streams come from every enabled stream add-on.
extension MediaDetailModel {
    func loadStremio(app: AppModel) async {
        guard let ref = StremioRef.parse(target.url) else {
            error = "This title's link is broken."
            return
        }
        loading = true
        defer { loading = false }
        let hub = app.media.stremio
        guard let answer = await hub.metaAnswer(type: ref.type, id: ref.id) else {
            if media == nil || episodes.isEmpty {
                error = hub.lastMetaFailure
                    ?? (hub.addons.contains { $0.ref.isUsable && $0.manifest.serves(resource: "meta") }
                        ? "None of your add-ons has this title." : nil)
                    ?? "No add-on gives show info. Add Cinemeta back in Sources."
            }
            return
        }
        let meta = answer.meta
        stremioMeta = CinemetaMeta(stremio: meta)
        stremioOriginURL = answer.addonKey.flatMap { key in hub.addons.first { $0.key == key }?.ref.manifestURL }
        let types = answer.addonKey.flatMap { app.yorinServer.extensionTypes(forAddon: $0) }
        do {
            let result = try await StremioEntryStore.store(
                meta, target: target, database: app.database, extensionTypes: types
            )
            media = result.media
            if let id = result.media.id {
                episodes = try await app.database.episodes(mediaID: id)
            }
            if result.added > 0 {
                MediaModeStore.shared.libraryChanged()
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        await loadInfo(app: app)
        Task { await detectAnime(app: app) }
    }

    /// Streams for one Stremio episode url, merged across add-ons; the remembered add-on's first.
    static func stremioLoader(hub: StremioHub, entryURL: String) -> MediaPlaybackBuilder.StreamLoader {
        { url, _ in
            guard let ref = StremioRef.parse(url) else { return [] }
            let result = await hub.streams(type: ref.type, videoID: ref.id)
            let remembered = await hub.rememberedAddon(for: entryURL)
            let streams = result.streams
            guard let remembered else { return streams }
            return streams.filter { $0.label == remembered } + streams.filter { $0.label != remembered }
        }
    }

    /// The player's loader, on the same live lookup as Where to watch (`StreamLookup`: every add-on, then every
    /// plugin): Play starts as soon as a web/debrid stream is there (after a short grace for the others) instead of
    /// waiting for the slowest provider. Web streams first (the remembered add-on's first), then the torrents
    /// (`StreamOffers`: TorBox and Real-Debrid streams for the ones those services have cached, else P2P; started
    /// only when one plays). `rest`
    /// waits for the providers still searching and gives every stream, for the player's list (`fallbackJoinsAtStart`).
    /// Downloads keep using `stremioLoader`.
    static func stremioPlay(
        app: AppModel,
        entryURL: String,
        mediaID: Int64?,
        title: String,
        cinemetaTMDB: Int? = nil,
        cinemetaIMDb: String? = nil,
        year: Int? = nil,
        prefersRemembered: Bool = true
    ) -> (loader: MediaPlaybackBuilder.StreamLoader, rest: @Sendable (String) async -> [MediaStream]) {
        let loader: MediaPlaybackBuilder.StreamLoader = { url, _ in
            guard let ref = StremioRef.parse(url) else { return [] }
            return await Task { @MainActor in
                let live = await playLookup(
                    app: app,
                    entryURL: entryURL,
                    mediaID: mediaID,
                    title: title,
                    tmdb: cinemetaTMDB,
                    imdb: cinemetaIMDb,
                    year: year,
                    ref: ref
                )
                await live.firstPlayable()
                return await playStreams(
                    app: app,
                    entryURL: entryURL,
                    live,
                    ref: ref,
                    prefersRemembered: prefersRemembered
                )
            }.value
        }
        let rest: @Sendable (String) async -> [MediaStream] = { url in
            guard let ref = StremioRef.parse(url) else { return [] }
            return await Task { @MainActor in
                let live = await playLookup(
                    app: app,
                    entryURL: entryURL,
                    mediaID: mediaID,
                    title: title,
                    tmdb: cinemetaTMDB,
                    imdb: cinemetaIMDb,
                    year: year,
                    ref: ref
                )
                await live.finished()
                return await playStreams(
                    app: app,
                    entryURL: entryURL,
                    live,
                    ref: ref,
                    prefersRemembered: prefersRemembered
                )
            }.value
        }
        return (loader, rest)
    }

    /// What a title's episode is remembered under in `StreamLookup` (Where to watch and Play share it).
    static func stremioLookupKey(entryURL: String, ref: StremioRef?) -> String {
        "\(entryURL)|\(ref.map { "\($0.type)/\($0.id)" } ?? "")"
    }

    /// The episode's shared live lookup (Play and the player's late streams use the same one).
    private static func playLookup(
        app: AppModel,
        entryURL: String,
        mediaID: Int64?,
        title: String,
        tmdb: Int?,
        imdb: String?,
        year: Int?,
        ref: StremioRef
    ) async -> StreamLookup {
        await StreamLookup.shared(key: stremioLookupKey(entryURL: entryURL, ref: ref)) {
            await StreamJobs.stremio(
                app: app,
                ref: ref,
                mediaID: mediaID,
                cinemetaTMDB: tmdb,
                cinemetaIMDb: imdb,
                titleKey: entryURL,
                name: title,
                year: year,
                season: nil,
                number: 1,
                entryURL: entryURL
            ) { tmdbID in
                let imdb = ref.id.split(separator: ":").first.map(String.init)
                return SkyStreamTitle(
                    title: title,
                    originalTitle: nil,
                    year: nil,
                    tmdbId: tmdbID,
                    imdbId: imdb.flatMap { $0.hasPrefix("tt") ? $0 : nil }
                )
            }
        }
    }

    /// Web streams (the remembered add-on's first, unless Play best match was asked for; the plugins' after the
    /// add-ons'), then the torrents as offers.
    private static func playStreams(
        app: AppModel,
        entryURL: String,
        _ live: StreamLookup,
        ref: StremioRef,
        prefersRemembered: Bool
    ) async -> [MediaStream] {
        let result = live.result
        var list = PluginStreamOrder.pluginsLast(result.streams, plugins: live.pluginNames)
        if prefersRemembered, let remembered = app.media.stremio.rememberedAddon(for: entryURL) {
            list = list.filter { $0.label == remembered } + list.filter { $0.label != remembered }
        }
        return await list + StreamOffers.offers(result.torrents, episode: Self.episode(of: ref))
    }

    /// Season and episode of an IMDb series id (`tt…:1:5`), for season packs; nil otherwise.
    static func episode(of ref: StremioRef) -> (season: Int, number: Int)? {
        let parts = ref.id.split(separator: ":")
        guard ref.type == "series", parts.count >= 3, parts[0].hasPrefix("tt"),
              let season = Int(parts[parts.count - 2]), let number = Int(parts[parts.count - 1]), number >= 1
        else { return nil }
        return (season, number)
    }
}

/// Writes a Stremio meta into the media tables, the same way the episode update service would.
enum StremioEntryStore {
    @MainActor
    static func store(
        _ meta: StremioMeta,
        target: MediaTarget,
        database: AppDatabase,
        now: Millis = .now,
        extensionTypes: [String]? = nil
    ) async throws -> MediaUpdateStore.Result {
        let isAnime = StremioAnimeKind.isAnime(id: meta.id, genres: meta.genres, extensionTypes: extensionTypes)
        let kind: MediaKind = isAnime ? .anime : meta.isMovie ? .movie : .tv
        var record = MediaRecord(kind: kind, sourceID: MediaRecord.stremioSourceID, url: target.url, title: meta.name)
        record.thumbnailURL = meta.poster ?? target.coverURL
        var saved = try await database.networkToLocalMedia(record)
        // A title moved to Anime (`docs/stremio-anime-detect.md`) stays anime.
        saved.kind = saved.kind == .anime ? .anime : kind
        saved.title = meta.name.isEmpty ? saved.title : meta.name
        saved.description = meta.description ?? saved.description
        saved.genre = meta.genres.isEmpty ? saved.genre : meta.genres.joined(separator: ", ")
        saved.thumbnailURL = meta.poster ?? saved.thumbnailURL
        saved.backgroundURL = meta.background ?? saved.backgroundURL
        saved.year = meta.year ?? saved.year
        saved.initialized = true
        saved = try await database.save(saved)
        guard let id = saved.id else { return MediaUpdateStore.Result(media: saved, added: 0) }
        let ids = Dictionary(StremioLibrary.externalIDs(meta).map { ($0.key, $0.value) }) { first, _ in first }
        try await database.setExternalIDs(mediaID: id, ids)
        let records = episodeRecords(meta, mediaID: id)
        let added = try await database.syncEpisodes(records, mediaID: id, now: now)
        return MediaUpdateStore.Result(media: saved, added: added)
    }

    /// The entry's episode rows for a Stremio meta (also used when "Watching from" moves an anime here).
    static func episodeRecords(_ meta: StremioMeta, mediaID id: Int64) -> [MediaEpisodeRecord] {
        StremioLibrary.episodes(meta).enumerated().map { index, episode in
            var row = MediaEpisodeRecord(
                mediaID: id,
                url: episode.url,
                name: episode.title ?? (meta.isMovie ? meta.name : "Episode \(MediaTimeText.number(episode.number))"),
                episodeNumber: episode.number,
                sourceOrder: index
            )
            row.seasonNumber = episode.season.map(Double.init) ?? -1
            row.previewURL = episode.thumbnail
            row.summary = episode.overview
            row.dateUpload = episode.releasedMs ?? 0
            return row
        }
    }
}

extension CinemetaMeta {
    /// The show page's view of a Stremio meta (from Cinemeta or another meta add-on).
    init(stremio meta: StremioMeta) {
        self.init(imdbID: meta.imdbID ?? meta.id)
        cast = meta.cast
        directors = meta.directors
        writers = meta.writers
        genres = meta.genres
        imdbRating = meta.imdbRating.flatMap { $0 > 0 ? $0 : nil }
        runtime = meta.runtime
        releaseInfo = meta.releaseInfo
        country = meta.country
        awards = meta.awards
        background = meta.background
        name = meta.name
        poster = meta.poster
        description = meta.description
        tmdbID = meta.tmdbID.map(Int.init)
        trailers = meta.trailers
        for video in meta.videos {
            guard let season = video.season, let episode = video.episode else { continue }
            videos[Key(season: season, episode: episode)] = EpisodeExtra(
                airDate: video.releasedMs.map { Date(timeIntervalSince1970: Double($0) / 1000) },
                rating: video.rating.flatMap { $0 > 0 ? $0 : nil },
                title: video.title,
                image: video.thumbnail
            )
        }
    }
}
