package mihon.feature.media.download

import kotlinx.serialization.Serializable
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.StreamFailover
import mihon.feature.media.core.StreamPreferences
import mihon.feature.media.core.StreamRanker
import kotlin.math.abs

/** What a download remembers about its episode and stream; stored in the Media3 download's request data. */
@Serializable
data class DownloadInfo(
    val mediaId: Long,
    val episodeId: Long,
    val title: String,
    /** `MediaKind.value`: anime, tv or movie. */
    val kind: Long,
    val episodeNumber: Double,
    val season: Double = -1.0,
    val episodeName: String? = null,
    val cover: String? = null,
    val still: String? = null,
    val label: String? = null,
    val quality: String? = null,
    val streamKind: String? = null,
    val audioLang: String? = null,
    val container: String = StreamContainer.UNKNOWN.raw,
    /** The stream's request headers, sent with every playlist, segment and key request of the download. */
    val headers: Map<String, String> = emptyMap(),
    val subtitles: List<SavedSubtitle> = emptyList(),
    /** The HLS variant's height when one was picked from a master playlist. */
    val height: Int? = null,
    val addedAt: Long = 0,
)

/** A subtitle file saved next to the download. */
@Serializable
data class SavedSubtitle(val path: String, val label: String, val lang: String? = null)

/** Where a download stands, as the episode row, the movie page and the Downloads screen show it. */
enum class DownloadPhase {
    /** Asking the source for streams and saving subtitles, before the download is queued. */
    PREPARING,
    QUEUED,
    DOWNLOADING,
    PAUSED,
    WAITING_FOR_WIFI,
    WAITING_FOR_NETWORK,
    DONE,
    FAILED,
    ;

    val active: Boolean get() = this != DONE && this != FAILED
}

enum class DownloadAction { PAUSE, RESUME, CANCEL, RETRY, DELETE }

/** What an action does to the Media3 download behind an item. */
sealed interface DownloadCommand {
    /** Pauses ([stopped]) or releases one download. */
    data class SetStopped(val stopped: Boolean) : DownloadCommand

    /** Starts over with fresh stream URLs (they expire), keeping nothing of the failed attempt. */
    data object Restart : DownloadCommand

    /** Cancels or deletes the download and its files. */
    data object Remove : DownloadCommand
}

/** One row of the Downloads screen. [progress] is 0..1, or null while the size is unknown. */
data class MediaDownloadItem(
    val id: String,
    val info: DownloadInfo,
    val phase: DownloadPhase,
    val progress: Float? = null,
    val bytes: Long = 0,
    val error: String? = null,
)

/**
 * The download queue's rules, kept pure: how a Media3 download's state reads as a [DownloadPhase], and what each
 * action may do from each phase.
 */
object DownloadQueue {
    /** Media3's stop reason for a download the user paused. */
    const val STOP_REASON_PAUSED = 1

    // Media3's Download.STATE_* and Requirements.NETWORK* values, kept here so the rules stay pure.
    const val STATE_QUEUED = 0
    const val STATE_STOPPED = 1
    const val STATE_DOWNLOADING = 2
    const val STATE_COMPLETED = 3
    const val STATE_FAILED = 4
    const val STATE_REMOVING = 5
    const val STATE_RESTARTING = 7
    const val REQUIREMENT_NETWORK = 1
    const val REQUIREMENT_UNMETERED = 2

    /**
     * @param notMetRequirements the download manager's unmet requirements (Wi-Fi only, any network).
     * @param allPaused whether the whole queue is paused.
     * @return null for a download on its way out (being removed), which no screen shows.
     */
    fun phase(state: Int, stopReason: Int, notMetRequirements: Int, allPaused: Boolean): DownloadPhase? =
        when (state) {
            STATE_COMPLETED -> DownloadPhase.DONE
            STATE_FAILED -> DownloadPhase.FAILED
            STATE_REMOVING -> null
            STATE_STOPPED -> DownloadPhase.PAUSED
            STATE_QUEUED, STATE_RESTARTING, STATE_DOWNLOADING -> when {
                stopReason != 0 || allPaused -> DownloadPhase.PAUSED
                notMetRequirements and REQUIREMENT_UNMETERED != 0 -> DownloadPhase.WAITING_FOR_WIFI
                notMetRequirements and REQUIREMENT_NETWORK != 0 -> DownloadPhase.WAITING_FOR_NETWORK
                state == STATE_DOWNLOADING -> DownloadPhase.DOWNLOADING
                else -> DownloadPhase.QUEUED
            }
            else -> DownloadPhase.QUEUED
        }

