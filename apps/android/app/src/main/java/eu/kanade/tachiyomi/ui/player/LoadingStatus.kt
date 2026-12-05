package eu.kanade.tachiyomi.ui.player

import mihon.feature.media.torrent.TorrentStatus

/**
 * The loading screen's status line, following the real state like desktop's `p2pLoadingLine`: a torrent goes
 * "Getting torrent info…" → "Finding peers (N)…" → "Buffering x%", a web stream "Connecting to <source>…" →
 * "Buffering x%". The UI words it.
 */
sealed interface LoadingStatus {
    /** Asking the sources for streams. */
    data object Searching : LoadingStatus

    data object TorrentInfo : LoadingStatus

    data class FindingPeers(val peers: Int) : LoadingStatus

    data class Connecting(val source: String?) : LoadingStatus

    /** [percent] of the start buffer the player waits for. */
    data class Buffering(val percent: Int) : LoadingStatus

    companion object {
        /** What ExoPlayer buffers before it starts playing (`DEFAULT_BUFFER_FOR_PLAYBACK_MS`). */
        const val START_BUFFER_MS = 2_500L

        fun of(
            phase: PlayerPhase,
            torrentStream: Boolean,
            torrent: TorrentStatus?,
            source: String?,
            bufferedAheadMs: Long,
        ): LoadingStatus {
            if (phase == PlayerPhase.RESOLVING) return Searching
            val buffering = Buffering((bufferedAheadMs * 100 / START_BUFFER_MS).toInt().coerceIn(0, 99))
            if (!torrentStream) return if (bufferedAheadMs > 0) buffering else Connecting(source)
            return when {
                torrent == null || (torrent.phase == TorrentStatus.Phase.FINDING_PEERS && torrent.length <= 0) ->
                    if (torrent != null && torrent.peers > 0) FindingPeers(torrent.peers) else TorrentInfo
                torrent.phase == TorrentStatus.Phase.FINDING_PEERS ||
                    (torrent.peers == 0 && torrent.phase != TorrentStatus.Phase.COMPLETE) -> FindingPeers(torrent.peers)
                else -> buffering
            }
        }
    }
}
