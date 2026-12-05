package mihon.feature.media.core

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class TorrentMagnetTest {

    private val hash = "08ada5a7a6183aae1e09d831df6748d566095a10"

    @Test
    fun `info hashes are validated and base32 becomes hex`() {
        TorrentMagnet.infoHash(hash.uppercase()) shouldBe hash
        TorrentMagnet.infoHash("urn:btih:$hash") shouldBe hash
        TorrentMagnet.infoHash("BCW2LJ5GDA5K4HQJ3AY56Z2I2VTASWQQ") shouldBe hash
        TorrentMagnet.infoHash("xyz") shouldBe null
        TorrentMagnet.infoHash("g".repeat(40)) shouldBe null
        TorrentMagnet.infoHash("1".repeat(32)) shouldBe null
    }

    @Test
    fun `magnet links give their hash and trackers`() {
        val url = "magnet:?xt=urn:btih:${hash.uppercase()}&dn=Sintel&tr=udp%3A%2F%2Fa.example%3A1%2Fannounce" +
            "&tr=https%3A%2F%2Ft.example%2Fannounce"
        TorrentMagnet.hashOfMagnet(url) shouldBe hash
        TorrentMagnet.trackersOfMagnet(url) shouldBe listOf("udp://a.example:1/announce", "https://t.example/announce")
        TorrentMagnet.hashOfMagnet("https://example.com/?xt=urn:btih:$hash") shouldBe null
        TorrentMagnet.identity(hash, 2) shouldBe "magnet:?xt=urn:btih:$hash&so=2"
        TorrentMagnet.identity(hash, null) shouldBe "magnet:?xt=urn:btih:$hash"
    }

    @Test
    fun `seeders and size come from the add-on's text`() {
        TorrentMagnet.seeders("Show 1080p\n👤 52 💾 1.2 GB ⚙️ Site") shouldBe 52
        TorrentMagnet.seeders("Seeders: 7 · 700 MB") shouldBe 7
        TorrentMagnet.seeders("no numbers") shouldBe null
        TorrentMagnet.sizeBytes("👤 52 💾 700 MB") shouldBe 700L * 1024 * 1024
        TorrentMagnet.sizeBytes("💾 4,5 GiB") shouldBe (4.5 * 1073741824.0).toLong()
        TorrentMagnet.sizeBytes("1080p WEB") shouldBe null
    }
}
