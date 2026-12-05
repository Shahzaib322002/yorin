package mihon.feature.media.torrent

import io.kotest.matchers.shouldBe
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamOffer
import mihon.feature.media.core.TorrentRef
import org.junit.jupiter.api.Test
import tachiyomi.core.common.preference.InMemoryPreferenceStore

class TorrentGateTest {

    @Test
    fun `on by default, no VPN rule, and the warning not seen yet`() {
        val prefs = TorrentPreferences(InMemoryPreferenceStore())
        prefs.enabled.get() shouldBe true
        prefs.requireVpn.get() shouldBe false
        prefs.warningSeen.get() shouldBe false
        prefs.cacheGb.get() shouldBe 2
        // So with the defaults torrents list even without a VPN.
        TorrentGate.of(prefs.enabled.get(), available = true, prefs.requireVpn.get(), vpnActive = false) shouldBe
            TorrentGate.READY
    }

    @Test
    fun `the switch, the engine and the VPN gate decide`() {
        TorrentGate.of(enabled = false, available = true, requireVpn = true, vpnActive = true) shouldBe TorrentGate.OFF
        TorrentGate.of(enabled = true, available = false, requireVpn = false, vpnActive = true) shouldBe
            TorrentGate.UNAVAILABLE
        TorrentGate.of(enabled = true, available = true, requireVpn = true, vpnActive = false) shouldBe
            TorrentGate.NEEDS_VPN
        TorrentGate.of(enabled = true, available = true, requireVpn = true, vpnActive = true) shouldBe
            TorrentGate.READY
        TorrentGate.of(enabled = true, available = true, requireVpn = false, vpnActive = false) shouldBe
            TorrentGate.READY
        TorrentGate.entries.filter { it.listsTorrents } shouldBe listOf(TorrentGate.READY)
    }

    private val web = MediaStream("https://cdn.example/a.m3u8", label = "Add-on")
    private val torrent = MediaStream(
        "magnet:?xt=urn:btih:${"a".repeat(40)}",
        label = "Add-on",
        torrent = TorrentRef("a".repeat(40)),
    )

    // Three torrents returned, one with a hash the engine can't use.
    private val offer =
        StreamOffer(listOf(web), hiddenTorrents = 3, torrents = listOf(torrent, torrent.copy(url = "b")))

    @Test
    fun `the picker hides torrents when off or blocked and lists them when ready`() {
        TorrentPickerRows.of(offer, TorrentGate.OFF) shouldBe TorrentPickerRows(emptyList(), 3, needsVpn = false)
        TorrentPickerRows.of(offer, TorrentGate.UNAVAILABLE) shouldBe
            TorrentPickerRows(emptyList(), 3, needsVpn = false)
        TorrentPickerRows.of(offer, TorrentGate.NEEDS_VPN) shouldBe TorrentPickerRows(emptyList(), 3, needsVpn = true)
        TorrentPickerRows.of(offer, TorrentGate.READY) shouldBe
            TorrentPickerRows(offer.torrents, 1, needsVpn = false)
        TorrentPickerRows.of(StreamOffer(listOf(web)), TorrentGate.NEEDS_VPN) shouldBe
            TorrentPickerRows(emptyList(), 0, needsVpn = false)
    }

    @Test
    fun `engine status reads into the chip's phases`() {
        val values = longArrayOf(1, 12, 5, 2_000_000, 0, 250, 1000, 0)
        val streaming = TorrentStatus.from(values, null, vpnPaused = false)
        streaming.phase shouldBe TorrentStatus.Phase.STREAMING
        streaming.peers shouldBe 12
        streaming.downloaded shouldBe 0.25f
        TorrentStatus.from(longArrayOf(3, 0, 0, 0, 0, 0, 0, 0), null, vpnPaused = true).phase shouldBe
            TorrentStatus.Phase.VPN_LOST
        TorrentStatus.from(longArrayOf(3, 0, 0, 0, 0, 0, 0, 0), null, vpnPaused = false).phase shouldBe
            TorrentStatus.Phase.PAUSED
        TorrentStatus.from(longArrayOf(4, 0, 0, 0, 0, 0, 0, 0), "No peers", vpnPaused = false).error shouldBe "No peers"
        TorrentStatus.from(longArrayOf(-1, 0, 0, 0, 0, 0, 0, 0), null, vpnPaused = false).phase shouldBe
            TorrentStatus.Phase.CLOSED
    }
}
