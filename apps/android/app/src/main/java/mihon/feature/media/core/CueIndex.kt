package mihon.feature.media.core

import kotlin.math.roundToLong

/**
 * Finds the cues on screen at a playback position in O(log n + k), overlapping cues included.
 *
 * Timing adjustment: a cue at time `t` is shown at `t × skew + delay`, so a positive delay shows subtitles later and
 * a skew of 25 / 23.976 fixes a frame-rate mismatch.
 */
class CueIndex(cues: List<SubtitleCue>) {
    val cues: List<SubtitleCue> = cues.sortedBy { it.startMs }

    /** `maxEnd[i]` is the latest end among `cues[0..i]`, which bounds the backwards scan. */
    private val maxEnd: LongArray = LongArray(this.cues.size).also { array ->
        var running = Long.MIN_VALUE
        this.cues.forEachIndexed { index, cue ->
            running = maxOf(running, cue.endMs)
            array[index] = running
        }
    }

    /** Cues with `start ≤ t < end` for the adjusted time, in start order. */
    fun active(positionMs: Long, delayMs: Long = 0, skew: Double = 1.0): List<SubtitleCue> {
        val query = (positionMs - delayMs).toDouble() / (if (skew > 0) skew else 1.0)
        var low = 0
        var high = cues.size
        while (low < high) {
            val mid = (low + high) / 2
            if (cues[mid].startMs.toDouble() <= query) low = mid + 1 else high = mid
        }
        val result = mutableListOf<SubtitleCue>()
        var index = low - 1
        while (index >= 0 && maxEnd[index].toDouble() > query) {
            if (cues[index].endMs.toDouble() > query) result += cues[index]
            index--
        }
        return result.asReversed()
    }
}

/** Two-tap subtitle sync: the user taps when two known cues should appear. */
object SubtitleSync {
    data class Result(val delayMs: Long, val skew: Double)

    /**
     * Solves `tap = cue × skew + delay` from two taps. With one distinct point (or an implausible skew outside
     * 0.5–2) only the delay is solved and skew stays 1.
     */
    fun solve(cueAMs: Long, tapAMs: Long, cueBMs: Long, tapBMs: Long): Result {
        if (cueAMs != cueBMs) {
            val skew = (tapBMs - tapAMs).toDouble() / (cueBMs - cueAMs).toDouble()
            if (skew in 0.5..2.0) {
                // Half away from zero, like Swift's `rounded()`, so both apps agree on negative delays.
                val delay = tapAMs - cueAMs * skew
                return Result(if (delay < 0) -(-delay).roundToLong() else delay.roundToLong(), skew)
            }
        }
        return Result(tapAMs - cueAMs, 1.0)
    }
}
