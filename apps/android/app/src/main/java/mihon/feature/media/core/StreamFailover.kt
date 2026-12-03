package mihon.feature.media.core

/**
 * Mirrors (stream hosts) that failed recently. A host with [threshold] failures inside [windowMs] counts as dead
 * until one of its streams plays again or the failures age out. Kept in memory: a mirror that was down an hour ago
 * gets another chance.
 */
class MirrorHealth(
    private val windowMs: Long = 10 * 60_000L,
    private val threshold: Int = 2,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val failures = mutableMapOf<String, MutableList<Long>>()

    @Synchronized
    fun failed(url: String) {
        val host = host(url) ?: return
        val list = failures.getOrPut(host) { mutableListOf() }
        list += now()
        prune(list)
    }

    /** A stream of this host started playing. */
    @Synchronized
    fun played(url: String) {
        host(url)?.let(failures::remove)
    }

    @Synchronized
    fun isDead(url: String): Boolean {
        val list = failures[host(url) ?: return false] ?: return false
        prune(list)
        return list.size >= threshold
    }

    private fun prune(list: MutableList<Long>) {
        val cutoff = now() - windowMs
        list.removeAll { it < cutoff }
    }

    companion object {
        /** The app-wide record the player shares between titles. */
        val shared = MirrorHealth()

        /** Lower-cased host of [url], or null without a scheme and host. */
        fun host(url: String): String? {
            if ("://" !in url) return null
            return url.substringAfter("://").substringBefore('/').substringBefore('?').substringBefore('#')
                .substringAfter('@').substringBefore(':').lowercase().ifEmpty { null }
        }
    }
}

/**
 * The order the player tries streams in when one fails at the start or mid-play (see docs/media-offline.md).
 */
object StreamFailover {

    /**
     * Downloaded copies first, then the stream the user last ended up on for this title ([rememberedLabel]) unless its
     * mirror is dead, then [ranked]'s order with dead mirrors moved to the end (still tried, just last).
     */
    fun order(
        ranked: List<MediaStream>,
        rememberedLabel: String?,
        kind: StreamKind? = null,
        isDead: (MediaStream) -> Boolean,
    ): List<MediaStream> {
        val (local, online) = ranked.partition { it.downloadId != null }
        val (dead, alive) = online.partition(isDead)
        // A remembered server of the other kind doesn't jump the title's Sub / Dub choice.
        val best = alive.minOfOrNull { SubDubChoice.matchRank(it, kind) } ?: 0
        val remembered = rememberedLabel?.let { label ->
            alive.firstOrNull { it.label == label && SubDubChoice.matchRank(it, kind) <= best }
        }
        return local + listOfNotNull(remembered) + alive.filter { it !== remembered } + dead
    }

    /** The first stream of [ordered] whose URL is not in [tried]. */
    fun next(ordered: List<MediaStream>, tried: Set<String>): MediaStream? = ordered.firstOrNull { it.url !in tried }

    /** [current] followed by the streams of [extra] it doesn't have yet (by URL). */
    fun merge(current: List<MediaStream>, extra: List<MediaStream>): List<MediaStream> {
        val urls = current.mapTo(mutableSetOf()) { it.url }
        return current + extra.filter { urls.add(it.url) }
    }
}
