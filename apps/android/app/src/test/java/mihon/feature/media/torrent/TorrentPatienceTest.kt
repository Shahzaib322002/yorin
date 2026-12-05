package mihon.feature.media.torrent

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class TorrentPatienceTest {

    private var now = 0L
    private val patience = TorrentPatience({ now }, patienceMs = 20_000)

    private fun status(phase: TorrentStatus.Phase, have: Long = 0) =
        TorrentStatus(phase, peers = 3, seeders = 3, downBps = 0, upBps = 0, have = have, length = 1000, uploaded = 0)

    @Test
    fun `slow but moving is never given up`() {
        for (i in 1..10) {
            now += 15_000
            patience.giveUp(
                status(TorrentStatus.Phase.STREAMING, have = i * 10L),
                waiting = true,
                played = true,
            ) shouldBe
                false
        }
    }

    @Test
    fun `waiting with no new data for the patience gives up`() {
        patience.giveUp(status(TorrentStatus.Phase.STREAMING, have = 10), waiting = true, played = true) shouldBe false
        now += 19_000
        patience.giveUp(status(TorrentStatus.Phase.STREAMING, have = 10), waiting = true, played = true) shouldBe false
        now += 2_000
        patience.giveUp(status(TorrentStatus.Phase.STREAMING, have = 10), waiting = true, played = true) shouldBe true
    }

    @Test
    fun `finding peers, a VPN pause and a complete file wait, a failure gives up at once`() {
        for (phase in listOf(
            TorrentStatus.Phase.FINDING_PEERS,
            TorrentStatus.Phase.VPN_LOST,
            TorrentStatus.Phase.COMPLETE,
        )) {
            now += 60_000
            patience.giveUp(status(phase), waiting = true, played = true) shouldBe false
        }
        patience.giveUp(status(TorrentStatus.Phase.FAILED), waiting = true, played = true) shouldBe true
        patience.giveUp(null, waiting = true, played = true) shouldBe false
    }

    @Test
    fun `before it plays a torrent gets the full start deadline for info and peers`() {
        patience.giveUp(status(TorrentStatus.Phase.FINDING_PEERS), waiting = true, played = false) shouldBe false
        now += 99_000
        patience.giveUp(status(TorrentStatus.Phase.FINDING_PEERS), waiting = true, played = false) shouldBe false
        patience.giveUp(status(TorrentStatus.Phase.STREAMING), waiting = true, played = false) shouldBe false
        now += 1_000
        patience.giveUp(status(TorrentStatus.Phase.FINDING_PEERS), waiting = true, played = false) shouldBe true
        patience.giveUp(status(TorrentStatus.Phase.VPN_LOST), waiting = true, played = false) shouldBe false
    }

    @Test
    fun `past the start deadline a torrent still sending data keeps waiting`() {
        now += 95_000
        patience.giveUp(status(TorrentStatus.Phase.STREAMING, have = 10), waiting = true, played = false) shouldBe false
        now += 10_000
        patience.giveUp(status(TorrentStatus.Phase.STREAMING, have = 10), waiting = true, played = false) shouldBe false
        now += 10_000
        patience.giveUp(status(TorrentStatus.Phase.STREAMING, have = 10), waiting = true, played = false) shouldBe true
        patience.giveUp(status(TorrentStatus.Phase.FAILED), waiting = false, played = false) shouldBe true
    }

    @Test
    fun `playing or paused by the user never counts as waiting`() {
        now += 60_000
        patience.giveUp(status(TorrentStatus.Phase.STREAMING), waiting = false, played = true) shouldBe false
        // The wait starts when buffering starts, not at the last data.
        patience.giveUp(status(TorrentStatus.Phase.STREAMING), waiting = true, played = true) shouldBe false
    }
}
