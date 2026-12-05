package mihon.feature.media.ui.search

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test
import shiori.domain.media.model.MediaKind

class SearchSectionsTest {

    @Test
    fun `results group by type in section order, without repeats or empty sections`() {
        val grouped = SearchSections.group(
            listOf(
                SearchSection.TV to listOf("breaking-bad", "better-call-saul"),
                SearchSection.MOVIES to listOf("el-camino"),
                SearchSection.ANIME to emptyList(),
                SearchSection.TV to listOf("breaking-bad", "the-wire"),
                SearchSection.LIBRARY to listOf("breaking-bad"),
            ),
        ) { it }
        grouped shouldBe listOf(
            SearchSection.LIBRARY to listOf("breaking-bad"),
            SearchSection.MOVIES to listOf("el-camino"),
            SearchSection.TV to listOf("breaking-bad", "better-call-saul", "the-wire"),
        )
    }

    @Test
    fun `types map to sections`() {
        SearchSections.ofStremioType("movie") shouldBe SearchSection.MOVIES
        SearchSections.ofStremioType("series") shouldBe SearchSection.TV
        SearchSections.ofStremioType("anime") shouldBe SearchSection.ANIME
        SearchSections.ofStremioType("channel") shouldBe null
        SearchSections.ofKind(MediaKind.MOVIE) shouldBe SearchSection.MOVIES
        SearchSections.ofKind(MediaKind.TV) shouldBe SearchSection.TV
        SearchSections.ofKind(MediaKind.ANIME) shouldBe SearchSection.ANIME
    }

    @Test
    fun `library matches every word, ignoring case and punctuation, exact titles first`() {
        SearchSections.matches("frieren", "Frieren: Beyond Journey's End") shouldBe true
        SearchSections.matches("journey frieren", "Frieren: Beyond Journey's End") shouldBe true
        SearchSections.matches("frieren 2", "Frieren: Beyond Journey's End") shouldBe false
        SearchSections.matches("  ", "Anything") shouldBe false
        SearchSections.rankLibrary("dune", listOf("The Dune Saga", "Dune Part Two", "Dune", "Arrival")) { it } shouldBe
            listOf("Dune", "Dune Part Two", "The Dune Saga")
    }

    @Test
    fun `history keeps the newest first, once per query whatever its case, at most twenty`() {
        var history = emptyList<String>()
        history = SearchHistory.add(history, "frieren")
        history = SearchHistory.add(history, "  Dune   part two ")
        history = SearchHistory.add(history, "FRIEREN")
        history shouldBe listOf("FRIEREN", "Dune part two")
        SearchHistory.add(history, "   ") shouldBe history
        SearchHistory.remove(history, "dune PART two") shouldBe listOf("FRIEREN")
        (1..30).fold(emptyList<String>()) { list, i -> SearchHistory.add(list, "q$i") }.let {
            it.size shouldBe SearchHistory.MAX
            it.first() shouldBe "q30"
        }
    }

    @Test
    fun `history survives its stored form`() {
        val history = listOf("one piece", "dune")
        SearchHistory.decode(SearchHistory.encode(history)) shouldBe history
        SearchHistory.decode("") shouldBe emptyList()
    }
}
