package eu.kanade.tachiyomi.ui.player

import io.kotest.matchers.shouldBe
import mihon.feature.media.torrent.TorrentStatus
import org.junit.jupiter.api.Test

class LoadingStatusTest {

    private fun torrent(phase: TorrentStatus.Phase, peers: Int, length: Long) =
        TorrentStatus(phase, peers, 0, 0, 0, 0, length, 0)

    private fun of(torrent: TorrentStatus?, buffered: Long = 0, torrentStream: Boolean = true) =
        LoadingStatus.of(PlayerPhase.LOADING, torrentStream, torrent, "Seeder", buffered)

    @Test
    fun `resolving searches`() {
        LoadingStatus.of(PlayerPhase.RESOLVING, true, null, null, 0) shouldBe LoadingStatus.Searching
    }

    @Test
    fun `a torrent goes from info to peers to buffering`() {
        of(null) shouldBe LoadingStatus.TorrentInfo
        of(torrent(TorrentStatus.Phase.FINDING_PEERS, 0, 0)) shouldBe LoadingStatus.TorrentInfo
        of(torrent(TorrentStatus.Phase.FINDING_PEERS, 3, 0)) shouldBe LoadingStatus.FindingPeers(3)
        of(torrent(TorrentStatus.Phase.FINDING_PEERS, 0, 1_000)) shouldBe LoadingStatus.FindingPeers(0)
        of(torrent(TorrentStatus.Phase.STREAMING, 0, 1_000)) shouldBe LoadingStatus.FindingPeers(0)
        of(torrent(TorrentStatus.Phase.STREAMING, 7, 1_000), buffered = 1_250) shouldBe LoadingStatus.Buffering(50)
        of(torrent(TorrentStatus.Phase.COMPLETE, 0, 1_000)) shouldBe LoadingStatus.Buffering(0)
    }

    @Test
    fun `a web stream connects then buffers, never showing 100`() {
        of(null, torrentStream = false) shouldBe LoadingStatus.Connecting("Seeder")
        of(null, buffered = 500, torrentStream = false) shouldBe LoadingStatus.Buffering(20)
        of(null, buffered = 9_000, torrentStream = false) shouldBe LoadingStatus.Buffering(99)
    }
}
