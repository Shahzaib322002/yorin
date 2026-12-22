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
        cinemetaIMDb: String? = nil,
        titleKey: String? = nil,
        name: String? = nil,
        year: Int? = nil,
        season: Int?,
        number: Double,
        entryURL: String? = nil,
        title: @escaping @MainActor (String) -> SkyStreamTitle?
    ) async -> [StreamProviderJob] {
        let hub = app.media.stremio
        await hub.start()
        // A title from a CloudStream engine's catalog has an id (`cs3:…`) only that engine knows: every other
        // add-on and plugin is asked with the IMDb id the meta gave (stored on the entry), or left out.
        // The meta's own `imdb_id` and `moviedb_id` are stored with the entry; a title whose meta had neither is
        // looked up in Cinemeta by name and year (an exact-ish match only).
        // `cinemetaIMDb` is the meta's id, which is the `cs3:…` id itself when the meta gave no `imdb_id`.
        var imdb = cinemetaIMDb.flatMap { StremioParser.isIMDbID($0) ? $0 : nil }
        var tmdb = cinemetaTMDB
        if let mediaID {
            let stored = await app.mediaTracking.externalIDs(mediaID: mediaID)
            imdb = imdb ?? stored["imdb"].flatMap { StremioParser.isIMDbID($0) ? $0 : nil }
            tmdb = tmdb ?? stored["tmdb"].flatMap { Int($0) }
        }
        if StremioLibrary.hasEngineOnlyID(ref) {
            var via = imdb == nil ? "none" : "meta"
            if imdb == nil {
                let found = await EngineTitleIDs.resolve(
                    database: app.database,
                    key: titleKey ?? entryURL ?? ref.id,
                    mediaID: mediaID,
                    name: name,
                    year: year,
                    movie: ref.type == "movie"
                )
                if let found {
                    imdb = found.imdb
                    tmdb = tmdb ?? found.tmdb
                    via = "cinemeta"
                } else {
                    NSLog("STREAMLOOKUP no IMDb match for an engine title; other providers are left out")
                }
            }
            NSLog("%@", EngineTitleIDs.logLine(title: name ?? "?", year: year, imdb: imdb, tmdb: tmdb, via: via))
        }
        let shared = StremioLibrary.imdbRef(for: ref, imdb: imdb, season: season, number: number)
        var answering = hub.streamAddons(type: ref.type, videoID: ref.id)
        var askedRef: [String: StremioRef] = [:]
        if let shared {
            for addon in hub.streamAddons(type: shared.type, videoID: shared.id)
                where !answering.contains(where: { $0.manifestURL == addon.manifestURL }) {
                answering.append(addon)
                askedRef[addon.manifestURL] = shared
            }
        }
        // An anime switched to a CloudStream extension ("Watching from") asks that extension first, whatever its
        // manifest says about this id.
        if let entryURL,
           let key = UserDefaults.standard.string(forKey: MediaSourceSwitcher.extensionKey(url: entryURL)),
           let chosen = hub.addons.first(where: { $0.key == key })?.ref, chosen.isUsable,
           chosen.manifest.serves(resource: "stream") {
            let pool = answering + (answering.contains { $0.manifestURL == chosen.manifestURL } ? [] : [chosen])
            answering = CloudStreamChoice.ordered(pool.map(\.manifestURL), chosen: chosen.manifestURL)
                .compactMap { url in pool.first { $0.manifestURL == url } }
        }
        var jobs = answering.map { addon in
            let ask = askedRef[addon.manifestURL] ?? ref
            return StreamProviderJob(id: addon.manifestURL, name: addon.name, timeout: hub.lookupTimeout(for: addon)) {
                try await hub.streams(from: addon, type: ask.type, videoID: ask.id)
            }
        }
        let pluginRef = shared ?? ref
        let plugins = app.media.plugins
        let type: NuvioMediaType = ref.type == "movie" ? .movie : .tv
        let providers = plugins.providers(type)
        guard !providers.isEmpty else { return jobs }
        let database = app.database
        let request = Task { @MainActor in
            await plugins.request(
                database: database,
                mediaID: mediaID,
                cinemetaTMDB: tmdb,
                ref: pluginRef,
                season: season,
                number: number
            )
        }
        jobs += providers.map { provider in
            StreamProviderJob(id: provider.key, name: provider.name, isPlugin: true) {
                switch await request.value {
                case nil:
                    StremioStreamResult()
                case let .failure(why):
                    // No TMDB/IMDb id to ask with: not a failure of the plugin, so its row is left out.
                    throw StreamProviderSkipped(reason: why.message)
                case let .success(request):
                    try await plugins.streams(key: provider.key, request: request, title: title(request.tmdbID))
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
            StreamProviderJob(id: addon.manifestURL, name: addon.name, timeout: hub.lookupTimeout(for: addon)) {
                guard let ids = await lookup.value else {
                    throw StreamProviderSkipped(reason: "no anime ids for this title")
                }
                guard let ask = AnimeStremioBridge.requests([addon], refs: ids.refs).first else {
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
                    throw StreamProviderSkipped(reason: "This anime has no TMDB id on ani.zip")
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
