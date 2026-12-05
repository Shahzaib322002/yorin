package mihon.feature.media.ui.detail

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class SeasonCardsTest {

    private fun episode(season: Double, number: Double) = EpisodeRow(
        url = "s$season-e$number",
        number = number,
        season = season,
        title = null,
        still = null,
        durationMs = 0,
        positionMs = 0,
        seen = false,
        filler = false,
        id = null,
    )

    @Test
    fun `seasons are in order with specials last and unknown left out`() {
        SeasonCards.ordered(listOf(2.0, 0.0, 1.0, 2.0, -1.0, 10.0)) shouldBe listOf(1.0, 2.0, 10.0, 0.0)
    }

    @Test
    fun `cards count episodes and fall back to the show poster`() {
        val episodes = listOf(episode(1.0, 1.0), episode(1.0, 2.0), episode(0.0, 1.0), episode(2.0, 1.0))
        SeasonCards.cards(episodes, mapOf(1 to "s1.jpg", 0 to "specials.jpg"), "show.jpg") shouldBe listOf(
            SeasonCard(1.0, "s1.jpg", 2),
            SeasonCard(2.0, "show.jpg", 1),
            SeasonCard(0.0, "specials.jpg", 1),
        )
    }
}
