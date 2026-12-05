package eu.kanade.tachiyomi.ui.player

import androidx.compose.runtime.Immutable
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.PlayButtonLogic
import mihon.feature.media.core.SkipSegment
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.SubtitleRef
import mihon.feature.media.torrent.TorrentStatus
import mihon.feature.titles.TitleKind

/** Same names as the iOS `PlayerPhase`. */
enum class PlayerPhase {
    IDLE,

    /** Asking the source for streams. */
    RESOLVING,

    /** A stream is loading (first start, failover, quality or source switch). */
    LOADING,
    PLAYING,
    PAUSED,

    /** Playing, but waiting for data. */
    BUFFERING,
    ENDED,

    /** Nothing could be played: [PlayerState.deadEnd] says why. */
    FAILED,
}

enum class PlayerFit { FIT, FILL, STRETCH }

/** A variant the engine can lock to. [height] null is Auto. */
@Immutable
data class QualityOption(val height: Int?, val label: String, val bitrate: Int = 0)

@Immutable
data class AudioOption(val id: String, val label: String, val language: String?)

/** Where a subtitle track came from; the panel groups tracks by it. */
enum class SubtitleOrigin {
    SOURCE,
    EMBEDDED,
    OPENSUBTITLES,
    SUBTITLECAT,

    /** A file the viewer loaded; kept for the episode while the player is open. */
    CUSTOM,
    ;

    val online: Boolean get() = this == OPENSUBTITLES || this == SUBTITLECAT
}

/**
 * A subtitle track: a file from the source, an online provider or the viewer, or a track inside the stream
 * ([embeddedId]). Index -1 in
 * [PlayerState.selectedSubtitle] means off.
 */
@Immutable
data class SubtitleOption(
    val ref: SubtitleRef,
    val label: String,
    val origin: SubtitleOrigin = SubtitleOrigin.SOURCE,
    val embeddedId: String? = null,
)

/** OpenSubtitles for this episode: only offered when the title has an IMDb id. */
enum class OpenSubtitlesStatus { UNAVAILABLE, IDLE, LOADING, LOADED, EMPTY }

/** SubtitleCat for this episode: its releases once searched, and the release whose languages are being fetched. */
@Immutable
data class SubtitleCatState(
    val status: OpenSubtitlesStatus = OpenSubtitlesStatus.IDLE,
    val releases: List<mihon.feature.media.core.SubtitleCat.Release> = emptyList(),
    val opening: String? = null,
    /** Release URLs whose languages are in the list. */
    val opened: Set<String> = emptySet(),
)

/** Two-tap sync: [step] 1 or 2, and the line the user should tap on when they hear it. */
@Immutable
data class SubtitleSyncStep(val step: Int, val text: String)

@Immutable
data class ResumePrompt(val positionMs: Long)

/** "Next episode" pill near the end, then the "Up next in N" card once the episode ends with autoplay on. */
@Immutable
data class UpNext(
    val episode: PlayerEpisode,
    /** Seconds left before autoplay, or null while it is only the pill. */
    val countdown: Int? = null,
)

/** Transient messages; the UI words them. */
sealed interface PlayerToast {
    data class TryingNext(val label: String) : PlayerToast

    /** "No peers yet · retrying…": the same torrent starts again from scratch. */
    data object P2PRetrying : PlayerToast

    /** "Trying the next Seeder stream…". */
    data class P2PNext(val provider: String) : PlayerToast

    /** "Skipped intro · Undo" when [segment] is set (auto-skip). */
    data class Skipped(val type: mihon.feature.media.core.SkipType, val segment: SkipSegment? = null) : PlayerToast

    data object SleepStopped : PlayerToast

    data object SubtitleFailed : PlayerToast

    data object NoOtherKind : PlayerToast

    /** "Source A doesn't have this title. Still watching from Source B." */
    data class SourceNotFound(val tried: String, val current: String) : PlayerToast

    /** "Source A: choose its entry on the title page" (no automatic AniList match). */
    data class SourceNeedsChoice(val tried: String) : PlayerToast

    /** "Dub not available for this episode, playing Sub". */
    data class KindFallback(val wanted: StreamKind, val playing: StreamKind) : PlayerToast
}

@Immutable
data class DeadEnd(val message: String, val triedCount: Int)

/**
 * Everything the player UI draws, published at most about once a second; the seek bar watches
 * [PlayerViewModel.position] for the smooth value. Field names match the iOS model.
 */
