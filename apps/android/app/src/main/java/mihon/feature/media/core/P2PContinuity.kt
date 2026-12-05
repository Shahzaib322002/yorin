package mihon.feature.media.core

import kotlin.math.abs
import kotlin.math.roundToInt

/*
 * P2P from one episode to the next, and what happens when a torrent gets no peers (docs/MEDIA_PLAN.md, "P2P: next
 * episode, start deadline, retries"). The same rules and names as iOS `MediaCore/Stremio/P2PContinuity.swift` and
 * the desktop's `p2p-continuity.ts`.
 */

object StreamProvider {
    /** The P2P offer label's suffix ("Seeder · P2P"). */
    const val P2P_SUFFIX = " · P2P"

    /** The add-on or source a stream label belongs to: "Seeder · P2P" and "Seeder" are both "Seeder". */
    fun name(label: String?): String? {
        var name = label?.trim().orEmpty()
        if (name.endsWith(P2P_SUFFIX)) name = name.removeSuffix(P2P_SUFFIX).trim()
        return name.ifEmpty { null }
    }

    /** Whether [label] is one of [provider]'s streams (P2P or not). */
    fun matches(label: String?, provider: String?): Boolean {
        val wanted = name(provider) ?: return false
        return name(label) == wanted
    }

    private val GROUP_CHARS = Regex("^[\\p{L}\\p{N}]+$")
    private val NOT_GROUPS = setOf("dl", "rip", "hd", "sd", "raw", "web")

    /**
     * The release group of a release or file name: "Show.S01E02.1080p.WEB-DL.x264-NTb.mkv" → "ntb",
     * "[SubsPlease] Show - 02 (1080p).mkv" → "subsplease". Lower-cased; null when there is none.
     */
    fun releaseGroup(name: String?): String? {
        val n = name?.trim()?.ifEmpty { null } ?: return null
        if (n.startsWith("[")) {
            val close = n.indexOf(']')
            if (close < 0) return null
            return n.substring(1, close).trim().ifEmpty { null }?.lowercase()
        }
        var base = n
        val dot = base.lastIndexOf('.')
        if (dot >= 0 && base.length - dot <= 5) base = base.substring(0, dot)
        // Scene names have no spaces ("Show - 05" is not a group).
        if (' ' in base) return null
        val dash = base.lastIndexOf('-')
        if (dash < 0) return null
        val group = base.substring(dash + 1)
        if (group.length !in 2..20 || !GROUP_CHARS.matches(group) || group.all(Char::isDigit)) return null
        if (group.lowercase() in NOT_GROUPS) return null
        return group.lowercase()
    }

    /** The group a stream names: its file name, then any line of its source's text. */
    fun groupOf(stream: MediaStream): String? =
        (listOfNotNull(stream.file?.filename) + stream.detail?.lines().orEmpty()).firstNotNullOfOrNull(::releaseGroup)
}

/** Free space a P2P torrent needs: its size plus [MARGIN_BYTES] (desktop `yorin_torrent::cache::fits`). */
object TorrentSpace {
    const val MARGIN_BYTES = 1024L * 1024 * 1024

    /** Web streams, unknown sizes and unknown free space always fit. */
    fun fits(stream: MediaStream, freeBytes: Long?): Boolean {
        val size = stream.file?.videoSize ?: return true
        if (stream.torrent == null || freeBytes == null || size <= 0) return true
        return size + MARGIN_BYTES <= freeBytes
    }
}

/** What a stream that played was: the next episode looks for the same. */
data class StreamTrait(
    /** [StreamProvider.name] of its provider. */
    val provider: String,
    val isP2p: Boolean,
    /** Height ("1080p" → 1080), when known. */
    val resolution: Int? = null,
    val sizeBytes: Long? = null,
    /** Lower-cased ([StreamProvider.releaseGroup]). */
    val releaseGroup: String? = null,
) {
    companion object {
        /** Null for a stream without a provider. */
        fun of(stream: MediaStream, provider: String? = stream.label): StreamTrait? = StreamProvider.name(provider)
            ?.let { name ->
                StreamTrait(
                    provider = name,
                    isP2p = stream.torrent != null,
                    resolution = StreamRanker.qualityHeight(stream.quality),
                    sizeBytes = stream.file?.videoSize?.takeIf { it > 0 },
                    releaseGroup = StreamProvider.groupOf(stream),
                )
            }
    }
}

/** Rule 1: the next episode keeps the source and kind. */
object SameSourceRule {

    /**
     * [streams] with the previous provider's streams of the same kind first (same resolution, then the same release
     * group, then the nearest size), then that provider's other kind, then everything else in the order given. A P2P
     * torrent that can't fit in [freeBytes] is never moved forward. [provider] names a stream's provider.
     */
    fun order(
        streams: List<MediaStream>,
        previous: StreamTrait,
        freeBytes: Long? = null,
        provider: (MediaStream) -> String? = MediaStream::label,
    ): List<MediaStream> {
        val sameKind = mutableListOf<Pair<List<Int>, MediaStream>>()
        val otherKind = mutableListOf<MediaStream>()
        val rest = mutableListOf<MediaStream>()
        for (stream in streams) {
            when {
                !TorrentSpace.fits(stream, freeBytes) || !StreamProvider.matches(provider(stream), previous.provider) ->
                    rest += stream
                (stream.torrent != null) == previous.isP2p -> sameKind += closeness(stream, previous) to stream
                else -> otherKind += stream
            }
        }
        // sortedWith is stable: equally close streams keep their order.
        val sorted = sameKind.sortedWith { a, b ->
            a.first.zip(b.first).map { (x, y) -> x.compareTo(y) }.firstOrNull { it != 0 } ?: 0
        }
        return sorted.map { it.second } + otherKind + rest
    }