    fun actions(phase: DownloadPhase): List<DownloadAction> = when (phase) {
        DownloadPhase.PREPARING -> listOf(DownloadAction.CANCEL)
        DownloadPhase.QUEUED,
        DownloadPhase.DOWNLOADING,
        DownloadPhase.WAITING_FOR_WIFI,
        DownloadPhase.WAITING_FOR_NETWORK,
        -> listOf(DownloadAction.PAUSE, DownloadAction.CANCEL)
        DownloadPhase.PAUSED -> listOf(DownloadAction.RESUME, DownloadAction.CANCEL)
        DownloadPhase.FAILED -> listOf(DownloadAction.RETRY, DownloadAction.CANCEL)
        DownloadPhase.DONE -> listOf(DownloadAction.DELETE)
    }

    /** What [action] does from [phase], or null when it isn't offered there. */
    fun command(phase: DownloadPhase, action: DownloadAction): DownloadCommand? {
        if (action !in actions(phase)) return null
        return when (action) {
            DownloadAction.PAUSE -> DownloadCommand.SetStopped(true)
            DownloadAction.RESUME -> DownloadCommand.SetStopped(false)
            DownloadAction.RETRY -> DownloadCommand.Restart
            DownloadAction.CANCEL, DownloadAction.DELETE -> DownloadCommand.Remove
        }
    }

    /** Media3's percentage (or -1 when unknown) as 0..1. */
    fun progress(percent: Float): Float? = percent.takeIf { it >= 0f }?.let { (it / 100f).coerceIn(0f, 1f) }
}

/** Which stream and HLS variant a download takes. */
object DownloadStreamPicker {

    /**
     * The first stream in the player's order for this title (remembered label, sub/dub, preferred quality) that can
     * be saved: HLS or a single file the player opens. Downloads never take a stream the player couldn't play.
     */
    fun pick(streams: List<MediaStream>, preferences: StreamPreferences): MediaStream? =
        candidates(streams, preferences).firstOrNull()

    /** Every stream [pick] could take, best first, with [isDead] mirrors last: the next one is tried if one fails. */
    fun candidates(
        streams: List<MediaStream>,
        preferences: StreamPreferences,
        isDead: (MediaStream) -> Boolean = { false },
    ): List<MediaStream> {
        val ranked = StreamRanker.rank(streams, preferences)
            .filter { it.supported }
            .map { it.stream }
            .filter { it.url.startsWith("http://") || it.url.startsWith("https://") }
        return StreamFailover.order(ranked, preferences.rememberedLabel, preferences.kind, isDead)
    }

    /**
     * The variant of a master playlist to save: the one closest to [preferredHeight] (the taller one on a tie), the
     * tallest without a preference. Variants without a known height are only taken when nothing else is there.
     * @return the index into [heights], or -1 when it is empty.
     */
    fun variantIndex(heights: List<Int?>, preferredHeight: Int?): Int {
        if (heights.isEmpty()) return -1
        val known = heights.withIndex().filter { (_, height) -> height != null && height > 0 }
        if (known.isEmpty()) return 0
        val best = if (preferredHeight == null || preferredHeight <= 0) {
            known.maxBy { it.value!! }
        } else {
            known.minWith(
                compareBy<IndexedValue<Int?>> {
                    abs(it.value!! - preferredHeight)
                }.thenByDescending { it.value },
            )
        }
        return best.index
    }
}

/** Storage numbers for the Downloads screen and settings. */
object DownloadStorage {
    /** Bytes per show, finished and partial downloads alike. */
    fun perMedia(items: List<MediaDownloadItem>): Map<Long, Long> =
        items.groupBy { it.info.mediaId }.mapValues { (_, list) -> list.sumOf { it.bytes } }

    fun total(items: List<MediaDownloadItem>): Long = items.sumOf { it.bytes }

    /** The download id of one attempt at an episode ([attempt] is when it was queued). */
    fun id(episodeId: Long, attempt: Long): String = "media-episode-$episodeId-$attempt"
}
