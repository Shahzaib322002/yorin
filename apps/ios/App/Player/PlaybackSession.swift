import Foundation
import MangaData
import MediaCore

/// One episode as the player sees it. `id` is the `media_episode` row id, so progress writes go straight to the
/// database; callers without rows (the debug launcher) pass made-up ids and no store.
struct PlayerEpisode: Identifiable, Hashable, Sendable {
    var id: Int64
    var number: Double
    var title: String
    var stillURL: URL?
    var season: Int?
    var filler = false
    /// Saved position and duration, from `media_episode`.
    var positionMs: Int64 = 0
    var durationMs: Int64 = 0
    var seen = false
    /// Season 0 (Specials). `season` stays nil for them, as streams, subtitles and trackers have always asked.
    var isSpecial = false

    /// The episodes panel's season: 1, 2, 3…, 0 for Specials, -1 for none (`EpisodePanelSeasons`).
    var panelSeason: Int {
        isSpecial ? 0 : season ?? EpisodePanelSeasons.noSeason
    }

    /// "E5", "E12.5".
    var numberLabel: String {
        number.rounded() == number ? "E\(Int(number))" : "E" + String(format: "%g", number)
    }

    /// "S1·E5" when a season is known, else "E5".
    var shortLabel: String {
        season.map { "S\($0)·\(numberLabel)" } ?? numberLabel
    }

    /// "S1·E5 · The name", without the name when it only repeats the number.
    var subtitle: String {
        let name = title.trimmingCharacters(in: .whitespaces)
        let repeatsNumber = name.isEmpty || name.lowercased() == "episode \(numberLabel.dropFirst())"
        return repeatsNumber ? shortLabel : "\(shortLabel) · \(name)"
    }

    var candidate: EpisodeCandidate {
        EpisodeCandidate(id: String(id), number: number, filler: filler, season: panelSeason)
    }
}

/// Where the player writes progress. The live one is `MediaPlaybackStore` (the MangaData media repositories);
/// tests record the writes.
protocol PlaybackStore: Sendable {
    /// Position, duration, watch time and the seen mark; also upserts the history row.
    func saveProgress(episodeID: Int64, _ progress: MediaProgress) async throws
}

/// Writes through `AppDatabase.saveProgress`, which updates `media_episode` and `media_history` together.
struct MediaPlaybackStore: PlaybackStore {
    let database: AppDatabase

    func saveProgress(episodeID: Int64, _ progress: MediaProgress) async throws {
        try await database.saveProgress(episodeID: episodeID, progress)
    }
}

/// Things the screens around the player want to hear about. All optional, all on the main actor.
struct PlaybackCallbacks {
    /// After every progress write (the detail page refreshes its rows).
    var onProgress: (@MainActor (PlayerEpisode, MediaProgress) -> Void)?
    /// Once per episode, when it reaches the watched threshold. Trackers hook in here (batch 2).
    var onWatched: (@MainActor (PlayerEpisode) -> Void)?
    /// A new episode started.
    var onEpisodeChange: (@MainActor (PlayerEpisode) -> Void)?
    /// The player closed.
    var onClose: (@MainActor () -> Void)?
    /// Play, pause and close with the episode, position and duration (ms): Trakt / Simkl scrobbles hook in here.
    var onPlayback: (@MainActor (PlaybackEvent, PlayerEpisode, Int64, Int64) -> Void)?
    /// The player moved on from an episode (another one started, or it closed), with whether it was watched. Delete
    /// after watching hooks in here.
    var onEpisodeLeft: (@MainActor (PlayerEpisode, Bool) -> Void)?
    /// `lockedSource` couldn't play the episode: the player closes itself, and the presenter opens Where to watch
    /// ("Seeder couldn't play it").
    var onSourceFailed: (@MainActor (PlayerEpisode, String) -> Void)?
}

/// The playback events trackers scrobble.
enum PlaybackEvent: Sendable {
    case play
    case pause
    case close
}

/// Everything the player needs to play a title: the episodes, where to start, how to find streams and where to
/// write progress. The UI wave builds one from the detail page and presents `PlayerView(session:)`.
struct PlaybackSession {
    typealias Resolver = @Sendable (PlayerEpisode) async throws -> [MediaStream]

