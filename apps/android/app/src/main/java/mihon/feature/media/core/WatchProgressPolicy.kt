package mihon.feature.media.core

/** When to save playback progress, when an episode counts as watched, and where to resume. */
object WatchProgressPolicy {
    const val DEFAULT_WATCHED_THRESHOLD = 0.90

    /** An ending that starts at or after this fraction of the runtime marks the episode watched once reached. */
    const val ENDING_COUNTS_FROM = 0.7

    /** Saved positions at or below this are not offered for resume. */
    const val RESUME_FLOOR_MS = 30_000L

    /**
     * Jump guard. Rejects a negative position, a position past the end (+5 s slack, when the duration is known), and
     * a forward jump larger than `elapsed × 4 + 10 s` that was not a user seek (some players report a garbage
     * position mid-seek). Backward moves are always accepted.
     */
    fun shouldPersist(
        positionMs: Long,
        lastGoodMs: Long,
        elapsedMs: Long,
        durationMs: Long,
        userSeeked: Boolean,
    ): Boolean {
        if (positionMs < 0) return false
        if (durationMs > 0 && positionMs > durationMs + 5_000) return false
        if (!userSeeked && positionMs - lastGoodMs > maxOf(0L, elapsedMs) * 4 + 10_000) return false
        return true
    }

    /** Watched at [threshold] of the runtime, or once the ending starts if that ending begins at ≥ 70 %. */
    fun isWatched(
        positionMs: Long,
        durationMs: Long,
        endingStartMs: Long? = null,
        threshold: Double = DEFAULT_WATCHED_THRESHOLD,
    ): Boolean {
        if (durationMs <= 0) return false
        if (endingStartMs != null &&
            endingStartMs.toDouble() >= durationMs.toDouble() * ENDING_COUNTS_FROM &&
            positionMs >= endingStartMs
        ) {
            return true
        }
        return positionMs.toDouble() >= durationMs.toDouble() * threshold
    }

    /** The position to resume from: the saved one when it is past 30 s and the episode is not watched, else 0. */
    fun resumePosition(
        savedMs: Long,
        durationMs: Long,
        endingStartMs: Long? = null,
        threshold: Double = DEFAULT_WATCHED_THRESHOLD,
    ): Long {
        if (savedMs <= RESUME_FLOOR_MS) return 0
        return if (isWatched(savedMs, durationMs, endingStartMs, threshold)) 0 else savedMs
    }
}

/** An episode as far as "what plays next" is concerned. */
data class EpisodeCandidate(
    val id: String,
    val number: Double,
    val playable: Boolean = true,
    val filler: Boolean = false,
    /** Null for absolute numbering (most anime); 0 is Specials. */
    val season: Int? = null,
)

object NextEpisodeRule {
    /**
     * The episodes in watching order around [currentId]: by season, then by number (ties keep list order). Specials
     * (season 0) only follow each other, so a regular season never runs into them and they never run into one.
     * Episodes without a season come after the numbered seasons. Empty when [currentId] isn't in [episodes].
     */
    fun <T> ordered(currentId: String, episodes: List<T>, candidate: (T) -> EpisodeCandidate): List<T> {
        val current = episodes.firstOrNull { candidate(it).id == currentId } ?: return emptyList()
        val specials = candidate(current).season == 0
        return episodes
            .filter { (candidate(it).season == 0) == specials }
            .sortedWith(compareBy<T> { candidate(it).season ?: Int.MAX_VALUE }.thenBy { candidate(it).number })
    }

    /**
     * The next playable episode after [currentId] in [ordered] order: the rest of its season, then the next season.
     * With [skipFiller], filler is passed over unless only filler remains, in which case the first playable one is
     * returned rather than stopping.
     */
    fun next(currentId: String, episodes: List<EpisodeCandidate>, skipFiller: Boolean): EpisodeCandidate? {
        val ordered = ordered(currentId, episodes) { it }
        val index = ordered.indexOfFirst { it.id == currentId }
        if (index < 0) return null
        val following = ordered.drop(index + 1).filter { it.playable }
        if (skipFiller) following.firstOrNull { !it.filler }?.let { return it }
        return following.firstOrNull()
    }
}
