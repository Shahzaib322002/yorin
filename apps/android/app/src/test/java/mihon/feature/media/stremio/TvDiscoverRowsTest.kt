package mihon.feature.media.stremio

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class TvDiscoverRowsTest {

    private val cinemeta = StremioFixtures.addon(
        StremioFixtures.text("cinemeta_manifest.json"),
        StremioDefaults.CINEMETA,
    )
    private val other = StremioFixtures.addon(
        StremioFixtures.manifest(
            id = "org.other",
            resources = """["catalog","meta"]""",
            extra = ""","catalogs":[{"type":"movie","id":"trending","name":"Trending"},
                {"type":"series","id":"search","name":"Search","extra":[{"name":"search","isRequired":true}]}]""",
        ),
        url = "https://other.example/manifest.json",
        position = 1,
    )

    @Test
    fun `Cinemeta gives the fixed rows, other add-ons one row per plain catalog`() {
        val rows = TvDiscoverRows.catalogRows(listOf(other, cinemeta), 2026)
        rows.map { it.id } shouldBe listOf(
            "popular_movies",
            "popular_series",
            "top_movies",
            "top_series",
            "new_movies",
            "new_series",
            "catalog:org.other/movie/trending",
        )
        rows.first { it.id == "new_movies" }.extra shouldBe listOf("genre" to "2026")
        TvDiscoverRows.genres(rows).first() shouldBe "Action"
        TvDiscoverRows.available(rows, hasGenres = true).let {
            it.take(2) shouldBe listOf("featured", "continue")
            it[it.indexOf("new_series") + 1] shouldBe "genres"
            it.last() shouldBe "catalog:org.other/movie/trending"
        }
    }

    @Test
    fun `without Cinemeta only the add-on rows remain, and disabled add-ons give none`() {
        TvDiscoverRows.catalogRows(listOf(other), 2026).map { it.id } shouldBe
            listOf("catalog:org.other/movie/trending")
        TvDiscoverRows.catalogRows(listOf(other.copy(enabled = false)), 2026) shouldBe emptyList()
    }

    @Test
    fun `the stored order wins and new rows join next to their default neighbour`() {
        val available = listOf("featured", "continue", "popular_movies", "genres", "catalog:a/movie/x")
        TvDiscoverRows.visible(emptyList(), emptySet(), available) shouldBe available
        val stored = listOf("genres", "featured", "popular_movies", "gone")
        TvDiscoverRows.ordered(stored, available) shouldBe
            listOf("genres", "catalog:a/movie/x", "featured", "continue", "popular_movies")
        TvDiscoverRows.visible(stored, setOf("continue"), available).contains("continue") shouldBe false
    }

    @Test
    fun `the grid's type switch finds the same catalog for the other type`() {
        val top = cinemeta.manifest.catalogs.first { it.key == "movie/top" }
        TvDiscoverRows.sibling(cinemeta, top)?.key shouldBe "series/top"
    }
}