    /** Lower is closer: resolution steps away, a different release group, the size difference in tenths. */
    internal fun closeness(stream: MediaStream, previous: StreamTrait): List<Int> {
        val height = StreamRanker.qualityHeight(stream.quality)
        val had = previous.resolution
        val steps = when {
            had != null && height != null -> abs(step(had) - step(height))
            had == null && height == null -> 0
            else -> 1
        }
        val group = previous.releaseGroup?.let { if (StreamProvider.groupOf(stream) == it) 0 else 1 } ?: 0
        val hadSize = previous.sizeBytes
        val hasSize = stream.file?.videoSize
        val size = when {
            hadSize != null && hadSize > 0 && hasSize != null && hasSize > 0 ->
                minOf(100, (abs(hasSize - hadSize).toDouble() / hadSize * 10).roundToInt())
            hadSize == null -> 0
            else -> 100
        }
        return listOf(steps, group, size)
    }

    /** 2160 → 0, 1440 → 1, 1080 → 2, 720 → 3, 576/480 → 4, lower → 5. */
    internal fun step(height: Int): Int = when {
        height >= 2000 -> 0
        height >= 1300 -> 1
        height >= 1000 -> 2
        height >= 700 -> 3
        height >= 470 -> 4
        else -> 5
    }
}

/** Rule 2: how long a stream may take to start. */
object P2PStartRule {
    /** Torrent info and peers (the engine gives up resolving after 60 s). */
    const val TORRENT_START_MS = 100_000L

    /** A P2P start always gets the torrent deadline, whatever started it; a web stream its own. */
    fun deadlineMs(isP2p: Boolean, webMs: Long): Long = if (isP2p) maxOf(webMs, TORRENT_START_MS) else webMs
}

/** Why a P2P torrent failed, for [P2PRetryRule]. */
enum class P2PFailure {
    /** No torrent info or no peers by the deadline ("No peers found for this torrent", the player's timeout). */
    NO_PEERS,

    /** The video doesn't fit in free space. */
    NO_SPACE,

    /** Torrents can't start at all here: streaming off, needs a VPN, the explanation not accepted. */
    BLOCKED,

    /** Anything else (no video file, stalled, ended early). */
    OTHER,
    ;

    companion object {
        /** From the engine's or the player's message. */
        fun classify(message: String?): P2PFailure {
            val lower = message.orEmpty().lowercase()
            return when {
                "no peers" in lower || "took too long" in lower || "timed out" in lower -> NO_PEERS
                "free space" in lower -> NO_SPACE
                listOf(
                    "vpn",
                    "streaming is off",
                    "turned off",
                    "needs your ok",
                    "accept how torrent",
                    "isn't available",
                )
                    .any { it in lower } -> BLOCKED
                else -> OTHER
            }
        }
    }
}

/** What one episode's P2P attempts were. Keys are the torrents' [TorrentMagnet.identity]. */
data class P2PAttempts(
    /** Torrents started, first start only, per provider. */
    val started: Map<String, List<String>> = emptyMap(),
    /** Torrents already started again (one per episode). */
    val retried: Set<String> = emptySet(),
) {
    fun didStart(key: String, provider: String): P2PAttempts {
        val list = started[provider].orEmpty()
        return if (key in list) this else copy(started = started + (provider to list + key))
    }

    fun didRetry(key: String): P2PAttempts = copy(retried = retried + key)
}

sealed interface P2PRetryStep {
    /** Start the same torrent again from scratch. */
    data class Retry(val key: String) : P2PRetryStep

    /** Start this torrent of the same add-on. */
    data class Next(val key: String) : P2PRetryStep

    /** The add-on is done: failover goes on to other sources (no other P2P on its own). */
    data object FallBack : P2PRetryStep
}

/** A P2P torrent the failed one could be replaced with (the same episode's list, in its order). */
data class P2PCandidate(val key: String, val label: String?, val fits: Boolean = true, val tried: Boolean = false)

/** Rule 3: retry, then the next torrent of the same add-on, then other sources. */
object P2PRetryRule {
    /** Torrents from one add-on per episode (retries don't count). */
    const val TORRENTS_PER_ADDON = 3

    fun step(
        failedKey: String,
        provider: String,
        failure: P2PFailure,
        attempts: P2PAttempts,
        candidates: List<P2PCandidate>,
    ): P2PRetryStep {
        if (failure == P2PFailure.BLOCKED) return P2PRetryStep.FallBack
        // One retry per episode: the torrent it started with (later ones go straight to the next).
        if (failure == P2PFailure.NO_PEERS && attempts.retried.isEmpty()) return P2PRetryStep.Retry(failedKey)
        val started = attempts.started[provider].orEmpty()
        if ((started + failedKey).toSet().size >= TORRENTS_PER_ADDON) return P2PRetryStep.FallBack
        val next = candidates.firstOrNull { candidate ->
            candidate.key != failedKey && !candidate.tried && candidate.fits && candidate.key !in started &&
                StreamProvider.matches(candidate.label, provider)
        }
        return next?.let { P2PRetryStep.Next(it.key) } ?: P2PRetryStep.FallBack
    }
}
