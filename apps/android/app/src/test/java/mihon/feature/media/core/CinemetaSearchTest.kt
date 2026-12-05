package mihon.feature.media.core

import io.kotest.matchers.nulls.shouldBeNull
import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class CinemetaSearchTest {

    private val body = """{"metas":[
        {"id":"tt0000001","name":"Overgeared Origins","releaseInfo":"2024-"},
        {"id":"tt0000002","name":"Overgeared","releaseInfo":"2019"},
        {"id":"tt0000003","imdb_id":"tt0000003","name":"overgeared","releaseInfo":"2024-"}
    ]}"""

    @Test
    fun `an anime's IMDb id comes only from the exact title in its year`() {
        CinemetaClient.imdbFromSearch(body, listOf("Overgeared"), 2024) shouldBe "tt0000003"
        CinemetaClient.imdbFromSearch(body, listOf("Overgeared"), 2023).shouldBeNull()
        CinemetaClient.imdbFromSearch("not json", listOf("Overgeared"), 2024).shouldBeNull()
    }
}
