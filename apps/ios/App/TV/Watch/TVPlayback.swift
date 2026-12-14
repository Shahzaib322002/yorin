import Foundation
import MangaData
import MediaCore
import MediaRuntime

/// Where a title's streams come from on the TV.
enum TVProvider: Hashable {
    /// The Stremio add-ons (`series/tt…` episode urls).
    case stremio
    /// One installed media extension.
    case source(Int64)
    /// A Jellyfin or Emby server's title (`media.source_id` is the server account).
    case server(Int64)
    #if DEBUG
        /// The seeded library: the bundled player fixtures.
        case fixture
    #endif
}

/// A title ready to play: its library record and stored episodes.
struct TVPlayable {
    var media: MediaRecord
    var records: [MediaEpisodeRecord]
    var provider: TVProvider

    var isAnime: Bool {
        media.kind == .anime
    }

    var isMovie: Bool {
        media.kind == .movie
    }

    func record(id: Int64?) -> MediaEpisodeRecord? {
        records.first { $0.id == id }
    }
}

enum TVPlaybackError: LocalizedError {
    case notInstalled(String)
    case noEpisodes
    case noMatch(String)

    var errorDescription: String? {
        switch self {
        case let .notInstalled(name): "\(name) isn't installed on this Apple TV. Send it from your iPhone (Settings › Send to TV)."
        case .noEpisodes: "This title has no episodes yet."
        case let .noMatch(name): "\(name) doesn't have this title."
        }
    }
}

/// A source that needs a WebView: not usable on tvOS, so it is marked and left out of Play.
struct TVNeedsPhone: LocalizedError {
    var errorDescription: String? {
        "Needs a phone"
    }
}

/// Builds the player's session from the title page's data, the way `MediaPlaybackBuilder` does on iOS: the stored
/// episodes in watching order, the resume episode, a resolver over the live provider lookup (`StreamLookup`) and the
/// database as the progress store.
@MainActor
enum TVPlayback {
    // MARK: Playables

    static func playable(mediaID: Int64, app: TVModel) async throws -> TVPlayable {
        guard let media = try await app.database.media(id: mediaID) else { throw TVPlaybackError.noEpisodes }
        let records = try await app.database.episodes(mediaID: mediaID)
        return TVPlayable(media: media, records: records, provider: provider(for: media, app: app))
    }

    static func provider(for media: MediaRecord, app: TVModel) -> TVProvider {
        if media.sourceID == MediaRecord.stremioSourceID {
            return .stremio
        }
        #if DEBUG
            if TVSeed.enabled, media.sourceID == 4242 {
                return .fixture
            }
        #endif
        if app.servers.isServer(media.sourceID) {
            return .server(media.sourceID)
        }
        return .source(media.sourceID)
    }

    /// A Stremio title stored in the library (not favourited) so progress has rows to go to.
    static func store(meta: StremioMeta, type: String, id: String, app: TVModel) async throws -> TVPlayable {
        let kind: MediaKind = meta.isMovie ? .movie : .tv
        var record = MediaRecord(
            kind: kind,
            sourceID: MediaRecord.stremioSourceID,
            url: "\(type)/\(id)",
            title: meta.name
        )
        record.thumbnailURL = meta.poster
        var saved = try await app.database.networkToLocalMedia(record)
        saved.kind = saved.kind == .anime ? .anime : kind
        saved.title = meta.name.isEmpty ? saved.title : meta.name
        saved.description = meta.description ?? saved.description
        saved.genre = meta.genres.isEmpty ? saved.genre : meta.genres.joined(separator: ", ")
        saved.thumbnailURL = meta.poster ?? saved.thumbnailURL
        saved.backgroundURL = meta.background ?? saved.backgroundURL
        saved.year = meta.year ?? saved.year
        saved.initialized = true
        saved = try await app.database.save(saved)
        guard let mediaID = saved.id else { throw TVPlaybackError.noEpisodes }
        let ids = Dictionary(StremioLibrary.externalIDs(meta).map { ($0.key, $0.value) }) { first, _ in first }
        try await app.database.setExternalIDs(mediaID: mediaID, ids)
        let rows = StremioLibrary.episodes(meta).enumerated().map { index, episode in
            var row = MediaEpisodeRecord(
                mediaID: mediaID,
                url: episode.url,
                name: episode.title ?? (meta.isMovie ? meta.name : "Episode \(Int(episode.number))"),
                episodeNumber: episode.number,
                sourceOrder: index
            )
            row.seasonNumber = episode.season.map(Double.init) ?? -1
            row.previewURL = episode.thumbnail
            row.summary = episode.overview
            row.dateUpload = episode.releasedMs ?? 0
            return row
        }
        _ = try await app.database.syncEpisodes(rows, mediaID: mediaID)
        return try await playable(mediaID: mediaID, app: app)
    }

