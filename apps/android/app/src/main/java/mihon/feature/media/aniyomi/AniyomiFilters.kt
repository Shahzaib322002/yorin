package mihon.feature.media.aniyomi

import eu.kanade.tachiyomi.animesource.model.AnimeFilter
import eu.kanade.tachiyomi.animesource.model.AnimeFilterList
import eu.kanade.tachiyomi.source.model.Filter
import eu.kanade.tachiyomi.source.model.FilterList

/**
 * Shows an Aniyomi source's filters in Mihon's manga filter sheet: each anime filter gets a manga
 * twin that copies its state, and [writeBack] copies edits made in the sheet back to the anime filters.
 */
object AniyomiFilters {

    fun toManga(filters: AnimeFilterList): FilterList = FilterList(filters.mapNotNull(::wrap))

    fun writeBack(filters: FilterList) {
        filters.forEach { (it as? Twin)?.writeBack() }
    }

    private fun wrap(filter: AnimeFilter<*>): Filter<*>? = when (filter) {
        is AnimeFilter.Header -> HeaderTwin(filter)
        is AnimeFilter.Separator -> SeparatorTwin(filter)
        is AnimeFilter.Select<*> -> SelectTwin(filter)
        is AnimeFilter.Text -> TextTwin(filter)
        is AnimeFilter.CheckBox -> CheckBoxTwin(filter)
        is AnimeFilter.TriState -> TriStateTwin(filter)
        is AnimeFilter.Group<*> -> GroupTwin(filter)
        is AnimeFilter.Sort -> SortTwin(filter)
    }

    private interface Twin {
        fun writeBack()
    }

    private class HeaderTwin(anime: AnimeFilter.Header) : Filter.Header(anime.name), Twin {
        override fun writeBack() = Unit
    }

    private class SeparatorTwin(anime: AnimeFilter.Separator) : Filter.Separator(anime.name), Twin {
        override fun writeBack() = Unit
    }

    @Suppress("UNCHECKED_CAST")
    private class SelectTwin(private val anime: AnimeFilter.Select<*>) :
        Filter.Select<Any?>(anime.name, anime.values as Array<Any?>, anime.state), Twin {
        override fun writeBack() {
            anime.state = state
        }
    }

    private class TextTwin(private val anime: AnimeFilter.Text) : Filter.Text(anime.name, anime.state), Twin {
        override fun writeBack() {
            anime.state = state
        }
    }

    private class CheckBoxTwin(private val anime: AnimeFilter.CheckBox) :
        Filter.CheckBox(anime.name, anime.state), Twin {
        override fun writeBack() {
            anime.state = state
        }
    }

    // Both models use 0 = ignore, 1 = include, 2 = exclude.
    private class TriStateTwin(private val anime: AnimeFilter.TriState) :
        Filter.TriState(anime.name, anime.state), Twin {
        override fun writeBack() {
            anime.state = state
        }
    }

    private class GroupTwin(anime: AnimeFilter.Group<*>) :
        Filter.Group<Filter<*>>(anime.name, anime.state.filterIsInstance<AnimeFilter<*>>().mapNotNull(::wrap)),
        Twin {
        override fun writeBack() {
            state.forEach { (it as? Twin)?.writeBack() }
        }
    }

    private class SortTwin(private val anime: AnimeFilter.Sort) :
        Filter.Sort(anime.name, anime.values, anime.state?.let { Selection(it.index, it.ascending) }),
        Twin {
        override fun writeBack() {
            anime.state = state?.let { AnimeFilter.Sort.Selection(it.index, it.ascending) }
        }
    }
}
