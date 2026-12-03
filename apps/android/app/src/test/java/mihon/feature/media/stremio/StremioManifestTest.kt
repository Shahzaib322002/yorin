package mihon.feature.media.stremio

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows

class StremioManifestTest {

    @Test
    fun `Cinemeta's manifest parses with its catalogs and extras`() {
        val manifest = StremioManifest.parse(StremioFixtures.text("cinemeta_manifest.json"))
        manifest.id shouldBe "com.linvo.cinemeta"
        manifest.resourceNames shouldBe listOf("catalog", "meta", "addon_catalog")
        manifest.types shouldBe listOf("movie", "series")
        manifest.idPrefixes shouldBe listOf("tt")
        val top = manifest.catalogs.first { it.key == "movie/top" }
        top.name shouldBe "Popular"
        top.searchable shouldBe true
        top.supports("skip") shouldBe true
        top.genres.first() shouldBe "Action"
        val year = manifest.catalogs.first { it.key == "movie/year" }
        year.required().map { it.name } shouldBe listOf("genre")
        year.required(setOf("genre")) shouldBe emptyList()
        year.searchable shouldBe false
        manifest.configurable shouldBe false
    }

    @Test
    fun `object resources narrow types and id prefixes for that resource only`() {
        val manifest = StremioManifest.parse(
            StremioFixtures.manifest(
                resources = """["catalog",{"name":"stream","types":["series"],"idPrefixes":["kitsu:"]}]""",
                types = """["movie","series","anime"]""",
            ),
        )
        manifest.answers("stream", "series", "kitsu:1:2") shouldBe true
        manifest.answers("stream", "movie", "kitsu:1") shouldBe false
        manifest.answers("stream", "series", "tt123:1:1") shouldBe false
        manifest.answers("catalog", "anime", null) shouldBe true
        manifest.answers("meta", "movie", "tt1") shouldBe false
    }

    @Test
    fun `the legacy extraSupported and extraRequired lists and genres are read`() {
        val manifest = StremioManifest.parse(
            StremioFixtures.manifest(
                resources = """["catalog"]""",
                extra = ""","catalogs":[{"type":"movie","id":"x","name":"X","genres":["A","B"],
                    "extraSupported":["search","genre"],"extraRequired":["search"]}]""",
            ),
        )
        val catalog = manifest.catalogs.single()
        catalog.supports("search") shouldBe true
        catalog.required().map { it.name } shouldBe listOf("search")
        catalog.genres shouldBe listOf("A", "B")
        // Search is required, but a search catalog may still require it.
        catalog.searchable shouldBe true
    }

    @Test
    fun `behaviour hints say whether an add-on is configurable`() {
        val manifest = StremioManifest.parse(
            StremioFixtures.manifest(extra = ""","behaviorHints":{"configurable":true,"configurationRequired":true}"""),
        )
        manifest.configurable shouldBe true
        manifest.configurationRequired shouldBe true
    }

    @Test
    fun `a manifest without an id, name or resources is refused`() {
        assertThrows<StremioManifestException> { StremioManifest.parse("<html></html>") }
        assertThrows<StremioManifestException> { StremioManifest.parse("""{"name":"x","resources":["stream"]}""") }
        assertThrows<StremioManifestException> { StremioManifest.parse("""{"id":"x","name":"x","resources":[]}""") }
    }

    @Test
    fun `no id prefixes means any id, an empty type list means any type`() {
        val manifest = StremioManifest.parse(StremioFixtures.manifest(types = "[]", idPrefixes = null))
        manifest.answers("stream", "channel", "yt:abc") shouldBe true
    }
}
