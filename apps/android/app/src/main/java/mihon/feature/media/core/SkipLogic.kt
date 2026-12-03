package mihon.feature.media.core

/** The three auto-skip switches. Openings cover `op` and `mixed-op`, endings `ed` and `mixed-ed`. */
data class SkipToggles(
    val op: Boolean = false,
    val ed: Boolean = false,
    val recap: Boolean = false,
)

/** Per segment type: no pill, a "Skip …" pill, or skip on its own. */
enum class SkipMode { OFF, BUTTON, AUTO }

data class SkipModes(
    val intro: SkipMode = SkipMode.BUTTON,
    val outro: SkipMode = SkipMode.BUTTON,
    val recap: SkipMode = SkipMode.BUTTON,
) {
    val toggles: SkipToggles
        get() = SkipToggles(op = intro == SkipMode.AUTO, ed = outro == SkipMode.AUTO, recap = recap == SkipMode.AUTO)

    fun mode(type: SkipType): SkipMode = when (type) {
        SkipType.RECAP -> recap
        SkipType.ED, SkipType.MIXED_ED -> outro
        SkipType.OP, SkipType.MIXED_OP -> intro
    }
}

object SkipLogic {
    /** The last second of a segment is left alone: skipping there saves nothing and the seek could land past it. */
    const val TAIL_MARGIN_MS = 1000L

    /**
     * Maps a provider's type string. Recap is checked first; `mixed-op` is an opening even though "mixed" contains
     * "ed". Unknown types (previews and the like) give null and are dropped.
     */
    fun classify(raw: String): SkipType? {
        val type = raw.trim().lowercase()
        if (type == "recap") return SkipType.RECAP
        if (type.startsWith("mixed")) return if (type.endsWith("-ed")) SkipType.MIXED_ED else SkipType.MIXED_OP
        return when (type) {
            "op", "opening", "intro" -> SkipType.OP
            "ed", "ending", "outro", "credits" -> SkipType.ED
            else -> null
        }
    }

    fun isEnding(type: SkipType): Boolean = type == SkipType.ED || type == SkipType.MIXED_ED

    fun label(type: SkipType): String = when (type) {
        SkipType.RECAP -> "Skip Recap"
        SkipType.ED, SkipType.MIXED_ED -> "Skip Ending"
        SkipType.OP, SkipType.MIXED_OP -> "Skip Opening"
    }

    fun isEnabled(type: SkipType, toggles: SkipToggles): Boolean = when (type) {
        SkipType.RECAP -> toggles.recap
        SkipType.ED, SkipType.MIXED_ED -> toggles.ed
        SkipType.OP, SkipType.MIXED_OP -> toggles.op
    }

    /** Whether [positionMs] is inside the segment, ignoring its last second. */
    fun covers(segment: SkipSegment, positionMs: Long): Boolean =
        positionMs >= segment.startMs && positionMs < segment.endMs - TAIL_MARGIN_MS

    /**
     * The segment to auto-skip now, or null. [firedStarts] holds the starts already skipped this episode (each fires
     * once, so seeking back into an opening plays it); callers add the returned start and clear the set on episode
     * change. Nothing fires while a resume prompt or resume seek is pending.
     */
    fun autoSkipAt(
        positionMs: Long,
        segments: List<SkipSegment>,
        toggles: SkipToggles,
        firedStarts: Set<Long>,
        resumePending: Boolean,
    ): SkipSegment? {
        if (resumePending) return null
        return segments.firstOrNull {
            isEnabled(it.type, toggles) && it.startMs !in firedStarts && covers(it, positionMs)
        }
    }

    /** The segment whose "Skip …" pill should show: one covering the position that is not about to be auto-skipped. */
    fun pillSegment(
        positionMs: Long,
        segments: List<SkipSegment>,
        toggles: SkipToggles,
        firedStarts: Set<Long>,
        resumePending: Boolean,
    ): SkipSegment? {
        val auto = autoSkipAt(positionMs, segments, toggles, firedStarts, resumePending)
        return segments.firstOrNull { it != auto && covers(it, positionMs) }
    }

    /**
     * Drops empty or out-of-range segments, clamps them into `[0, duration]` (when the duration is known) and sorts
     * by start.
     */
    fun sanitize(segments: List<SkipSegment>, durationMs: Long): List<SkipSegment> = segments
        .mapNotNull { segment ->
            var copy = segment.copy(startMs = maxOf(0L, segment.startMs))
            if (durationMs > 0) {
                if (copy.startMs >= durationMs) return@mapNotNull null
                copy = copy.copy(endMs = minOf(copy.endMs, durationMs))
            }
            copy.takeIf { it.endMs > it.startMs }
        }
        .sortedBy { it.startMs }
}
