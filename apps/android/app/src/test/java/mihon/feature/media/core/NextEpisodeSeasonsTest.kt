package mihon.feature.media.core

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class NextEpisodeSeasonsTest {

    // Lost: 24 episodes in season 1, then season 2, with specials; listed the way sources often do, specials first.
    private val lost = buildList {
        add(EpisodeCandidate("s0e1", 1.0, season = 0))
        add(EpisodeCandidate("s0e2", 2.0, season = 0))
        (1..24).forEach { add(EpisodeCandidate("s1e$it", it.toDouble(), season = 1)) }
        (1..23).forEach { add(EpisodeCandidate("s2e$it", it.toDouble(), season = 2)) }
    }

    private fun next(id: String, episodes: List<EpisodeCandidate> = lost) =
        NextEpisodeRule.next(id, episodes, skipFiller = false)?.id

    @Test
    fun `next is the following episode of the same season`() {
        next("s1e1") shouldBe "s1e2"
        next("s1e23") shouldBe "s1e24"
        next("s2e1") shouldBe "s2e2"
    }

    @Test
    fun `after a season's last episode comes the next season's first`() {
        next("s1e24") shouldBe "s2e1"
        next("s2e23") shouldBe null
    }

    @Test
    fun `specials only follow specials`() {
        next("s0e1") shouldBe "s0e2"
        next("s0e2") shouldBe null
    }

    @Test
    fun `season order does not depend on list order`() {
        next("s1e24", lost.reversed()) shouldBe "s2e1"
        next("s1e1", lost.shuffled(kotlin.random.Random(7))) shouldBe "s1e2"
    }

    @Test
    fun `absolute numbering still goes by number`() {
        val anime = listOf(EpisodeCandidate("3", 3.0), EpisodeCandidate("1", 1.0), EpisodeCandidate("2", 2.0))
        next("1", anime) shouldBe "2"
        NextEpisodeRule.ordered("2", anime) { it }.map { it.id } shouldBe listOf("1", "2", "3")
    }
}