    // MARK: Anime on a media extension

    static func identity(_ media: CatalogMedia) -> AnimeMatch.Identity {
        AnimeMatch.Identity(
            anilistID: media.id,
            malID: media.idMal,
            romaji: media.romaji ?? media.userPreferred ?? (media.english == nil ? media.title : nil),
            english: media.english,
            native: media.native,
            synonyms: media.synonyms,
            year: media.startYear,
            format: media.format,
            episodes: media.episodes
        )
    }

    static func candidate(_ item: MediaItem) -> AnimeMatch.Candidate {
        AnimeMatch.Candidate(
            url: item.url,
            title: item.title,
            englishTitle: item.englishTitle,
            year: item.year,
            type: item.type,
            episodes: item.extra["episodes"]?.int
        )
    }

    /// The source's own search results for `query`, best AniList score first.
    static func search(host: MediaSourceHost, query: String, catalog: CatalogMedia?) async throws -> [MediaItem] {
        let found = try await host.search(query: query, page: 1)
        guard let catalog else { return found }
        let ranked = AnimeMatch.rank(identity(catalog), found.map(candidate))
        return ranked.compactMap { entry in found.first { $0.url == entry.candidate.url } }
    }

    /// The source's entry for the anime: the remembered mapping, else a confident automatic match (remembered).
    static func match(catalog: CatalogMedia, sourceID: Int64, app: TVModel) async throws -> MediaItem {
        guard let host = await app.media.host(for: sourceID) else {
            throw TVPlaybackError.notInstalled(app.media.source(id: sourceID)?.name ?? "This source")
        }
        let name = app.media.source(id: sourceID)?.name ?? "This source"
        let saved = await (
            try? app.database.mediaMappings(catalogProvider: "anilist", catalogID: String(catalog.id))
        ) ??
            []
        if let row = saved.first(where: { $0.sourceID == sourceID }) {
            return MediaItem(json: .object(["title": .string(catalog.title), "url": .string(row.url)]))
        }
        let who = identity(catalog)
        for query in who.queries(max: 3) {
            let found = try await recording(sourceID, app: app) { try await host.search(query: query, page: 1) }
            let ranked = AnimeMatch.rank(who, found.map(candidate))
            if let best = ranked.first, best.score >= AnimeMatch.accept,
               let item = found.first(where: { $0.url == best.candidate.url }) {
                try? await app.database.saveMediaMapping(MediaMappingRecord(
                    catalogProvider: "anilist",
                    catalogID: String(catalog.id),
                    sourceID: sourceID,
                    url: item.url,
                    manual: false,
                    updatedAt: .now
                ))
                return item
            }
        }
        throw TVPlaybackError.noMatch(name)
    }

    /// "Choose another": the viewer's pick wins from now on.
    static func choose(catalog: CatalogMedia, sourceID: Int64, url: String, app: TVModel) async {
        try? await app.database.saveMediaMapping(MediaMappingRecord(
            catalogProvider: "anilist",
            catalogID: String(catalog.id),
            sourceID: sourceID,
            url: url,
            manual: true,
            updatedAt: .now
        ))
    }

