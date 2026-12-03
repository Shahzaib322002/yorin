package mihon.feature.media.discover

import io.kotest.matchers.shouldBe
import mihon.feature.media.ui.library.MediaLibraryEntry
import org.junit.jupiter.api.Test
import shiori.domain.media.model.Media

class DiscoverLayoutTest {

    private val defaults = DiscoverLayout.defaultOrder

    @Test
    fun `an empty layout is the default order with source rows last`() {
        val available = defaults + DiscoverLayout.sourceRowId(7)
        DiscoverLayout.visible(emptyList(), emptySet(), available) shouldBe available
    }

    @Test
    fun `the stored order and hidden rows persist through encode and decode`() {
        val moved = DiscoverLayout.move(defaults, defaults.indexOf("top_rated"), 1)
        val restored = DiscoverLayout.decode(DiscoverLayout.encode(moved))
        restored shouldBe moved
        val visible = DiscoverLayout.visible(restored, setOf("genres", "featured"), defaults)
        visible.first() shouldBe "top_rated"
        visible.contains("genres") shouldBe false
        visible.size shouldBe defaults.size - 2
        DiscoverLayout.toggle(setOf("genres"), "genres") shouldBe emptySet()
    }

    @Test
    fun `new rows slot in by their default neighbours and removed sources drop out`() {
        val stored = listOf("trending", "popular", "featured", "source:1", "source:2")
        val available = defaults.filter { it != "season" } + "source:2" + "source:3"
        val ordered = DiscoverLayout.ordered(stored, available)
        ordered.filter { it in stored } shouldBe listOf("trending", "popular", "featured", "source:2")
        ordered.contains("source:1") shouldBe false
        ordered.last() shouldBe "source:3"
        // continue sits after featured, its default neighbour.
        ordered[ordered.indexOf("featured") + 1] shouldBe "continue"
        DiscoverLayout.sourceIdOf("source:3") shouldBe 3L
        DiscoverLayout.sourceIdOf("trending") shouldBe null
    }

    @Test
    fun `seeds are recent finished or high-scored titles with an AniList id`() {
        fun entry(id: Long, seen: Int, total: Int, last: Long) = MediaLibraryEntry(
            media = Media.create(1, "/$id", "T$id").copy(id = id),
            total = total,
            seen = seen,
            newEpisodes = 0,
            lastWatched = last,
            resume = null,
            started = seen > 0,
            categoryIds = emptyList(),
        )
        val entries = listOf(entry(1, 12, 12, 10), entry(2, 3, 12, 50), entry(3, 24, 24, 30), entry(4, 1, 1, 99))
        val seeds = DiscoverSeeds.pick(entries, mapOf(1L to 11, 2L to 22, 3L to 33), mapOf(2L to 9.0), limit = 2)
        seeds shouldBe listOf(DiscoverSeed(22, "T2"), DiscoverSeed(33, "T3"))
    }
}
