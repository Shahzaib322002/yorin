package eu.kanade.tachiyomi.ui.player

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class EpisodePanelTest {

    private fun ep(id: String, season: Int?, number: Double) = PlayerEpisode(id = id, number = number, season = season)

    private val show = listOf(
        ep("s0e1", 0, 1.0),
        ep("s2e2", 2, 2.0),
        ep("s1e1", 1, 1.0),
        ep("s2e1", 2, 1.0),
        ep("s1e2", 1, 2.0),
    )

    @Test
    fun `seasons are numbered in order with specials last`() {
        EpisodePanel.seasons(show) shouldBe listOf(
            EpisodePanel.Season(1, 2),
            EpisodePanel.Season(2, 2),
            EpisodePanel.Season(0, 1),
        )
    }

    @Test
    fun `no selector for one season or absolute numbering`() {
        EpisodePanel.seasons(listOf(ep("a", 1, 1.0), ep("b", 1, 2.0))) shouldBe emptyList()
        EpisodePanel.seasons(listOf(ep("a", null, 1.0), ep("b", null, 2.0))) shouldBe emptyList()
        EpisodePanel.openingSeason(show, "s1e1", emptyList()) shouldBe null
    }

    @Test
    fun `episodes without a season go last as other`() {
        val mixed = listOf(ep("a", 1, 1.0), ep("b", null, 7.0))
        EpisodePanel.seasons(mixed) shouldBe listOf(
            EpisodePanel.Season(1, 1),
            EpisodePanel.Season(EpisodePanel.NO_SEASON, 1),
        )
        EpisodePanel.episodes(mixed, EpisodePanel.NO_SEASON).map { it.id } shouldBe listOf("b")
    }

    @Test
    fun `opens on the playing episode's season, else the first`() {
        val seasons = EpisodePanel.seasons(show)
        EpisodePanel.openingSeason(show, "s2e1", seasons) shouldBe 2
        EpisodePanel.openingSeason(show, "s0e1", seasons) shouldBe 0
        EpisodePanel.openingSeason(show, "gone", seasons) shouldBe 1
    }

    @Test
    fun `a season lists its episodes by number, all seasons in season order`() {
        EpisodePanel.episodes(show, 2).map { it.id } shouldBe listOf("s2e1", "s2e2")
        EpisodePanel.episodes(show, null).map { it.id } shouldBe listOf("s1e1", "s1e2", "s2e1", "s2e2", "s0e1")
    }

    @Test
    fun `runtime is minutes, or minutes left when partly watched`() {
        val base = PlayerEpisode(id = "a", number = 1.0, durationMs = 24 * 60_000L)
        EpisodePanel.runtime(base) shouldBe EpisodePanel.Runtime(24, left = false)
        EpisodePanel.runtime(base.copy(positionMs = 12 * 60_000L)) shouldBe EpisodePanel.Runtime(12, left = true)
        EpisodePanel.progress(base.copy(positionMs = 12 * 60_000L)) shouldBe 0.5f
        EpisodePanel.runtime(base.copy(positionMs = 12 * 60_000L, seen = true)) shouldBe
            EpisodePanel.Runtime(24, left = false)
        EpisodePanel.runtime(base.copy(durationMs = 0)) shouldBe null
    }
}