    /// Stores the matched entry and its episodes as a library title (not favourited).
    static func store(
        entry: MediaItem,
        catalog: CatalogMedia,
        sourceID: Int64,
        app: TVModel
    ) async throws -> TVPlayable {
        guard let host = await app.media.host(for: sourceID) else {
            throw TVPlaybackError.notInstalled(app.media.source(id: sourceID)?.name ?? "This source")
        }
        let episodes = try await recording(sourceID, app: app) { try await host.getEpisodes(url: entry.url) }
        guard !episodes.isEmpty else { throw TVPlaybackError.noEpisodes }
        var record = MediaRecord(kind: .anime, sourceID: sourceID, url: entry.url, title: catalog.title)
        record.thumbnailURL = catalog.cover ?? entry.cover
        record.backgroundURL = catalog.banner
        record.description = catalog.description
        record.year = catalog.startYear
        let saved = try await app.database.networkToLocalMedia(record)
        guard let mediaID = saved.id else { throw TVPlaybackError.noEpisodes }
        try await app.database.setExternalIDs(mediaID: mediaID, ["anilist": String(catalog.id)])
        let rows = episodes.enumerated().map { index, episode in
            var row = MediaEpisodeRecord(
                mediaID: mediaID,
                url: episode.url,
                name: episode.title ?? "Episode \(Int(episode.number))",
                episodeNumber: episode.number,
                sourceOrder: index
            )
            row.filler = episode.filler
            row.previewURL = episode.thumbnail
            return row
        }
        _ = try await app.database.syncEpisodes(rows, mediaID: mediaID)
        return try await playable(mediaID: mediaID, app: app)
    }

    /// Runs a source call; a Cloudflare or captcha challenge marks the source "Needs a phone".
    static func recording<T>(_ sourceID: Int64, app: TVModel, _ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch is ChallengeRequired {
            app.media.markNeedsPhone(sourceID)
            throw TVNeedsPhone()
        }
    }

    // MARK: Streams

    /// What a title's episode is remembered under in `StreamLookup`.
    nonisolated static func lookupKey(_ playable: TVPlayable, episodeURL: String) -> String {
        "tv|\(playable.media.id ?? 0)|\(episodeURL)"
    }

    /// The providers asked for an episode: the Stremio add-ons, or the title's own media extension.
    static func jobs(
        _ playable: TVPlayable,
        episodeURL: String,
        category: String?,
        app: TVModel
    ) async -> [StreamProviderJob] {
        switch playable.provider {
        case .stremio:
            guard let ref = StremioRef.parse(episodeURL) else { return [] }
            let addons = await TVCatalogService.addons(app.database)
            let client = TVCatalogService.shared.stremio
            return StremioSelection.answering(addons, resource: "stream", type: ref.type, id: ref.id).map { addon in
                StreamProviderJob(id: addon.manifestURL, name: addon.name) {
                    let streams = try await client.streams(
                        manifestURL: addon.manifestURL,
                        type: ref.type,
                        videoId: ref.id
                    )
                    return StremioStreams.map(streams, addonName: addon.name)
                }
            }
        case let .source(sourceID):
            guard let source = app.media.source(id: sourceID), !source.needsPhone else { return [] }
            let name = source.name
            return [StreamProviderJob(id: "src:\(sourceID)", name: name) {
                guard let host = await app.media.host(for: sourceID) else { throw TVPlaybackError.notInstalled(name) }
                let streams = try await recording(sourceID, app: app) {
                    try await host.getVideoSources(
                        episodeUrl: episodeURL,
                        options: MediaCallOptions(category: category)
                    )
                }
                return StremioStreamResult(playable: streams.map {
                    var stream = $0
                    stream.label = stream.label.map { "\(name) · \($0)" } ?? name
                    return StremioPlayable(stream: stream)
                })
            }]
        case let .server(sourceID):
            guard let client = try? app.servers.client(sourceID) else { return [] }
            let name = app.servers.server(sourceID)?.name ?? "Server"
            return [StreamProviderJob(id: "srv:\(sourceID)", name: name) {
                let info = try await client.playbackInfo(episodeURL)
                return StremioStreamResult(playable: info.streams.map {
                    var stream = $0.mediaStream(headers: client.headers)
                    stream.label = stream.label.map { "\(name) · \($0)" } ?? name
                    return StremioPlayable(stream: stream)
                })
            }]
        #if DEBUG
            case .fixture:
                return TVFixtures.jobs()
        #endif
        }
    }

    // MARK: Session

