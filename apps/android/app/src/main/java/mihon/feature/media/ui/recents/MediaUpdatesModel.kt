package mihon.feature.media.ui.recents

import kotlinx.datetime.DatePeriod
import kotlinx.datetime.TimeZone
import kotlinx.datetime.minus
import kotlinx.datetime.toLocalDateTime
import mihon.feature.media.core.NextAiring
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import kotlin.time.Instant

/** One newly found episode in Recents › Updates. */
data class MediaUpdateItem(val media: Media, val episode: MediaEpisode)

enum class UpdateBucket { TODAY, YESTERDAY, THIS_WEEK }

/** "E12 in 2d 4h" for a library title with an AniList id. */
data class UpcomingItem(
    val media: Media,
    val episode: Int,
    val airingAtMs: Long,
    /** "S2E3" for a show whose next episode comes from Trakt progress; null shows "E12". */
    val label: String? = null,
)

/**
 * New-episode rules shared by the update job, Updates and the library badges. Every episode stored by the first sync
 * of a title carries the same `date_fetch` (the earliest one), so "fetched after the first sync" is what makes an
 * episode new: adding a show never floods Updates with its back catalogue.
 */
object MediaUpdates {

    fun firstSync(episodes: List<MediaEpisode>): Long? = episodes.minOfOrNull { it.dateFetch }

    /** Episodes found by a later sync than the first. */
    fun newlyFetched(episodes: List<MediaEpisode>): List<MediaEpisode> {
        val first = firstSync(episodes) ?: return emptyList()
        return episodes.filter { it.dateFetch > first }
    }

    /** The badge: unwatched episodes found after the first sync and after the user last watched this title. */
    fun newEpisodeCount(episodes: List<MediaEpisode>, lastWatchedMs: Long): Int =
        newlyFetched(episodes).count { !it.seen && it.dateFetch > lastWatchedMs }

    /** What an update run reports as new: nothing on a title's first sync. */
    fun newInserts(storedBefore: List<MediaEpisode>, inserted: List<MediaEpisode>): List<MediaEpisode> =
        if (storedBefore.isEmpty()) emptyList() else inserted

    fun bucket(fetchedAtMs: Long, nowMs: Long, zone: TimeZone): UpdateBucket? {
        val today = Instant.fromEpochMilliseconds(nowMs).toLocalDateTime(zone).date
        val day = Instant.fromEpochMilliseconds(fetchedAtMs).toLocalDateTime(zone).date
        return when {
            day >= today -> UpdateBucket.TODAY
            day == today.minus(DatePeriod(days = 1)) -> UpdateBucket.YESTERDAY
            day > today.minus(DatePeriod(days = 7)) -> UpdateBucket.THIS_WEEK
            else -> null
        }
    }

    /** New episodes of the last week, newest first, grouped Today / Yesterday / This week. */
    fun grouped(
        media: List<Media>,
        episodes: Map<Long, List<MediaEpisode>>,
        nowMs: Long,
        zone: TimeZone = TimeZone.currentSystemDefault(),
    ): List<Pair<UpdateBucket, List<MediaUpdateItem>>> {
        val items = media.flatMap { entry ->
            newlyFetched(episodes[entry.id].orEmpty()).map { MediaUpdateItem(entry, it) }
        }
            .mapNotNull { item -> bucket(item.episode.dateFetch, nowMs, zone)?.let { it to item } }
            .sortedWith(
                compareByDescending<Pair<UpdateBucket, MediaUpdateItem>> { it.second.episode.dateFetch }
                    .thenByDescending { it.second.episode.episodeNumber },
            )
        return UpdateBucket.entries.mapNotNull { bucket ->
            items.filter { it.first == bucket }.map { it.second }.takeIf { it.isNotEmpty() }?.let { bucket to it }
        }
    }

    /** Matches AniList's next airing episodes to titles, soonest first; already-aired ones are dropped. */
    fun upcoming(media: Map<Int, Media>, airing: List<NextAiring>, nowMs: Long): List<UpcomingItem> =
        airing.mapNotNull { next ->
            val entry = media[next.anilistId] ?: return@mapNotNull null
            if (next.airingAtMs <= nowMs) return@mapNotNull null
            UpcomingItem(entry, next.episode, next.airingAtMs)
        }.sortedBy { it.airingAtMs }
}
