package mihon.feature.media.ui.detail

import io.kotest.matchers.shouldBe
import mihon.feature.media.core.DebridRef
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.TorrentRef
import mihon.feature.media.core.VideoFileHints
import mihon.feature.media.torbox.TorBoxApi
import org.junit.jupiter.api.Test

class StreamGroupsTest {

    private fun torrent(url: String, addon: String, quality: String?, seeders: Int?) =
        MediaStream(url, quality = quality, label = addon, torrent = TorrentRef(url, seeders = seeders))

    private fun torbox(url: String, addon: String, quality: String?, seeders: Int?) = MediaStream(
        url,
        quality = quality,
        label = TorBoxApi.label(addon),
        detail = "TB ⚡ · Release.Name.mkv",
        debrid = DebridRef("TB", TorrentRef(url, seeders = seeders)),
    )

    @Test
    fun `groups by add-on, web then TorBox then torrents, torrent-only add-ons last`() {
        val streams = listOf(
            torrent("t1", "Seeder", "720p", 900),
            MediaStream("w1", quality = "720p", label = "Comet"),
            torrent("t2", "Seeder", "1080p", 12),
            torrent("t3", "Seeder", "1080p", 40),
            torbox("b1", "Comet", "1080p", 5),
            MediaStream("w2", quality = "1080p", label = "Comet"),
        )
        val groups = StreamGroups.group(streams) { "Server $it" }
        groups.map { it.name } shouldBe listOf("Comet", "Seeder")
        groups[0].streams.map { it.url } shouldBe listOf("w1", "w2", "b1")
        groups[1].streams.map { it.url } shouldBe listOf("t3", "t2", "t1")
        groups[0].qualities shouldBe "720p · 1080p"
        groups[1].torrentOnly shouldBe true
        groups[0].torrentOnly shouldBe false
    }

    @Test
    fun `indexed groups point back into the list`() {
        val streams = listOf(
            torrent("t1", "Seeder", "1080p", 1),
            MediaStream("w1", label = "Seeder"),
            MediaStream("u1", label = null),
        )
        StreamGroups.indexed(streams) shouldBe listOf("Seeder" to listOf(1, 0), null to listOf(2))
    }

    @Test
    fun `facts read flags, size and seeders from the add-on's text`() {
        val stream = MediaStream(
            "w",
            label = "Seeder",
            detail = "Show.S01E01.1080p.WEB · 👤 52 💾 1.4 GB ⚙️ Site · 🇬🇧 / 🇮🇹 / 🇬🇧",
        )
        val facts = StreamGroups.facts(stream)
        facts.flags shouldBe "🇬🇧 🇮🇹"
        facts.seeders shouldBe 52
        facts.sizeBytes shouldBe (1.4 * 1024 * 1024 * 1024).toLong()
        facts.release shouldBe stream.detail
    }

    @Test
    fun `facts prefer the stream's own size and seeders and drop the TorBox prefix`() {
        val stream = torbox("b", "Comet", "1080p", 7).copy(file = VideoFileHints(videoSize = 1000))
        val facts = StreamGroups.facts(stream)
        facts.seeders shouldBe 7
        facts.sizeBytes shouldBe 1000L
        facts.release shouldBe "Release.Name.mkv"
        facts.flags shouldBe null
    }

    @Test
    fun `TorBox streams are listed under their add-on`() {
        StreamGroups.provider(torbox("b", "Comet", null, null)) shouldBe "Comet"
        StreamGroups.provider(MediaStream("w", label = " ")) shouldBe null
    }
}
