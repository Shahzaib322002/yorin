package mihon.feature.media.torrent

import mihon.feature.media.core.P2PStartRule

/**
 * When the player should give up on a torrent it is waiting for. HTTP streams fail over after a fixed time, but a
 * torrent can be slow to start and still deliver: it is given up only when it failed, or when the player has waited
 * [patienceMs] with no new data for that long. Before it first played it gets [startMs] from its start for torrent
 * info and peers, whatever started it. A torrent paused on purpose (the VPN dropped) or complete is never given up.
 */
class TorrentPatience(
    private val clock: () -> Long,
    private val patienceMs: Long = PATIENCE_MS,
    private val startMs: Long = P2PStartRule.TORRENT_START_MS,
) {
    private val startedAt = clock()
    private var have = -1L
    private var progressAt = startedAt
    private var waitingSince: Long? = null

    /** [waiting]: the player is loading, or buffering while it should play. [played]: it was ready this load. */
    fun giveUp(status: TorrentStatus?, waiting: Boolean, played: Boolean): Boolean {
        status ?: return false
        val now = clock()
        if (status.have > have) {
            have = status.have
            progressAt = now
        }
        if (status.phase == TorrentStatus.Phase.FAILED) return true
        if (!played) {
            if (!waiting || now - startedAt < startMs) return false
            return when (status.phase) {
                TorrentStatus.Phase.FINDING_PEERS -> true
                TorrentStatus.Phase.STREAMING -> now - progressAt >= patienceMs
                else -> false
            }
        }
        if (!waiting || status.phase != TorrentStatus.Phase.STREAMING) {
            waitingSince = null
            return false
        }
        val since = waitingSince ?: now.also { waitingSince = it }
        if (now - since < patienceMs || now - progressAt < patienceMs) return false
        waitingSince = null
        return true
    }

    companion object {
        const val PATIENCE_MS = 20_000L
    }
}
