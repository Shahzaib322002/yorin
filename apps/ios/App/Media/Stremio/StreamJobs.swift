import Foundation
import MediaCore
import MediaRuntime

/// The providers a title's live stream list asks (`StreamLookup`): every add-on that answers it, then every plugin.
@MainActor
enum StreamJobs {
    /// A Movies & TV episode or movie (a Stremio video id): the add-ons, then the plugins (TMDB id looked up once,
    /// shared by every plugin row).
    static func stremio(
        app: AppModel,
        ref: StremioRef,
        mediaID: Int64?,
        cinemetaTMDB: Int?,
        season: Int?,
        number: Double,
        title: @escaping @MainActor (String) -> SkyStreamTitle?
    ) async -> [StreamProviderJob] {
        let hub = app.media.stremio
        await hub.start()
        var jobs = hub.streamAddons(type: ref.type, videoID: ref.id).map { addon in
            StreamProviderJob(id: addon.manifestURL, name: addon.name) {
                try await hub.streams(from: addon, type: ref.type, videoID: ref.id)
            }
        }
        let plugins = app.media.plugins
        let type: NuvioMediaType = ref.type == "movie" ? .movie : .tv
        let providers = plugins.providers(type)
        guard !providers.isEmpty else { return jobs }
        let database = app.database
        let request = Task { @MainActor in
            await plugins.request(
                database: database,
                mediaID: mediaID,
                cinemetaTMDB: cinemetaTMDB,
                ref: ref,
                season: season,
                number: number
            )
        }
        jobs += providers.map { provider in
            StreamProviderJob(id: provider.key, name: provider.name, isPlugin: true) {
                switch await request.value {
                case nil:
                    return StremioStreamResult()
                case let .failure(why):
                    throw why
                case let .success(request):
                    return try await plugins.streams(key: provider.key, request: request, title: title(request.tmdbID))
                }
            }
        }
        return jobs
    }

    /// An anime episode (`docs/stremio-anime.md`): every add-on that answers anime ids, asked for the Kitsu, MAL or
    /// IMDb id it takes, then every plugin, asked by the TMDB id ani.zip maps the AniList entry to (TV episodes by
    /// ani.zip's TVDB season and episode, which TMDB mostly shares). Ids are looked up once, only when a row asks.
    static func anime(
        app: AppModel,
        mediaID: Int64?,
        episode: PlayerEpisode,
        movie: Bool,
        title: String?,
        asked: StreamKind?,
        anilistID: Int64?,
        seasonEpisode: Int?
    ) async -> [StreamProviderJob] {
        let hub = app.media.stremio
        await hub.start()
        let addons = hub.animeRefs
        let plugins = app.media.plugins
        let pluginProviders = plugins.providers(.movie) + plugins.providers(.tv)
        guard !addons.isEmpty || !pluginProviders.isEmpty else { return [] }
        let lookup = Task { @MainActor in
            await MediaPlaybackBuilder.animeIDs(
                app: app,
                mediaID: mediaID,
                episode: episode,
                movie: movie,
                anilistID: anilistID,
                seasonEpisode: seasonEpisode,
                title: title
            )
        }
        var jobs = addons.map { addon in
            StreamProviderJob(id: addon.manifestURL, name: addon.name) {
                guard let ids = await lookup.value,
                      let ask = AnimeStremioBridge.requests([addon], refs: ids.refs).first else {
                    return StremioStreamResult()
                }
                let result = try await hub.streams(from: addon, type: ask.ref.type, videoID: ask.ref.id)
                return AnimeStremio.classified(result, title: title, asked: asked)
            }
        }
        var seen = Set<String>()
        jobs += pluginProviders.filter { seen.insert($0.key).inserted }.map { provider in
            StreamProviderJob(id: provider.key, name: provider.name, isPlugin: true) {
                guard let ids = await lookup.value, let request = ids.pluginRequest else {
                    throw NuvioDownloadError("This anime has no TMDB id on ani.zip")
                }
                guard plugins.providers(request.mediaType).contains(where: { $0.key == provider.key }) else {
                    return StremioStreamResult()
                }
                let hint = title.map {
                    SkyStreamTitle(title: $0, originalTitle: nil, year: nil, tmdbId: request.tmdbID, imdbId: ids.imdb)
                }
                let result = try await plugins.streams(key: provider.key, request: request, title: hint)
                return AnimeStremio.classified(result, title: title, asked: asked)
            }
        }
        return jobs
    }
}
