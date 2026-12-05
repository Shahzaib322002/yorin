package mihon.feature.media.ui.detail

import io.kotest.matchers.shouldBe
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.SubtitleRef
import mihon.feature.media.core.TorrentRef
import mihon.feature.media.ui.detail.StreamPicker.Quality
import mihon.feature.media.ui.detail.StreamPicker.Selection
import mihon.feature.media.ui.detail.StreamPicker.Type
import org.junit.jupiter.api.Test

class StreamPickerTest {

    private fun stream(
        url: String,
        quality: String? = null,
        label: String? = "Addon",
        detail: String? = null,
        kind: StreamKind = StreamKind.UNKNOWN,
        audioLang: String? = null,
        subtitles: List<String> = emptyList(),
        torrent: Boolean = false,
    ) = MediaStream(
        url = url,
        quality = quality,
        label = label,
        detail = detail,
        kind = kind,
        audioLang = audioLang,
        subtitles = subtitles.map { SubtitleRef("$url.$it.vtt", it, it) },
        torrent = if (torrent) TorrentRef(infoHash = "a".repeat(40)) else null,
    )

    @Test
    fun `quality buckets`() {
        StreamPicker.quality(stream("a", "2160p")) shouldBe Quality.UHD
        StreamPicker.quality(stream("a", "4K HDR")) shouldBe Quality.UHD
        StreamPicker.quality(stream("a", null, detail = "Show.S01E01.UHD.mkv")) shouldBe Quality.UHD
        StreamPicker.quality(stream("a", "1080p")) shouldBe Quality.FHD
        StreamPicker.quality(stream("a", null, detail = "Show 1080p WEB-DL")) shouldBe Quality.FHD
        StreamPicker.quality(stream("a", "720")) shouldBe Quality.HD
        StreamPicker.quality(stream("a", "480p")) shouldBe Quality.OTHER
        StreamPicker.quality(stream("a", "auto")) shouldBe Quality.OTHER
        StreamPicker.quality(stream("a")) shouldBe Quality.OTHER
    }

    @Test
    fun `types, languages and sub or dub`() {
        StreamPicker.type(stream("https://cdn/a.m3u8")) shouldBe Type.WEB
        StreamPicker.type(stream("magnet:?xt", torrent = true)) shouldBe Type.P2P
        StreamPicker.type(stream("https://rd/a", label = "[RD+] Seeder")) shouldBe Type.DEBRID
        StreamPicker.type(stream("https://x/a", detail = "⚡ cached")) shouldBe Type.DEBRID
        StreamPicker.languages(stream("a", audioLang = "ja", subtitles = listOf("en", "eng"))) shouldBe
            setOf("Japanese", "English")
        StreamPicker.kinds(stream("a", kind = StreamKind.DUB)) shouldBe setOf(StreamKind.DUB)
        StreamPicker.kinds(stream("a", detail = "Dual Audio 1080p")) shouldBe setOf(StreamKind.SUB, StreamKind.DUB)
        StreamPicker.kinds(stream("a")) shouldBe emptySet()
    }

    private val mixed = listOf(
        stream("1", "1080p", audioLang = "ja", kind = StreamKind.SUB),
        stream("2", "720p", audioLang = "en", kind = StreamKind.DUB),
        stream("3", "1080p", audioLang = "ja", kind = StreamKind.SUB, torrent = true),
        stream("4", "2160p", audioLang = "ja", detail = "Dual Audio"),
    )

    @Test
    fun `facets show only what differs, languages by count`() {
        val facets = StreamPicker.facets(mixed, anime = true)
        facets.qualities shouldBe listOf(Quality.UHD, Quality.FHD, Quality.HD)
        facets.languages shouldBe listOf("Japanese", "English")
        facets.types shouldBe listOf(Type.WEB, Type.P2P)
        facets.kinds shouldBe listOf(StreamKind.SUB, StreamKind.DUB)
        StreamPicker.facets(mixed, anime = false).kinds shouldBe emptyList()
        StreamPicker.facets(listOf(stream("x", "1080p")), anime = true).isEmpty shouldBe true
    }

    @Test
    fun `filters are OR within a facet and AND across`() {
        fun urls(selection: Selection) = StreamPicker.filter(mixed, selection).map { it.url }
        urls(Selection()) shouldBe listOf("1", "2", "3", "4")
        urls(Selection(qualities = setOf(Quality.FHD, Quality.HD))) shouldBe listOf("1", "2", "3")
        urls(Selection(qualities = setOf(Quality.FHD), types = setOf(Type.WEB))) shouldBe listOf("1")
        // Dual audio counts as either.
        urls(Selection(kinds = setOf(StreamKind.DUB))) shouldBe listOf("2", "4")
        urls(Selection(languages = setOf("English"))) shouldBe listOf("2")
        Selection().toggle(Quality.UHD).toggle(Quality.UHD).isEmpty shouldBe true
    }

    @Test
    fun `best match is Play's pick among the filtered streams, never a torrent`() {
        val groups = listOf(listOf(mixed[2]), listOf(mixed[1], mixed[0]))
        StreamPicker.bestMatch(groups, Selection(), StreamKind.SUB)?.url shouldBe "1"
        StreamPicker.bestMatch(groups, Selection(), StreamKind.DUB)?.url shouldBe "2"
        StreamPicker.bestMatch(groups, Selection(types = setOf(Type.P2P)), null) shouldBe null
        StreamPicker.bestMatch(emptyList(), Selection(), null) shouldBe null
        // A provider that answers later joins the pick.
        StreamPicker.bestMatch(groups + listOf(listOf(mixed[3])), Selection(), null)?.url shouldBe "4"
    }

    @Test
    fun `groups preview three, show all, and search past thirty`() {
        val few = (1..5).map { stream("$it", "1080p") }
        StreamPicker.visible(few, Selection(), expanded = false, query = "").let {
            it.rows.map(MediaStream::url) shouldBe listOf("1", "2", "3")
            it.count shouldBe 5
            it.expandable shouldBe true
            it.searchable shouldBe false
        }
        StreamPicker.visible(few, Selection(), expanded = true, query = "ignored").rows.size shouldBe 5
        StreamPicker.visible(few.take(2), Selection(), expanded = false, query = "").expandable shouldBe false
        StreamPicker.visible(few, Selection(qualities = setOf(Quality.HD)), false, "").count shouldBe 0

        val many = (1..40).map { stream("$it", if (it % 2 == 0) "1080p" else "720p", detail = "Release.$it.x265") }
        StreamPicker.visible(many, Selection(), expanded = true, query = "").let {
            it.searchable shouldBe true
            it.rows.size shouldBe 40
        }
        StreamPicker.visible(many, Selection(), expanded = true, query = "release.12 X265").rows.map { it.url } shouldBe
            listOf("12")
        StreamPicker.visible(many, Selection(qualities = setOf(Quality.FHD)), true, "x265").count shouldBe 20
    }
}
