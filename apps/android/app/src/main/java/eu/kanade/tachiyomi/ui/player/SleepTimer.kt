package eu.kanade.tachiyomi.ui.player

import androidx.compose.runtime.Immutable

/** Pauses playback after some minutes, or when the current episode ends (no autoplay then). */
@Immutable
data class SleepTimer(val endOfEpisode: Boolean, val deadlineMs: Long = 0) {

    /** Time left for a minutes timer, or null for end of episode. */
    fun remainingMs(nowMs: Long): Long? = if (endOfEpisode) null else (deadlineMs - nowMs).coerceAtLeast(0)

    fun expired(nowMs: Long): Boolean = !endOfEpisode && nowMs >= deadlineMs

    companion object {
        /** The choices the sheet offers, in minutes. */
        val MINUTES = listOf(15, 30, 45, 60, 90)

        fun minutes(minutes: Int, nowMs: Long) = SleepTimer(
            endOfEpisode = false,
            deadlineMs = nowMs + minutes * 60_000L,
        )

        fun endOfEpisode() = SleepTimer(endOfEpisode = true)
    }
}
