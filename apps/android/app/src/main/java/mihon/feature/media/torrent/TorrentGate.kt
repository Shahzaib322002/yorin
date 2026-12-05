package mihon.feature.media.torrent

import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamOffer

/**
 * What a source picker shows for an offer's torrents: the rows it lists (after every web and debrid stream), and the
 * "N torrent streams hidden" line, with "Needs a VPN" when that is why.
 */
data class TorrentPickerRows(val listed: List<MediaStream>, val hidden: Int, val needsVpn: Boolean) {
    companion object {
        fun of(offer: StreamOffer, gate: TorrentGate): TorrentPickerRows {
            val listed = if (gate.listsTorrents) offer.torrents else emptyList()
            val hidden = offer.hiddenTorrentCount(listed = gate.listsTorrents)
            return TorrentPickerRows(listed, hidden, needsVpn = hidden > 0 && gate == TorrentGate.NEEDS_VPN)
        }
    }
}

/** Whether torrent streams may be listed and started now (desktop `torrent::gate`). */
enum class TorrentGate {
    /** The user turned torrent streaming off. */
    OFF,

    /** This build has no engine for the device's ABI. */
    UNAVAILABLE,

    /** "Only when a VPN is connected" is on and no VPN carries the traffic. */
    NEEDS_VPN,
    READY,
    ;

    val listsTorrents: Boolean get() = this == READY

    companion object {
        fun of(enabled: Boolean, available: Boolean, requireVpn: Boolean, vpnActive: Boolean): TorrentGate = when {
            !enabled -> OFF
            !available -> UNAVAILABLE
            requireVpn && !vpnActive -> NEEDS_VPN
            else -> READY
        }
    }
}

/** What the player's P2P chip shows for a playing torrent. */
data class TorrentStatus(
    val phase: Phase,
    val peers: Int,
    val seeders: Int,
    val downBps: Long,
    val upBps: Long,
    /** Bytes of the file downloaded, and its size (0 until resolved). */
    val have: Long,
    val length: Long,
    val uploaded: Long,
    val error: String? = null,
) {
    enum class Phase { FINDING_PEERS, STREAMING, COMPLETE, PAUSED, VPN_LOST, FAILED, CLOSED }

    /** 0…1 of the file downloaded. */
    val downloaded: Float get() = if (length > 0) (have.toDouble() / length).toFloat().coerceIn(0f, 1f) else 0f

    companion object {
        /** From [TorrentNative.status]; a paused torrent reads as [Phase.VPN_LOST] when the VPN watchdog paused it. */
        fun from(values: LongArray, error: String?, vpnPaused: Boolean): TorrentStatus {
            val phase = when (values.getOrNull(0)) {
                0L -> Phase.FINDING_PEERS
                1L -> Phase.STREAMING
                2L -> Phase.COMPLETE
                3L -> if (vpnPaused) Phase.VPN_LOST else Phase.PAUSED
                4L -> Phase.FAILED
                else -> Phase.CLOSED
            }
            fun at(i: Int) = values.getOrElse(i) { 0L }
            return TorrentStatus(
                phase = phase,
                peers = at(1).toInt(),
                seeders = at(2).toInt(),
                downBps = at(3),
                upBps = at(4),
                have = at(5),
                length = at(6),
                uploaded = at(7),
                error = error,
            )
        }
    }
}
