import Foundation
import MangaCore
import MangaData
import MediaCore
import YorinAccount

/// Publishes what the player is playing (Continue on): on play, pause, seek, episode change and close, and every 60 s
/// while playing. One per player session; incognito sessions get none. Reads the player's callbacks only, so playback
/// never waits for it.
@MainActor
final class NowPlayingVideoHooks {
    private let app: AppModel
    private let mediaID: Int64
    private let lastEpisodeID: Int64?
    private let showsEpisodes: Bool
    private var media: MediaRecord?
    private var episode: PlayerEpisode
    private var state: NowPlayingRecord.State = .paused
    private var positionMs: Int64 = 0
    private var durationMs: Int64 = 0
    private var positionAt = Date()
    private var watchedLast = false
    private var beat: Task<Void, Never>?
    /// The title's AniList id from its tracker link (0: none), read once for Discord presence.
    private var anilistID: Int64?
    /// The player closed: a lookup still running must not put the activity back.
    private var presenceClosed = false

    /// A position further than this from where playback would be is a seek.
    private static let seekJumpMs: Int64 = 3000

    init?(session: PlaybackSession, app: AppModel) {
        guard let mediaID = session.mediaID, let start = session.startEpisode else { return nil }
        self.app = app
        self.mediaID = mediaID
        episode = start
        lastEpisodeID = session.episodes.last?.id
        showsEpisodes = session.showsEpisodes
    }

    /// Where playback is now: the last report, run on while playing.
    private var estimatedMs: Int64 {
        guard state == .playing else { return positionMs }
        let running = positionMs + Int64(Date().timeIntervalSince(positionAt) * 1000)
        return durationMs > 0 ? min(running, durationMs) : running
    }

    // MARK: Player callbacks

    func playback(_ event: PlaybackEvent, episode: PlayerEpisode, positionMs: Int64, durationMs: Int64) {
        self.episode = episode
        self.positionMs = positionMs
        self.durationMs = durationMs
        positionAt = Date()
        switch event {
        case .play:
            state = .playing
            startBeat()
        case .pause:
            state = .paused
            beat?.cancel()
        case .close:
            state = .paused
            beat?.cancel()
        }
        publish(finishing: event != .play)
        presenceClosed = event == .close
        if event == .close {
            app.discord.stop()
        } else {
            sharePresence()
        }
    }

    func progress(_ episode: PlayerEpisode, _ progress: MediaProgress) {
        let expected = estimatedMs
        self.episode = episode
        positionMs = progress.positionMs
        if progress.durationMs > 0 {
            durationMs = progress.durationMs
        }
        positionAt = Date()
        if state == .playing, abs(progress.positionMs - expected) > Self.seekJumpMs {
            publish(finishing: false)
            sharePresence()
        }
    }

    func episodeChanged(_ episode: PlayerEpisode) {
        self.episode = episode
        positionMs = episode.positionMs
        durationMs = episode.durationMs
        positionAt = Date()
        watchedLast = false
        if state == .playing {
            publish(finishing: false)
            sharePresence()
        }
    }

    func watched(_ episode: PlayerEpisode) {
        if episode.id == lastEpisodeID {
            watchedLast = true
        }
    }

    // MARK: Discord presence

    /// Hands what is playing to Discord Rich Presence (`docs/discord-presence.md`). Independent of the account: it
    /// runs before, and without, Continue on's sign-in gate. Nothing is read from the database while it is off.
    private func sharePresence() {
        guard app.discord.enabled else { return }
        let episode = episode
        let paused = state != .playing
        let position = estimatedMs
        let duration = durationMs
        Task { [weak self] in
            guard let self else { return }
            if media == nil {
                media = try? await app.database.media(id: mediaID)
            }
            guard let media, !presenceClosed else { return }
            if anilistID == nil {
                let tracks = await (try? app.database.mediaTracks(mediaID: mediaID)) ?? []
                anilistID = tracks.first { $0.trackerID == TrackerID.aniList.rawValue }?.remoteID ?? 0
            }
            var event = DiscordPresence.Event(
                kind: showsEpisodes && media.kind != .movie ? .episode : .movie,
                title: media.title
            )
            event.playback = paused ? .paused : .playing
            if event.kind == .episode {
                event.season = episode.isSpecial ? 0 : episode.season.map(Double.init)
                event.episode = episode.number
                let name = episode.title.trimmingCharacters(in: .whitespaces)
                event.unitTitle = name.isEmpty ? nil : name
            }
            event.year = media.year
            event.positionMs = position
            event.durationMs = duration
            event.cover = media.thumbnailURL ?? media.backgroundURL
            event.anilistId = anilistID.flatMap { $0 > 0 ? $0 : nil }
            event.adult = DiscordPresence.looksAdult(genres: media.genre)
            guard !presenceClosed else { return }
            app.discord.update(event)
        }
    }