@Immutable
data class PlayerState(
    val title: String = "",
    /** Whether [title] can show its English one (anime). */
    val titleKind: TitleKind? = null,
    /** A movie or an anime film: one video, so no episode line, list, next / previous or up next. */
    val single: Boolean = false,
    /** Backdrop, else poster: the fallback still and the watch page's ambient colour. */
    val artworkUrl: String? = null,
    /** The title's logo, for the loading screen. */
    val logoUrl: String? = null,
    val description: String? = null,
    val episode: PlayerEpisode? = null,
    val episodes: List<PlayerEpisode> = emptyList(),
    val phase: PlayerPhase = PlayerPhase.IDLE,
    /** Playback is wanted (autoplay or Play); false once the viewer paused. The spinner only shows while it is set. */
    val playRequested: Boolean = true,

    val streams: List<MediaStream> = emptyList(),
    /** Providers still being asked for this episode ("Still searching: A, B"), while [streams] already play. */
    val searching: List<String> = emptyList(),
    val activeStream: MediaStream? = null,
    /** The P2P chip, while [activeStream] is a torrent. */
    val torrent: TorrentStatus? = null,
    /** A listed torrent waiting for the one-time explanation before it starts. */
    val torrentConsent: MediaStream? = null,
    val triedStreams: Set<String> = emptySet(),
    val kind: StreamKind? = null,
    val availableKinds: List<StreamKind> = emptyList(),

    val qualities: List<QualityOption> = emptyList(),
    /** Locked height, or null for Auto. */
    val selectedQuality: Int? = null,
    /** Height Auto is currently playing, for the "Auto (720p)" label. */
    val playingHeight: Int? = null,
    val audioTracks: List<AudioOption> = emptyList(),
    val selectedAudio: String? = null,

    val subtitles: List<SubtitleOption> = emptyList(),
    val selectedSubtitle: Int = -1,
    val subtitleDelayMs: Long = 0,
    /** Frame-rate correction from two-tap sync; 1 is none. */
    val subtitleSkew: Double = 1.0,
    val subtitleLoading: Boolean = false,
    val subtitleSync: SubtitleSyncStep? = null,
    val openSubtitles: OpenSubtitlesStatus = OpenSubtitlesStatus.UNAVAILABLE,
    val subtitleCat: SubtitleCatState = SubtitleCatState(),
    /** Online results in every language, not only the preferred ones. */
    val allSubtitleLanguages: Boolean = false,
    /** Online tracks the language filter hides. */
    val hiddenOnlineSubtitles: Int = 0,
    /**
     * The chosen "Subtitle languages" the panel lists embedded and stream tracks in (docs/subtitle-languages.md);
     * empty until the user chose them, when every track is listed.
     */
    val subtitleLanguages: List<String> = emptyList(),

    val skipSegments: List<SkipSegment> = emptyList(),
    val skipPill: SkipSegment? = null,
    val upNext: UpNext? = null,
    val resumePrompt: ResumePrompt? = null,
    val deadEnd: DeadEnd? = null,
    /** A short message, cleared after a few seconds. */
    val toast: PlayerToast? = null,
    /** "Switch source for this show": the choices, the current one and the one being switched to. */
    val sourceChoices: List<SourceChoice> = emptyList(),
    val currentSource: String? = null,
    val switchingSource: String? = null,
    val sleepTimer: SleepTimer? = null,
    /** Left on a minutes timer, refreshed with the position. */
    val sleepRemainingMs: Long? = null,

    val positionMs: Long = 0,
    val durationMs: Long = 0,
    val rate: Float = 1f,
    /** Long-press 2× is held. */
    val boosting: Boolean = false,
    val fit: PlayerFit = PlayerFit.FIT,
    val zoom: Float = 1f,
    val locked: Boolean = false,
    val inPip: Boolean = false,
    val videoWidth: Int = 0,
    val videoHeight: Int = 0,
) {
    val hasPrevious: Boolean get() = episode != null && episodes.indexOfFirst { it.id == episode.id } > 0
    val isPlaying: Boolean get() = phase == PlayerPhase.PLAYING || phase == PlayerPhase.BUFFERING
    val isLoading: Boolean
        get() = phase == PlayerPhase.RESOLVING || phase == PlayerPhase.LOADING || phase == PlayerPhase.BUFFERING

    /** The centre button's spinner: only while playback is wanted and the stream is opening or buffering. */
    val showsSpinner: Boolean
        get() = PlayButtonLogic.showsSpinner(
            playRequested = playRequested,
            opening = phase == PlayerPhase.RESOLVING || phase == PlayerPhase.LOADING,
            buffering = phase == PlayerPhase.BUFFERING,
            finished = phase == PlayerPhase.ENDED || phase == PlayerPhase.FAILED,
        )
}

/** The fast-changing values, sampled about four times a second, for the seek bar and subtitle overlay. */
@Immutable
data class PlayerPosition(val positionMs: Long = 0, val durationMs: Long = 0, val bufferedMs: Long = 0)
