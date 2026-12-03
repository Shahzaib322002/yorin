package mihon.feature.media.tracking

import kotlinx.serialization.Serializable
import kotlin.math.min

/** One entry waiting to be sent; the current local track is what gets sent, so repeats coalesce. */
@Serializable
data class RetryItem(
    val mediaId: Long,
    val trackerId: Long,
    val attempts: Int = 0,
    val nextAt: Long = 0,
)

/** The offline queue's rules, kept pure: backoff doubles from 30 s up to 6 h, and gives up after [MAX_ATTEMPTS]. */
object TrackingRetryQueue {
    const val MAX_ATTEMPTS = 10
    private const val BASE_MS = 30_000L
    private const val MAX_MS = 6 * 60 * 60 * 1000L

    fun backoff(attempts: Int): Long = min(MAX_MS, BASE_MS shl attempts.coerceIn(0, 20))

    /** Adds or refreshes the item for this entry; a new change resets the backoff. */
    fun enqueue(items: List<RetryItem>, mediaId: Long, trackerId: Long, now: Long): List<RetryItem> =
        items.filterNot { it.mediaId == mediaId && it.trackerId == trackerId } +
            RetryItem(mediaId, trackerId, attempts = 0, nextAt = now + backoff(0))

    fun due(items: List<RetryItem>, now: Long): List<RetryItem> = items.filter { it.nextAt <= now }

    fun remove(items: List<RetryItem>, mediaId: Long, trackerId: Long): List<RetryItem> =
        items.filterNot { it.mediaId == mediaId && it.trackerId == trackerId }

    data class Failure(val items: List<RetryItem>, val exhausted: Boolean)

    /** Counts a failed attempt; the item is dropped (and should be shown as failed) once it is exhausted. */
    fun failed(items: List<RetryItem>, item: RetryItem, now: Long): Failure {
        val attempts = item.attempts + 1
        val rest = remove(items, item.mediaId, item.trackerId)
        if (attempts >= MAX_ATTEMPTS) return Failure(rest, exhausted = true)
        return Failure(rest + item.copy(attempts = attempts, nextAt = now + backoff(attempts)), exhausted = false)
    }

    /** When the queue next needs a run, or null when it is empty. */
    fun nextWake(items: List<RetryItem>): Long? = items.minOfOrNull { it.nextAt }
}
