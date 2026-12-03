package mihon.feature.media.discover

import io.kotest.matchers.ints.shouldBeGreaterThanOrEqual
import io.kotest.matchers.ints.shouldBeLessThan
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonObject
import mihon.feature.media.runtime.MediaItem
import org.junit.jupiter.api.Test

class CatalogMatcherTest {

    private fun item(title: String, year: Int? = null, english: String? = null, type: String? = "TV") = MediaItem(
        id = title, title = title, url = "/$title", cover = null, englishTitle = english, type = type, year = year,
        genres = emptyList(), subCount = null, dubCount = null, raw = JsonObject(emptyMap()),
    )

    private val frieren = CatalogMedia(
        id = 154587,
        idMal = 52991,
        romaji = "Sousou no Frieren",
        english = "Frieren: Beyond Journey's End",
        synonyms = listOf("Frieren at the Funeral"),
        format = "TV",
        seasonYear = 2023,
        year = 2023,
    )

    private val season2 = CatalogMedia(
        id = 2,
        idMal = 2,
        romaji = "Kimetsu no Yaiba Season 2",
        english = "Demon Slayer Season 2",
        year = 2021,
    )

    @Test
    fun `scores titles across romaji, English and synonyms with the year`() {
        CatalogMatchScoring.score(frieren, item("Frieren: Beyond Journey's End", 2023)) shouldBe 100
        CatalogMatchScoring.score(frieren, item("Sousou no Frieren", 2023)) shouldBe 100
        CatalogMatchScoring.score(frieren, item("Sousou no Frieren", 2010)) shouldBeLessThan CatalogMatchScoring.ACCEPT
        CatalogMatchScoring.score(frieren, item("Frieren", 2023, type = "Movie")) shouldBeLessThan
            CatalogMatchScoring.ACCEPT
    }

    @Test
    fun `season numbers must agree`() {
        CatalogMatchScoring.seasonNumber("Demon Slayer Season 2") shouldBe 2
        CatalogMatchScoring.seasonNumber("Attack on Titan 3rd Season") shouldBe 3
        CatalogMatchScoring.seasonNumber("Mob Psycho 100 II") shouldBe 2
        CatalogMatchScoring.seasonNumber("Frieren") shouldBe null
        CatalogMatchScoring.score(season2, item("Demon Slayer Season 2", 2021)) shouldBeGreaterThanOrEqual
            CatalogMatchScoring.ACCEPT
        CatalogMatchScoring.score(season2, item("Demon Slayer Season 3", 2021)) shouldBeLessThan
            CatalogMatchScoring.VERIFY_FLOOR
        CatalogMatchScoring.score(season2, item("Demon Slayer", 2021)) shouldBeLessThan CatalogMatchScoring.ACCEPT
    }

    @Test
    fun `MAL ids decide when both sides have one`() {
        CatalogMatchScoring.accept(frieren, 100, sourceMalId = 1) shouldBe false
        CatalogMatchScoring.accept(frieren, 70, sourceMalId = 52991) shouldBe true
        CatalogMatchScoring.accept(frieren, 70, sourceMalId = null) shouldBe false
        CatalogMatchScoring.accept(frieren, 95, sourceMalId = null) shouldBe true
    }

    private class FakeSource(
        override val id: Long,
        override val name: String,
        val results: Map<String, List<MediaItem>>,
        val malIds: Map<String, Long?>,
    ) : MatchableSource {
        val searched = mutableListOf<String>()
        override suspend fun search(query: String): List<MediaItem> {
            searched += query
            return results[query].orEmpty()
        }
        override suspend fun malId(url: String) = malIds[url]
    }

    @Test
    fun `prefers a verified match and rejects a MAL mismatch`() = runTest {
        val wrong = FakeSource(
            1,
            "A",
            mapOf("Sousou no Frieren" to listOf(item("Sousou no Frieren", 2023))),
            mapOf("/Sousou no Frieren" to 999L),
        )
        val unverified = FakeSource(
            2,
            "B",
            mapOf("Sousou no Frieren" to listOf(item("Sousou no Frieren", 2023))),
            emptyMap(),
        )
        val verified = FakeSource(
            3,
            "C",
            mapOf("Frieren: Beyond Journey's End" to listOf(item("Frieren - Beyond Journey's End", 2023))),
            mapOf("/Frieren - Beyond Journey's End" to 52991L),
        )
        val best = CatalogMatcher.findBest(frieren, listOf(wrong, unverified, verified))!!
        best.sourceId shouldBe 3
        best.verified shouldBe true
        // A strong hit on the first query stops the search on that source.
        unverified.searched shouldBe listOf("Sousou no Frieren")
        CatalogMatcher.findBest(frieren, listOf(wrong)) shouldBe null
        CatalogMatcher.findBest(frieren, listOf(wrong, unverified))!!.sourceId shouldBe 2
    }
}
