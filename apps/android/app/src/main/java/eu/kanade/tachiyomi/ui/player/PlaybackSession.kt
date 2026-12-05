package eu.kanade.tachiyomi.ui.player

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamKind
import mihon.feature.media.torrent.TorrentStatus
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

enum class PlayerMediaKind { ANIME, TV, MOVIE }

/** Playback events for scrobbling trackers: play / resume, pause, and the player closing. */
enum class PlaybackEvent { PLAY, PAUSE, CLOSE }

/**
 * One episode as the player sees it. [id] is the caller's key (the `media_episode` id as a string, a Stremio id...).
 * [number] is relative to the AniList/MAL entry, which is what AniSkip and trackers get. Positions in milliseconds.
 */
data class PlayerEpisode(
    val id: String,
    val number: Double,
    val title: String? = null,
    val still: String? = null,
    val season: Int? = null,
    val filler: Boolean = false,
    val positionMs: Long = 0,
    val durationMs: Long = 0,
    val seen: Boolean = false,
)

/**
 * What a caller hands the player. Hooks run on the player's scope; they should be quick or switch dispatcher
 * themselves. Nothing here is written when [incognito] is set.
 *
 * - [resolve] returns the streams for an episode (the source's `getVideoSources`). It is called again for a sub/dub
 *   switch and for "Try again", since stream URLs often expire. A downloaded episode returns only its local copy.
 * - [fallback] is asked once per load when every stream of [resolve] has failed: other add-ons or sources that have
 *   the episode, or the online streams of a downloaded one.
 * - [onProgress] gets throttled position writes (every 10 s while playing, and on pause, seek, stop, PiP change,
 *   episode change and the watched threshold).
 * - [onWatched] fires once per episode when [mihon.feature.media.core.WatchProgressPolicy.isWatched] first holds.
 * - [onHistory] fires once per episode when it first starts playing.
 * - [onPlayback] reports play, pause and close with the position (Trakt / Simkl scrobbling). It is not suspending
 *   and must hand work to a longer-lived scope, since CLOSE comes as the player goes away.
 * - [onStreamChosen] lets the caller remember the label and kind the user ends up on for this title.
 * - [onSubtitleChosen] / [onAudioChosen] remember the language the user picks (a code, the label when the track has
 *   none, or [mihon.feature.media.core.TrackSelection.OFF]); they come back as [rememberedSubtitle] /
 *   [rememberedAudio].
 * - [resolveKind] returns an episode's streams in a given kind (the source asked with that category, and an episode
 *   address that carries one rewritten); null means [resolve] serves every kind. [offersSubAndDub] says the source
 *   lists both for the title, so the player offers the switch before it has seen both. [onKindChosen] stores a Sub /
 *   Dub switch made in the player as the title's choice (the one the show page shows).
 * - [notices] are the caller's messages over the video (a tracker update with Undo); [onNoticeAction] runs the
 *   notice's action and [onNoticeDismiss] closes it.
 * - [onStreamClosed] says the player stopped using a stream (another one plays, it failed for good, or the player
 *   closed); a started torrent is removed then. [torrentStatus] feeds the P2P chip while a torrent plays. [onClose]
 *   runs when the player closes, also when it closed before the stream it was opened with ever played.
 */
