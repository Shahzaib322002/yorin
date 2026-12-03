package mihon.feature.media.tracking

import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackerApi
import kotlinx.serialization.Serializable
import mihon.feature.media.core.EpisodeMapper
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaTrack

enum class SyncState { SYNCED, SYNCING, QUEUED, FAILED }

/** Per (media, tracker) sync bookkeeping that `media_track` doesn't hold. */
@Serializable
data class SyncMeta(
    val state: SyncState = SyncState.SYNCED,
    /** When the user last changed the entry here, for "newer wins". */
    val localUpdatedAt: Long = 0,
    /** The login was refused: "Log in again" instead of "Retry". */
    val authError: Boolean = false,
)

/** Where the tracking bookkeeping lives: the sync states and the offline queue. */
interface TrackSyncStore {
    fun meta(mediaId: Long, trackerId: Long): SyncMeta?
    fun allMeta(): Map<String, SyncMeta>
    fun setMeta(mediaId: Long, trackerId: Long, meta: SyncMeta?)
    fun queue(): List<RetryItem>
    fun setQueue(items: List<RetryItem>)

    companion object {
        fun key(mediaId: Long, trackerId: Long) = "$mediaId:$trackerId"
    }
}

/** "Update trackers after an episode": always, ask with a prompt over the player, or never. */
enum class TrackingUpdateMode { ALWAYS, ASK, NEVER }

interface TrackingSettings {
    val mode: TrackingUpdateMode
    val incognito: Boolean
    fun wasPrompted(mediaId: Long): Boolean
    fun setPrompted(mediaId: Long)

    /** The remote progress the user last declined to catch up to, so the prompt doesn't repeat. */
    fun declinedCatchUp(mediaId: Long): Int
    fun setDeclinedCatchUp(mediaId: Long, progress: Int)
}

/** The tracker ids of an entry (tracker id → remote id) and its ani.zip episode mapping, when known. */
data class ResolvedIds(val ids: Map<Long, Long>, val mapper: EpisodeMapper?)

fun interface TrackingIdResolver {
    suspend fun resolve(media: Media): ResolvedIds
}

/** The personal 1–10 scores ([mihon.feature.ratings.PersonalRatings]) by key. */
interface PersonalScoreStore {
    fun get(key: String): Int?
    fun set(key: String, score: Int?)
}

fun interface AnimeTrackerProvider {
    /** MAL, AniList and Kitsu, logged in or not. */
    fun all(): List<AnimeTrackerApi>
}

fun interface RetryScheduler {
    fun schedule(at: Long)
}

/** A tracked entry as the chips and sheet show it. */
data class TrackRow(
    val track: MediaTrack,
    val api: AnimeTrackerApi?,
    val meta: SyncMeta,
    /** The entry's kind: TV progress reads "S1E5", a movie is watched or not. */
    val kind: MediaKind = MediaKind.ANIME,
) {
    val status: AnimeStatus? get() = AnimeStatus.from(track.status)
}

/** The poster's dot: the first tracker's status and initial, and whether a sync failed. */
data class TrackBadge(val initial: String, val status: AnimeStatus?, val failed: Boolean) {
    /** Watching isn't drawn on every cover; a failure always is. */
    val visible: Boolean get() = failed || (status != null && status != AnimeStatus.WATCHING)
}

/** The tracker is ahead of what was watched here. */
data class CatchUp(
    val mediaId: Long,
    val trackerName: String,
    val remoteProgress: Int,
    val episodeIds: List<Long>,
    val kind: MediaKind = MediaKind.ANIME,
)

/** A message over the player or the detail page. Undo puts each tracker's previous entry back. */
data class TrackingNotice(
    val id: Long,
    val kind: Kind,
    val mediaId: Long,
    val trackerNames: List<String>,
    val episode: Int?,
    val previous: List<MediaTrack> = emptyList(),
    val pending: List<MediaTrack> = emptyList(),
    /** How [episode] reads: "Episode 5", "S1E5", or nothing for a movie. */
    val mediaKind: MediaKind = MediaKind.ANIME,
    /** A movie rewatch added a play; Undo removes the newest play instead of restoring [previous]. */
    val playAdded: Boolean = false,
) {
    enum class Kind {
        /** "AniList updated · Episode 5 · Undo". */
        UPDATED,

        /** Saved here, sent when back online; Undo still works. */
        QUEUED,

        /** Stays until dismissed: Retry. */
        FAILED,

        /** The login was refused: Log in again. */
        AUTH,

        /** Ask mode: "Update AniList to episode 5?". */
        ASK,
    }

    val persistent: Boolean get() = kind == Kind.FAILED || kind == Kind.AUTH || kind == Kind.ASK
}

object MediaTrackKeys {
    /** The [mihon.feature.ratings.PersonalRatings] key of a media entry, apart from manga series keys. */
    fun scoreKey(media: Media) = "media:${media.sourceId}|${media.url}"
}