    // MARK: Publishing

    private func startBeat() {
        beat?.cancel()
        beat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: NowPlayingPublisher.heartbeat)
                guard !Task.isCancelled, let self, state == .playing else { return }
                publish(finishing: false)
            }
        }
    }

    /// `finishing`: the player paused or closed, so the last episode being watched ends the title.
    private func publish(finishing: Bool) {
        let state = finishing && watchedLast && episode.id == lastEpisodeID ? NowPlayingRecord.State.finished : state
        let episode = episode
        let position = state == .finished ? durationMs : estimatedMs
        let duration = durationMs
        Task { [weak self] in
            guard let self else { return }
            let built = await record(state: state, episode: episode, position: position, duration: duration)
            if let built {
                app.nowPlaying.publish(built)
            }
        }
    }

    private func record(
        state: NowPlayingRecord.State,
        episode: PlayerEpisode,
        position: Int64,
        duration: Int64
    ) async -> NowPlayingRecord? {
        guard app.nowPlaying.isActive, let device = app.nowPlaying.deviceID else { return nil }
        if media == nil {
            media = try? await app.database.media(id: mediaID)
        }
        guard let media, let unit = Self.unitKey(episode, media: media) else { return nil }
        return NowPlayingRecord(
            deviceId: device,
            deviceName: "",
            kind: .media,
            itemKey: CloudKeys.media(source: media.sourceID, url: media.url),
            title: media.title,
            cover: media.thumbnailURL ?? media.backgroundURL,
            unitKey: unit,
            unitLabel: showsEpisodes ? episode.shortLabel.replacingOccurrences(of: "·", with: " ") : "",
            position: position,
            length: duration,
            source: .init(id: String(media.sourceID), name: app.media.sourceName(id: media.sourceID)),
            state: state,
            at: app.nowPlaying.serverNowMs
        )
    }

    /// The sync unit key of a player episode (`ep:<season>:<number>`, movies `ep:0:1`).
    static func unitKey(_ episode: PlayerEpisode, media: MediaRecord) -> String? {
        CloudKeys.episode(
            kind: media.kind,
            season: episode.isSpecial ? 0 : Double(episode.season ?? -1),
            mediaSeason: media.seasonNumber,
            number: episode.number
        )
    }
}

@MainActor
extension MediaPlaybackBuilder {
    /// Publishes the player's state to the account's other devices (Continue on). Incognito shares nothing.
    static func withNowPlaying(_ session: PlaybackSession, app: AppModel) -> PlaybackSession {
        guard !session.incognito, let hooks = NowPlayingVideoHooks(session: session, app: app) else { return session }
        var session = session
        let playback = session.callbacks.onPlayback
        session.callbacks.onPlayback = { event, episode, position, duration in
            playback?(event, episode, position, duration)
            hooks.playback(event, episode: episode, positionMs: position, durationMs: duration)
        }
        let progress = session.callbacks.onProgress
        session.callbacks.onProgress = { episode, value in
            progress?(episode, value)
            hooks.progress(episode, value)
        }
        let change = session.callbacks.onEpisodeChange
        session.callbacks.onEpisodeChange = { episode in
            change?(episode)
            hooks.episodeChanged(episode)
        }
        let watched = session.callbacks.onWatched
        session.callbacks.onWatched = { episode in
            watched?(episode)
            hooks.watched(episode)
        }
        return session
    }
}
