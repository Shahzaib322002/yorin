package mihon.feature.media.stremio

import io.kotest.matchers.shouldBe
import mihon.feature.media.core.VideoFileHints
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows

class StremioRoutesTest {

    @Test
    fun `pasted links become manifest URLs`() {
        StremioRoutes.manifestUrl("stremio://v3-cinemeta.strem.io/manifest.json") shouldBe
            "https://v3-cinemeta.strem.io/manifest.json"
        StremioRoutes.manifestUrl("https://addon.example/abc123/") shouldBe "https://addon.example/abc123/manifest.json"
        StremioRoutes.manifestUrl("addon.example") shouldBe "https://addon.example/manifest.json"
        StremioRoutes.manifestUrl("  http://192.168.1.2:7000/manifest.json  ") shouldBe
            "http://192.168.1.2:7000/manifest.json"
        StremioRoutes.manifestUrl("https://addon.example/manifest.json?key=1") shouldBe
            "https://addon.example/manifest.json?key=1"
    }

    @Test
    fun `text that can't be an add-on link is refused`() {
        assertThrows<StremioUrlException> { StremioRoutes.manifestUrl("") }
        assertThrows<StremioUrlException> { StremioRoutes.manifestUrl("ftp://addon.example") }
        assertThrows<StremioUrlException> { StremioRoutes.manifestUrl("https://") }
    }

    @Test
    fun `resources hang off the base with encoded ids and extras`() {
        val manifest = "https://addon.example/conf%7B1%7D/manifest.json"
        StremioRoutes.baseUrl(manifest) shouldBe "https://addon.example/conf%7B1%7D"
        StremioRoutes.meta(manifest, "series", "tt0903747") shouldBe
            "https://addon.example/conf%7B1%7D/meta/series/tt0903747.json"
        StremioRoutes.stream(manifest, "series", "tt0903747:1:2") shouldBe
            "https://addon.example/conf%7B1%7D/stream/series/tt0903747:1:2.json"
        val catalog = StremioCatalog("movie", "top", "Popular")
        StremioRoutes.catalog(manifest, catalog, listOf("search" to "the office & co", "skip" to "100")) shouldBe
            "https://addon.example/conf%7B1%7D/catalog/movie/top/search=the%20office%20%26%20co&skip=100.json"
        StremioRoutes.configureUrl(manifest) shouldBe "https://addon.example/conf%7B1%7D/configure"
    }

    @Test
    fun `subtitle requests carry the file hints that are known`() {
        StremioRoutes.subtitles(
            "https://opensubtitles-v3.strem.io/manifest.json",
            "movie",
            "tt1375666",
            VideoFileHints(filename = "Inception (2010).mkv", videoSize = 123, videoHash = null),
        ) shouldBe
            "https://opensubtitles-v3.strem.io/subtitles/movie/tt1375666/videoSize=123&filename=Inception%20%282010%29.mkv.json"
        StremioRoutes.subtitles("https://o.example/manifest.json", "series", "tt1:1:2") shouldBe
            "https://o.example/subtitles/series/tt1:1:2.json"
    }
}
