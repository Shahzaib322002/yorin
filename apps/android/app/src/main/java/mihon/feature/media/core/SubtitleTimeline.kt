package mihon.feature.media.core

/**
 * Cues of an embedded (HLS) subtitle track, which the engine hands over only as they come up. Recording them with
 * their media time lets the overlay apply the same delay as for subtitle files: a positive delay shows a recorded
 * cue later; a negative one can only show cues already seen (after seeking back).
 */
class EmbeddedCueTimeline {
    private val closed = mutableListOf<SubtitleCue>()
    private var open: List<SubtitleCue> = emptyList()

    /** The engine's cues changed at media time [atMs]: whatever was showing ends there. */
    fun onCues(atMs: Long, cues: List<SubtitleCue>) {
        for (cue in open) {
            if (atMs <= cue.startMs) continue
            val ended = cue.copy(endMs = atMs)
            if (closed.none { it.startMs == ended.startMs && it.text == ended.text }) closed += ended
        }
        open = cues.map { it.copy(startMs = atMs, endMs = Long.MAX_VALUE) }
    }

    fun clear() {
        closed.clear()
        open = emptyList()
    }

    fun active(positionMs: Long, delayMs: Long): List<SubtitleCue> {
        val query = positionMs - delayMs
        val result = (closed + open).filter { query >= it.startMs && query < it.endMs }
        return result.distinctBy { it.text }.sortedBy { it.startMs }
    }
}

/**
 * Picks the lines for two-tap sync: the user taps when they hear the first line, then a later one. The second line
 * is at least [MIN_GAP_MS] after the first so the skew is measurable.
 */
object SubtitleSyncPlan {
    const val MIN_GAP_MS = 30_000L

    /** The first line that should come up from [positionMs] with the current timing. */
    fun firstCue(cues: List<SubtitleCue>, positionMs: Long, delayMs: Long, skew: Double): SubtitleCue? {
        val raw = ((positionMs - delayMs) / (if (skew > 0) skew else 1.0)).toLong()
        return cues.firstOrNull { it.startMs >= raw }
    }

    fun secondCue(cues: List<SubtitleCue>, first: SubtitleCue): SubtitleCue? =
        cues.firstOrNull { it.startMs >= first.startMs + MIN_GAP_MS }
}
