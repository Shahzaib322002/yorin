package mihon.feature.media.stremio

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class StremioSelectionTest {

    private val cinemeta = StremioFixtures.addon(
        StremioFixtures.text("cinemeta_manifest.json"),
        url = StremioDefaults.CINEMETA,
        position = 0,
    )
    private val subtitles = StremioFixtures.addon(
        StremioFixtures.text("opensubtitles_manifest.json"),
        url = StremioDefaults.OPENSUBTITLES,
        position = 1,
    )
    private val kitsuStreams = StremioFixtures.addon(
        StremioFixtures.manifest(id = "kitsu", idPrefixes = """["kitsu:"]""", types = """["series","anime"]"""),
        url = "https://kitsu.example/manifest.json",
        position = 3,
    )
    private val ttStreams = StremioFixtures.addon(
        StremioFixtures.manifest(id = "tt"),
        url = "https://tt.example/manifest.json",
        position = 2,
    )

    private val all = listOf(kitsuStreams, cinemeta, ttStreams, subtitles)

    @Test
    fun `an add-on answers when it has the resource, the type and a matching id prefix`() {
        StremioSelection.answering(all, "stream", "series", "tt0903747:1:1") shouldBe listOf(ttStreams)
        StremioSelection.answering(all, "stream", "series", "kitsu:11:3") shouldBe listOf(kitsuStreams)
        StremioSelection.answering(all, "stream", "movie", "kitsu:11") shouldBe emptyList()
        StremioSelection.answering(all, "subtitles", "movie", "tt1375666") shouldBe listOf(subtitles)
        StremioSelection.metaAddon(all, "series", "tt0903747") shouldBe cinemeta
        StremioSelection.metaAddon(all, "series", "kitsu:1") shouldBe null
    }

    @Test
    fun `disabled add-ons and ones that need setting up never answer, the rest come in the user's order`() {
        val second = ttStreams.copy(key = "b", position = 0)
        val disabled = ttStreams.copy(key = "c", enabled = false)
        val lost = ttStreams.copy(key = "d", url = "stremio-secret://tt.example/abcd")
        StremioSelection.answering(listOf(ttStreams, second, disabled, lost), "stream", "movie", "tt1") shouldBe
            listOf(second, ttStreams)
    }

    @Test
    fun `Discover gets catalogs without a required extra, Search the ones taking a query`() {
        StremioSelection.discoverCatalogs(cinemeta).map { it.key } shouldBe
            listOf("movie/top", "series/top", "movie/imdbRating", "series/imdbRating")
        StremioSelection.searchCatalogs(all).map { it.second.key } shouldBe listOf("movie/top", "series/top")
    }

    @Test
    fun `configured URLs are kept out of the database`() {
        val configurable = StremioManifest.parse(
            StremioFixtures.manifest(extra = ""","behaviorHints":{"configurable":true}"""),
        )
        StremioSecrets.isConfigured(StremioDefaults.CINEMETA, cinemeta.manifest) shouldBe false
        StremioSecrets.isConfigured("https://a.example/stremio/manifest.json", cinemeta.manifest) shouldBe false
        StremioSecrets.isConfigured("https://a.example/eyJ0b2tlbiI6IjEyMzQ1Njc4OTAifQ/manifest.json", null) shouldBe
            true
        StremioSecrets.isConfigured("https://a.example/en/manifest.json", configurable) shouldBe true
        StremioSecrets.isConfigured("https://a.example/manifest.json?apikey=1", null) shouldBe true
        val placeholder = StremioSecrets.placeholder("https://a.example/secret-token/manifest.json")
        placeholder.startsWith("stremio-secret://a.example/") shouldBe true
        placeholder.contains("secret-token") shouldBe false
        StremioSecrets.host(placeholder) shouldBe "a.example"
    }
}
