import Foundation
import MangaData
import MediaCore
import MediaRuntime
import SwiftUI

/// A `PlaybackSession` on its way to the full screen player.
struct PresentedPlayback: Identifiable {
    let id = UUID()
    let session: PlaybackSession
}

enum MediaPlaybackError: LocalizedError {
    case sourceMissing(String)
    case noEpisodes

    var errorDescription: String? {
        switch self {
        case let .sourceMissing(name): "\(name) isn't installed. Install it from Sources to watch."
        case .noEpisodes: "This title has no episodes yet."
        }
    }
}

/// Builds the player's session from what the detail page has: the stored episodes, where to start, how to resolve
/// streams (the source's `getVideoSources`) and where progress goes (`MediaPlaybackStore`).
enum MediaPlaybackBuilder {
    typealias StreamLoader = @Sendable (_ episodeURL: String, _ category: String?) async throws -> [MediaStream]

    /// Player episodes in watching order (season, then number).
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

    /// The episode Play starts: the last one watched while unfinished, else the first unseen after it, else the
    /// first unseen, else the first.
    static func resumeEpisode(_ episodes: [PlayerEpisode], lastWatchedID: Int64?) -> PlayerEpisode? {
        if let lastWatchedID, let index = episodes.firstIndex(where: { $0.id == lastWatchedID }) {
            if !episodes[index].seen {
                return episodes[index]
            }
            if let next = episodes[(index + 1)...].first(where: { !$0.seen }) {
                return next
            }
        }
        return episodes.first { !$0.seen } ?? episodes.first
    }

    /// Where to start and how to play, apart from the title and its episodes.
    struct Options {
        /// nil = resume (`resumeEpisode`).
        var startEpisodeID: Int64?
        /// 0 for "Play from the start".
        var startPositionMs: Int64?
        var lastWatchedID: Int64?
        var malID: Int?
        var preferredKind: StreamKind?
        var incognito = false
    }

    static func session(
        media: MediaRecord,
        episodes records: [MediaEpisodeRecord],
        options: Options,
        store: (any PlaybackStore)?,
        loader: @escaping StreamLoader
    ) throws -> PlaybackSession {
        let episodes = playerEpisodes(records)
        let start = options.startEpisodeID.flatMap { id in episodes.first { $0.id == id } }
            ?? resumeEpisode(episodes, lastWatchedID: options.lastWatchedID)
        guard let start else { throw MediaPlaybackError.noEpisodes }
        let urls = Dictionary(records.compactMap { record in record.id.map { ($0, record.url) } }) { first, _ in first }
        let preferredKind = options.preferredKind
        let category = Self.category(preferredKind)
        var session = PlaybackSession(
            mediaID: media.id,
            title: media.title,
            kind: media.kind,
            episodes: episodes,
            startEpisodeID: start.id,
            startPositionMs: options.startPositionMs,
            resolve: { episode in
                guard let url = urls[episode.id] else { return [] }
                return try await loader(SubDubChoice.episodeURL(url, kind: preferredKind), category)
            },
            store: options.incognito ? nil : store,
            malID: options.malID,
            preferredKind: options.preferredKind,
            incognito: options.incognito
        )
        // The kind the player wants goes to the source both ways: as the category, and in the episode address for
        // sources that read it from there (`example://sub/…`).
        session.resolveKind = { episode, kind in
            guard let url = urls[episode.id] else { return [] }
            return try await loader(SubDubChoice.episodeURL(url, kind: kind), Self.category(kind))
        }
        session.artworkURL = (media.backgroundURL ?? media.thumbnailURL).flatMap(URL.init(string:))
        session.synopsis = media.description
        // OpenSubtitles needs the IMDb id; it is looked up when the player asks (also in incognito: a read).
        if let live = store as? MediaPlaybackStore, let mediaID = media.id {
            let database = live.database
            session.externalIDs = { await (try? database.externalIDs(mediaID: mediaID)) ?? [:] }
        }
        return session
    }

    /// A live lookup's late answers (`StreamLookup`): the providers still searching when Play started join the
    /// player's list as soon as the first stream starts.
    static func withRest(
        _ session: PlaybackSession,
        records: [MediaEpisodeRecord],
        rest: @escaping @Sendable (String) async -> [MediaStream]
    ) -> PlaybackSession {
        var session = session
        let urls = Dictionary(records.compactMap { record in record.id.map { ($0, record.url) } }) { first, _ in first }
        session.fallback = { episode in
            guard let url = urls[episode.id] else { return [] }
            return await rest(url)
        }
        session.fallbackJoinsAtStart = true
        return session
    }

    /// The source category for a kind: "sub", "dub" or nil.
    static func category(_ kind: StreamKind?) -> String? {
        kind.flatMap { $0 == .dub ? "dub" : $0 == .sub ? "sub" : nil }
    }