    /// A session for `playable`, starting at `startID` (nil = resume), with the picked streams first when given.
    static func session(
        _ playable: TVPlayable,
        startID: Int64?,
        startOver: Bool = false,
        picked: [MediaStream]? = nil,
        lockedSource: String? = nil,
        app: TVModel
    ) throws -> PlaybackSession {
        let episodes = playerEpisodes(playable.records)
        let start = episodes.first { $0.id == startID } ?? resumeEpisode(episodes)
        guard let start else { throw TVPlaybackError.noEpisodes }
        let urls = Dictionary(playable.records.compactMap { record in
            record.id.map { ($0, record.url) }
        }) { first, _ in
            first
        }
        let chooser = playable
        let key: @Sendable (String) -> String = { lookupKey(chooser, episodeURL: $0) }
        let resolve: PlaybackSession.Resolver = { episode in
            guard let url = urls[episode.id] else { return [] }
            if let picked, episode.id == start.id {
                return picked
            }
            return await Task { @MainActor in
                let lookup = await StreamLookup.shared(key: key(url)) {
                    await jobs(chooser, episodeURL: url, category: nil, app: app)
                }
                await lookup.firstPlayable()
                return lookup.result.streams
            }.value
        }
        var session = PlaybackSession(
            mediaID: playable.media.id,
            title: playable.media.title,
            kind: playable.media.kind,
            episodes: episodes,
            startEpisodeID: start.id,
            startPositionMs: startOver ? 0 : nil,
            resolve: resolve,
            store: MediaPlaybackStore(database: app.database)
        )
        session.artworkURL = (playable.media.backgroundURL ?? playable.media.thumbnailURL).flatMap(URL.init(string:))
        session.synopsis = playable.media.description
        session.pinnedStreamURL = picked?.first?.url
        session.lockedSource = lockedSource
        session.fallbackJoinsAtStart = true
        session.fallback = { episode in
            guard let url = urls[episode.id] else { return [] }
            return await Task { @MainActor in
                let lookup = await StreamLookup.shared(key: key(url)) {
                    await jobs(chooser, episodeURL: url, category: nil, app: app)
                }
                await lookup.finished()
                return lookup.result.streams
            }.value
        }
        if case let .server(sourceID) = playable.provider, !session.incognito,
           let client = try? app.servers.client(sourceID) {
            let items = Dictionary(playable.records.compactMap { record in
                record.id.map { ($0, record.url) }
            }) { first, _ in first }
            session = JellyfinEntryStore.withReports(session, reporter: JellyfinReporter(client: client, items: items))
        }
        if let mediaID = playable.media.id {
            session = withTracking(session, mediaID: mediaID, app: app)
        }
        return session
    }

    /// What iOS's `MediaPlayback.withTracking` does: watched episodes go to the linked trackers of the title's kind,
    /// Trakt and Simkl get play / pause / close scrobbles, the toasts show over the player, and "Track on …?" is
    /// bound a moment after a title with nothing linked starts.
    static func withTracking(_ session: PlaybackSession, mediaID: Int64, app: TVModel) -> PlaybackSession {
        var session = session
        let incognito = session.incognito
        let tracking = app.mediaTracking
        session.trackingToasts = tracking.toasts
        let hooks = TVScrobbleHooks(tracking: tracking, mediaID: mediaID, incognito: incognito)
        let previous = session.callbacks.onWatched
        session.callbacks.onWatched = { episode in
            previous?(episode)
            hooks.watched(episode)
        }
        if session.kind == .tv || session.kind == .movie {
            let previousPlayback = session.callbacks.onPlayback
            session.callbacks.onPlayback = { event, episode, positionMs, durationMs in
                previousPlayback?(event, episode, positionMs, durationMs)
                hooks.playback(event, episode: episode, positionMs: positionMs, durationMs: durationMs)
            }
        }
        Task {
            try? await Task.sleep(for: .seconds(3))
            await tracking.bindOnPlay(mediaID: mediaID, incognito: incognito)
        }
        return session
    }

    static func playerEpisodes(_ records: [MediaEpisodeRecord]) -> [PlayerEpisode] {
        records.compactMap { record -> PlayerEpisode? in
            guard let id = record.id else { return nil }
            return PlayerEpisode(
                id: id,
                number: record.episodeNumber,
                title: record.name,
                stillURL: record.previewURL.flatMap(URL.init(string:)),
                season: record.seasonNumber > 0 ? Int(record.seasonNumber) : nil,
                filler: record.filler,
                positionMs: record.positionMs,
                durationMs: record.durationMs,
                seen: record.seen,
                isSpecial: record.seasonNumber == 0
            )
        }
        .sorted { ($0.season ?? 0, $0.number) < ($1.season ?? 0, $1.number) }
    }

    /// The episode in progress, else the first unseen, else the first.
    static func resumeEpisode(_ episodes: [PlayerEpisode]) -> PlayerEpisode? {
        episodes.first { $0.positionMs > 0 && !$0.seen } ?? episodes.first { !$0.seen } ?? episodes.first
    }
}