    var mediaID: Int64?
    var title: String
    var kind: MediaKind = .anime
    /// The show's backdrop or cover: the watch page's ambient colour and the stand-in for missing stills.
    var artworkURL: URL?
    var synopsis: String?
    var episodes: [PlayerEpisode]
    var startEpisodeID: Int64
    /// Overrides the saved position of the start episode (a "Start over" from the detail page passes 0).
    var startPositionMs: Int64?
    /// Finds the streams for an episode; called again for a sub/dub switch or a retry.
    var resolve: Resolver
    var store: (any PlaybackStore)?
    var callbacks = PlaybackCallbacks()
    /// For AniSkip; episode numbers are sent as they are (relative to the MAL entry).
    var malID: Int?
    /// For OpenSubtitles (`tt1234567`), when known up front.
    var imdbID: String?
    /// The title's external ids (`media_external_id`), read when the OpenSubtitles sheet opens.
    var externalIDs: (@Sendable () async -> [String: String])?
    /// Sub or dub, as picked on the detail page; nil uses the player's default. The title's remembered choice
    /// (`TitleTrackChoice.kind`) wins over it.
    var preferredKind: StreamKind?
    /// Finds the streams for an episode in a given kind (the source asked with that category, and an episode address
    /// that carries one rewritten). nil: `resolve` is used for every kind.
    var resolveKind: (@Sendable (PlayerEpisode, StreamKind?) async throws -> [MediaStream])?
    /// The source lists both sub and dub for the title, so the player offers the switch before it has seen both.
    var offersSubAndDub = false
    /// Incognito skips every progress and history write.
    var incognito = false
    /// The anime trackers' toasts ("AniList updated · Episode 5 · Undo"), shown over the video.
    var trackingToasts: MediaTrackToastCenter?
    /// An anime film shown with the movie layout: played like a movie.
    var playsAsMovie = false
    /// The downloaded copy of an episode, played first without asking the source (works offline).
    var localCopy: (@MainActor (Int64) -> MediaStream?)?
    /// More streams once everything listed failed, asked once per load: other add-ons that have the episode (anime:
    /// the Stremio add-ons by Kitsu, MAL or IMDb id).
    var fallback: Resolver?
    /// `fallback` is asked as soon as the first stream starts, not only when every stream failed: the providers a live
    /// lookup was still waiting for when Play started (`StreamLookup`).
    var fallbackJoinsAtStart = false
    /// "Switch source for this show" in the Sources panel (anime); nil when the title can't switch.
    var sourceSwitch: PlayerSourceSwitch?
    /// The sources a stream's label can belong to, for "Playing from <icon> AnimeUnity · CloudStream".
    var knownSources: [WatchSourceInfo] = []
    /// The stream picked in the source picker: it plays first, the rest of the list stays in Sources.
    var pinnedStreamURL: String?
    /// "Continue with last source": until something plays, only this source's streams are tried (failover never
    /// moves to another source); when none of them starts, the player closes and `onSourceFailed` is told.
    var lockedSource: String?

    /// Movies (and anime films) have no episode list, episode label, previous / next or up-next in the player.
    var showsEpisodes: Bool {
        kind != .movie && !playsAsMovie
    }

    var startEpisode: PlayerEpisode? {
        episodes.first { $0.id == startEpisodeID } ?? episodes.first
    }
}

/// Why the player could not get a stream.
enum PlaybackFailure: Error, Equatable {
    case noStreams
    case allStreamsFailed
    case resolveFailed(String)

    var message: String {
        switch self {
        case .noStreams: "This episode has no playable streams."
        case .allStreamsFailed: "None of the streams would play."
        case let .resolveFailed(reason): reason
        }
    }
}

/// One "Switch source for this show" choice: an anime source, or the Stremio add-ons.
struct PlayerSourceChoice: Hashable, Sendable {
    let key: String
    let name: String
    var kind: WatchSourceKind?
    var iconURL: String?
}

/// The show's source and how to change it. `switchTo` re-maps the show to the choice (remembered for it) and returns
/// the session to go on with; it throws when that source doesn't have the show.
struct PlayerSourceSwitch {
    let choices: [PlayerSourceChoice]
    let current: String?
    let switchTo: @MainActor (_ key: String, _ episode: PlayerEpisode) async throws -> PlaybackSession
}

/// A listed torrent waiting for the one-time explanation (P2P, your IP address) before it starts.
struct TorrentConsent: Identifiable, Equatable {
    var stream: MediaStream
    var atMs: Int64

    var id: String {
        stream.url
    }
}