    /// The live loader: the source's `getVideoSources` (sub or dub as the category). Each lookup goes into source
    /// health (success, the error, or "No streams").
    static func loader(host: MediaSourceHost, sourceID: Int64? = nil) -> StreamLoader {
        { url, category in
            do {
                let streams = try await host.getVideoSources(
                    episodeUrl: url,
                    options: MediaCallOptions(category: category)
                )
                if let sourceID {
                    await SourceHealthMonitor.shared.record(
                        sourceID,
                        .streams,
                        error: streams.isEmpty ? NoStreamsFound() : nil
                    )
                }
                return streams
            } catch {
                if let sourceID {
                    await SourceHealthMonitor.shared.record(sourceID, .streams, error: error)
                }
                throw error
            }
        }
    }

    /// What source health records when a lookup answers with nothing.
    struct NoStreamsFound: LocalizedError {
        var errorDescription: String? {
            "No streams"
        }
    }

    /// Continue watching: the entry's stored episodes, resuming the history's episode.
    @MainActor
    static func resume(_ item: MediaHistoryItem, app: AppModel, incognito: Bool) async throws -> PresentedPlayback {
        try await resume(media: item.media, episode: item.episode, app: app, incognito: incognito)
    }

    /// Plays `episode` of `media` (from `startPositionMs` when given, else from its saved position).
    @MainActor
    static func resume(
        media: MediaRecord,
        episode: MediaEpisodeRecord,
        app: AppModel,
        incognito: Bool,
        startPositionMs: Int64? = nil
    ) async throws -> PresentedPlayback {
        let item = (media: media, episode: episode)
        let database = app.database
        let records = try await database.episodes(mediaID: item.media.id ?? 0)
        let streams: StreamLoader
        var reporter: JellyfinReporter?
        let stremio = item.media.sourceID == MediaRecord.stremioSourceID
            ? MediaDetailModel.stremioPlay(
                app: app,
                entryURL: item.media.url,
                mediaID: item.media.id,
                title: item.media.title,
                year: item.media.year
            ) : nil
        if let stremio {
            streams = stremio.loader
        } else if app.media.jellyfin.isServer(item.media.sourceID) {
            let playback = try JellyfinEntryStore.playback(
                app: app,
                sourceID: item.media.sourceID,
                records: records,
                incognito: incognito
            )
            streams = playback.loader
            reporter = playback.reporter
        } else if app.media.shares.isShare(item.media.sourceID) {
            streams = try ShareHub.loader(app.media.shares.browser(item.media.sourceID))
        } else if LocalVideos.isLocalVideo(item.media.sourceID) {
            streams = LocalVideos.loader()
        } else {
            guard let host = await app.media.host(for: item.media.sourceID) else {
                throw MediaPlaybackError.sourceMissing(app.media.sourceName(id: item.media.sourceID))
            }
            streams = loader(host: host, sourceID: item.media.sourceID)
        }
        let ids = await (try? database.externalIDs(mediaID: item.media.id ?? 0)) ?? [:]
        let options = Options(
            startEpisodeID: item.episode.id,
            startPositionMs: startPositionMs,
            malID: ids[MediaExternalProvider.mal].flatMap(Int.init),
            preferredKind: PlayerSettings.shared.preferredKind,
            incognito: incognito
        )
        var session = try session(
            media: item.media,
            episodes: records,
            options: options,
            store: MediaPlaybackStore(database: database),
            loader: streams
        )
        if let stremio {
            session.imdbID = ids[MediaExternalProvider.imdb] ?? StremioLibrary.imdbID(fromURL: item.media.url)
            session = withRest(session, records: records, rest: stremio.rest)
        } else if reporter != nil || app.media.jellyfin.isServer(item.media.sourceID) {
            session.imdbID = ids[MediaExternalProvider.imdb]
            session = JellyfinEntryStore.withReports(session, reporter: reporter)
        }
        session = withOffline(session, app: app)
        return PresentedPlayback(session: withTracking(withLibraryRefresh(session), app: app))
    }

    /// Sends watched episodes to the linked trackers of the title's kind (the player's `onWatched`), scrobbles play /
    /// pause / close to Trakt and Simkl, shows the toasts in the player, and asks "Track on …?" a moment after a
    /// title with nothing linked starts.
    @MainActor
    static func withTracking(_ session: PlaybackSession, app: AppModel) -> PlaybackSession {
        guard let mediaID = session.mediaID else { return session }
        var session = withNowPlaying(session, app: app)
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
            await tracking.playbackStarted(mediaID: mediaID, incognito: incognito)
        }
        return session
    }

    /// Bumps the library version when the player closes, so Continue watching and progress refresh.
    @MainActor
    static func withLibraryRefresh(_ session: PlaybackSession) -> PlaybackSession {
        var session = session
        let previous = session.callbacks.onClose
        session.callbacks.onClose = {
            previous?()
            MediaModeStore.shared.libraryChanged()
        }
        return session
    }
}

extension View {
    /// Presents the player full screen for `playback`.
    func mediaPlayback(_ playback: Binding<PresentedPlayback?>) -> some View {
        fullScreenCover(item: playback) { presented in
            PlayerView(session: presented.session)
        }
    }
}
