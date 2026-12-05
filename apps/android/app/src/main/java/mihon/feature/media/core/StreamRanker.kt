package mihon.feature.media.core

import kotlin.math.abs

/**
 * [rememberedLabel] is the stream label the user last picked for this title, [quality] a preferred height in pixels,
 * [supportsMkv] whether the playback engine can open MKV, [bingeGroup] the group of the stream the previous episode
 * played (Stremio's `behaviorHints.bingeGroup`).
 */
data class StreamPreferences(
    val kind: StreamKind? = null,
    val audioLang: String? = null,
    val rememberedLabel: String? = null,
    val quality: Int? = null,
    val supportsMkv: Boolean,
    val bingeGroup: String? = null,
)

data class RankedStream(
    val stream: MediaStream,
    val supported: Boolean,
)

/**
 * Orders streams for autoplay and failover. Keys, most important first: engine support, plugin streams after every
 * other one (unless remembered or of the binge group), preferred kind (the title's Sub / Dub choice beats a remembered server or release of the other kind), same binge group as the previous episode,
 * remembered label, preferred audio language, quality, container (HLS, MP4, MKV, unknown), then source order.
 */
object StreamRanker {
    fun isSupported(container: StreamContainer, supportsMkv: Boolean): Boolean =
        container != StreamContainer.MKV || supportsMkv

    /** Height from a quality label ("1080p", "720", "4K", "2160p HDR"); null for "auto" and unreadable labels. */
    fun qualityHeight(quality: String?): Int? {
        val lower = quality?.lowercase() ?: return null
        if ("4k" in lower) return 2160
        var digits = ""
        for (char in lower) {
            if (char in '0'..'9') {
                digits += char
            } else if (digits.length in 3..4) {
                break
            } else {
                digits = ""
            }
        }
        return if (digits.length in 3..4) digits.toInt() else null
    }

    /** Adaptive streams ("auto", "adaptive", "multi"). */
    fun isAuto(quality: String?): Boolean {
        val lower = quality?.lowercase() ?: return false
        return "auto" in lower || "adaptive" in lower || "multi" in lower
    }

    fun rank(streams: List<MediaStream>, preferences: StreamPreferences): List<RankedStream> = streams
        .mapIndexed { index, stream -> sortKey(stream, preferences) + index to stream }
        .sortedWith { lhs, rhs -> compareKeys(lhs.first, rhs.first) }
        .map { (_, stream) -> RankedStream(stream, isSupported(stream.container, preferences.supportsMkv)) }

    internal fun sortKey(stream: MediaStream, prefs: StreamPreferences): List<Int> {
        val supported = isSupported(stream.container, prefs.supportsMkv)
        val sameGroup = prefs.bingeGroup != null && stream.bingeGroup == prefs.bingeGroup
        val remembered = prefs.rememberedLabel != null && stream.label == prefs.rememberedLabel
        val kind = SubDubChoice.matchRank(stream, prefs.kind.takeIf { it != StreamKind.RAW })
        val raw = prefs.kind == StreamKind.RAW && stream.kind != StreamKind.RAW
        val lang = prefs.audioLang != null && MediaLanguage.matches(stream.audioLang, prefs.audioLang)
        val containerRank = when (stream.container) {
            StreamContainer.HLS -> 0
            StreamContainer.MP4 -> 1
            StreamContainer.MKV -> 2
            StreamContainer.UNKNOWN -> 3
        }
        // Plugin streams follow every add-on, source and server stream unless the user is already watching from one.
        val pluginLast = stream.plugin && !remembered && !sameGroup
        return listOf(
            supported.rank(),
            (!pluginLast).rank(),
            kind,
            (!raw).rank(),
            sameGroup.rank(),
            remembered.rank(),
            lang.rank(),
        ) +
            qualityKey(stream.quality, prefs.quality) + containerRank
    }

    /**
     * Without a preference: auto first, then higher first, unknown last. With one: closest first (higher wins a tie),
     * auto right after an exact match, unknown last.
     */
    internal fun qualityKey(quality: String?, preferred: Int?): List<Int> {
        val auto = isAuto(quality)
        val height = qualityHeight(quality)
        if (preferred == null) {
            return when {
                auto -> listOf(0, 0, 0)
                height != null -> listOf(0, 1, -height)
                else -> listOf(0, 2, 0)
            }
        }
        return when {
            height != null && !auto -> listOf(abs(height - preferred), 0, -height)
            auto -> listOf(0, 1, 0)
            else -> listOf(Int.MAX_VALUE, 2, 0)
        }
    }

    private fun Boolean.rank() = if (this) 0 else 1

    private fun compareKeys(lhs: List<Int>, rhs: List<Int>): Int {
        for (i in 0 until minOf(lhs.size, rhs.size)) {
            val diff = lhs[i].compareTo(rhs[i])
            if (diff != 0) return diff
        }
        return lhs.size.compareTo(rhs.size)
    }
}
