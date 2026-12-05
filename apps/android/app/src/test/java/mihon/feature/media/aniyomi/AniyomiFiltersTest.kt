package mihon.feature.media.aniyomi

import eu.kanade.tachiyomi.animesource.model.AnimeFilter
import eu.kanade.tachiyomi.animesource.model.AnimeFilterList
import eu.kanade.tachiyomi.source.model.Filter
import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class AniyomiFiltersTest {

    private class Genre(name: String) : AnimeFilter.TriState(name)
    private class Genres : AnimeFilter.Group<Genre>("Genres", listOf(Genre("Action"), Genre("Drama")))
    private class Type : AnimeFilter.Select<String>("Type", arrayOf("Any", "TV", "Movie"), 1)
    private class Year : AnimeFilter.Text("Year")
    private class Dubbed : AnimeFilter.CheckBox("Dubbed")
    private class Order : AnimeFilter.Sort("Order", arrayOf("Popular", "Newest"), Selection(0, false))

    @Test
    fun `copies state to the manga filters and edits back`() {
        val anime = AnimeFilterList(
            AnimeFilter.Header("Note"),
            AnimeFilter.Separator(),
            Type(),
            Year(),
            Dubbed(),
            Order(),
            Genres(),
        )
        val manga = AniyomiFilters.toManga(anime)

        manga.map { it.name } shouldBe listOf("Note", "", "Type", "Year", "Dubbed", "Order", "Genres")
        (manga[2] as Filter.Select<*>).state shouldBe 1
        (manga[2] as Filter.Select<*>).values.toList() shouldBe listOf("Any", "TV", "Movie")
        (manga[5] as Filter.Sort).state shouldBe Filter.Sort.Selection(0, false)

        (manga[2] as Filter.Select<*>).state = 2
        (manga[3] as Filter.Text).state = "2024"
        (manga[4] as Filter.CheckBox).state = true
        (manga[5] as Filter.Sort).state = Filter.Sort.Selection(1, true)
        ((manga[6] as Filter.Group<*>).state[1] as Filter.TriState).state = Filter.TriState.STATE_EXCLUDE
        AniyomiFilters.writeBack(manga)

        (anime[2] as Type).state shouldBe 2
        (anime[3] as Year).state shouldBe "2024"
        (anime[4] as Dubbed).state shouldBe true
        (anime[5] as Order).state shouldBe AnimeFilter.Sort.Selection(1, true)
        (anime[6] as Genres).state.map { it.state } shouldBe
            listOf(AnimeFilter.TriState.STATE_IGNORE, AnimeFilter.TriState.STATE_EXCLUDE)
    }
}