class PlaybackSession(
    val mediaId: String,
    val title: String,
    val kind: PlayerMediaKind,
    val episodes: List<PlayerEpisode>,
    val startEpisodeId: String,
    val resolve: suspend (PlayerEpisode) -> List<MediaStream>,
    val fallback: (suspend (PlayerEpisode) -> List<MediaStream>)? = null,
    val onProgress: suspend (episode: PlayerEpisode, positionMs: Long, durationMs: Long) -> Unit = { _, _, _ -> },
    val onWatched: suspend (PlayerEpisode) -> Unit = {},
    val onHistory: suspend (PlayerEpisode) -> Unit = {},
    val onPlayback: (PlayerEpisode, PlaybackEvent, positionMs: Long, durationMs: Long) -> Unit = { _, _, _, _ -> },
    val onStreamChosen: (PlayerEpisode, MediaStream) -> Unit = { _, _ -> },
    val onSubtitleChosen: (String) -> Unit = {},
    val onAudioChosen: (String) -> Unit = {},
    val malId: Int? = null,
    /** The title's page, for the TV player's "Title page" button. */
    val titlePage: PlayerTitlePage? = null,
    /** For OpenSubtitles. */
    val imdbId: String? = null,
    val rememberedSubtitle: String? = null,
    val rememberedAudio: String? = null,
    val preferredKind: StreamKind? = null,
    val rememberedLabel: String? = null,
    val incognito: Boolean = false,
    /** Poster and backdrop: the watch page's ambient colour and the fallback for episodes without a still. */
    val posterUrl: String? = null,
    val backdropUrl: String? = null,
    /** The title's logo for the loading screen; the title stands in when it is missing or fails to load. */
    val logoUrl: String? = null,
    val description: String? = null,
    val notices: Flow<PlayerNotice?> = flowOf(null),
    val onNoticeAction: suspend (PlayerNotice) -> Unit = {},
    val onNoticeDismiss: (PlayerNotice) -> Unit = {},
    val resolveKind: (suspend (PlayerEpisode, StreamKind?) -> List<MediaStream>)? = null,
    val offersSubAndDub: Boolean = false,
    val onKindChosen: (StreamKind) -> Unit = {},
    /** "Switch source for this show" in the Sources panel (anime); null when the title can't switch. */
    val sourceSwitch: SourceSwitch? = null,
    val onStreamClosed: (MediaStream) -> Unit = {},
    val torrentStatus: (MediaStream) -> Flow<TorrentStatus?> = { flowOf(null) },
    /** Bytes free for torrent data: a P2P torrent that can't fit is never started on its own; null when unknown. */
    val torrentFreeSpace: () -> Long? = { null },
    val onClose: () -> Unit = {},
    /**
     * Starts a listed torrent (a [MediaStream.torrent] or [MediaStream.debrid] not started yet) and returns the stream
     * that plays.
     */
    val startOffer: (suspend (PlayerEpisode, MediaStream) -> MediaStream)? = null,
    /** Whether the one-time torrent explanation was accepted; [acceptTorrentWarning] records it. */
    val torrentWarningSeen: () -> Boolean = { true },
    val acceptTorrentWarning: () -> Unit = {},
    /**
     * The episode's providers as they answer, after [resolve] returned the first streams: their streams join the list
     * and Sources shows who is still being asked.
     */
    val live: ((PlayerEpisode, StreamKind?) -> Flow<LiveSources>)? = null,
    /**
     * Play's "Continue with last source": the start episode plays only from this provider (`StreamGroups.provider`)
     * until a stream of it starts. When it has none ([onSourceUnavailable] with missing) or all of them fail, the
     * player closes instead of trying another source.
     */
    val onlySource: String? = null,
    val onSourceUnavailable: (episode: PlayerEpisode, source: String, missing: Boolean) -> Unit = { _, _, _ -> },
) {
    val startEpisode: PlayerEpisode
        get() = episodes.firstOrNull { it.id == startEpisodeId } ?: episodes.first()
}

/** What a live lookup has: every answered provider's streams, and the names of those still being asked. */
data class LiveSources(val streams: List<MediaStream>, val pending: List<String>)

/** One "Switch source for this show" choice: an anime source, or the Stremio add-ons. */
data class SourceChoice(val key: String, val name: String)

/**
 * The show's source and how to change it. [switch] re-maps the show to the choice (remembered for it) and returns the
 * session to go on with from the same episode; it throws when that source doesn't have the show.
 */
class SourceSwitch(
    val choices: List<SourceChoice>,
    val current: String?,
    /** The current choice's name, or what plays when there is none ("All sources"). */
    val currentName: String,
    val switch: suspend (key: String, episode: PlayerEpisode) -> PlaybackSession,
)

/** A caller's message over the video, e.g. "AniList updated · Episode 5" with Undo. [error] ones stay until closed. */
data class PlayerNotice(val id: Long, val text: String, val action: String? = null, val error: Boolean = false)

/**
 * Hands a [PlaybackSession] (which holds lambdas, so it can't go in an Intent) to [PlayerActivity]. The intent
 * carries only the key. A session lost to process death means the activity finishes, which is what the caller's
 * screen expects anyway.
 */
object PlaybackSessionHolder {
    const val EXTRA_KEY = "eu.kanade.tachiyomi.ui.player.SESSION"

    private val sessions = ConcurrentHashMap<String, PlaybackSession>()

    fun put(session: PlaybackSession): String = UUID.randomUUID().toString().also { sessions[it] = session }

    fun get(key: String?): PlaybackSession? = key?.let { sessions[it] }

    fun remove(key: String?) {
        key?.let { sessions.remove(it) }
    }
}

/** Where the player's "Title page" button goes: the media page of this source and URL. */
data class PlayerTitlePage(val sourceId: Long, val url: String, val title: String?, val cover: String?)
