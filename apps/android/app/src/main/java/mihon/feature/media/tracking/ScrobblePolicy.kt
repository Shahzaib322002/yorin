package mihon.feature.media.tracking

import eu.kanade.tachiyomi.data.track.anime.ScrobbleAction

/**
 * Which player events become Trakt / Simkl scrobbles, per episode. Kept pure (one instance per player session):
 *
 * - play → `start`; pause → `pause` (only after a start);
 * - the app's watched threshold → `stop` at no less than 80%, so the trackers mark it watched exactly when the app
 *   does, even with a 75% threshold;
 * - closing or switching episode before that → `stop` with the real progress (below 80% the trackers keep it as
 *   paused);
 * - nothing more for an episode once it was stopped as watched, and repeated play / pause within [minGapMs] are
 *   dropped (Simkl locks scrobbles for 20 s per user).
 */
class ScrobblePolicy(private val minGapMs: Long = 5_000L) {

    data class Send(val action: ScrobbleAction, val progress: Float, val episodeId: String)

    private var episodeId: String? = null
    private var started = false
    private var finished = false
    private var lastAction: ScrobbleAction? = null
    private var lastAt = Long.MIN_VALUE / 2

    fun onPlay(episodeId: String, progress: Float, now: Long): List<Send> {
        val out = switchTo(episodeId, progress)
        if (finished) return out
        if (lastAction == ScrobbleAction.START && now - lastAt < minGapMs) return out
        started = true
        return out + record(ScrobbleAction.START, progress, now)
    }

    fun onPause(episodeId: String, progress: Float, now: Long): List<Send> {
        if (episodeId != this.episodeId || !started || finished) return emptyList()
        if (lastAction == ScrobbleAction.PAUSE || now - lastAt < minGapMs) return emptyList()
        return listOf(record(ScrobbleAction.PAUSE, progress, now))
    }

    fun onWatched(episodeId: String, progress: Float, now: Long): List<Send> {
        val out = switchTo(episodeId, progress)
        if (finished) return out
        finished = true
        return out + record(ScrobbleAction.STOP, progress.coerceAtLeast(WATCHED_PROGRESS), now)
    }

    fun onClose(progress: Float, now: Long): List<Send> {
        if (!started || finished) return emptyList()
        finished = true
        return listOf(record(ScrobbleAction.STOP, progress.coerceAtMost(WATCHED_PROGRESS - 1), now))
    }

    /** A new episode stops the previous one first. */
    private fun switchTo(episodeId: String, progress: Float): List<Send> {
        if (episodeId == this.episodeId) return emptyList()
        val previous = this.episodeId
        val out = if (started && !finished && previous != null) {
            listOf(Send(ScrobbleAction.STOP, lastProgress.coerceAtMost(WATCHED_PROGRESS - 1), previous))
        } else {
            emptyList()
        }
        this.episodeId = episodeId
        started = false
        finished = false
        lastAction = null
        lastProgress = progress
        return out
    }

    private var lastProgress = 0f

    private fun record(action: ScrobbleAction, progress: Float, now: Long): Send {
        lastAction = action
        lastAt = now
        lastProgress = progress
        return Send(action, progress, episodeId.orEmpty())
    }

    companion object {
        const val WATCHED_PROGRESS = 80f

        fun percent(positionMs: Long, durationMs: Long): Float =
            if (durationMs <= 0) 0f else (positionMs * 100f / durationMs).coerceIn(0f, 100f)
    }
}
