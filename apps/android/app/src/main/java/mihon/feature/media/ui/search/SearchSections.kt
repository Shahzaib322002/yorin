package mihon.feature.media.ui.search

import shiori.domain.media.model.MediaKind

/** The type sections search results are split into, Stremio style, in the order they show. */
enum class SearchSection { LIBRARY, MOVIES, TV, ANIME, MANGA }

/**
 * Splitting search results by type: library matches first, then Movies, TV shows, Anime and Manga, each without
 * repeats and in the order the providers answered.
 */
object SearchSections {

    /** A Stremio catalog's type as a section; null for types search doesn't list (channels, live TV). */
    fun ofStremioType(type: String): SearchSection? = when (type.lowercase()) {
        "movie" -> SearchSection.MOVIES
        "series" -> SearchSection.TV
        "anime" -> SearchSection.ANIME
        else -> null
    }

    fun ofKind(kind: MediaKind): SearchSection = when (kind) {
        MediaKind.MOVIE -> SearchSection.MOVIES
        MediaKind.TV -> SearchSection.TV
        else -> SearchSection.ANIME
    }

    /**
     * [results] (each with its section) grouped by section in [SearchSection] order, every item once per section
     * (by [key]), empty sections left out.
     */
    fun <T> group(results: List<Pair<SearchSection, List<T>>>, key: (T) -> String): List<Pair<SearchSection, List<T>>> {
        val bySection = LinkedHashMap<SearchSection, LinkedHashMap<String, T>>()
        results.forEach { (section, items) ->
            val seen = bySection.getOrPut(section) { LinkedHashMap() }
            items.forEach { item -> seen.putIfAbsent(key(item), item) }
        }
        return SearchSection.entries.mapNotNull { section ->
            bySection[section]?.values?.toList()?.takeIf { it.isNotEmpty() }?.let { section to it }
        }
    }

    /** Whether a library title matches [query]: every word of the query is in it (case and punctuation aside). */
    fun matches(query: String, title: String): Boolean {
        val words = normalize(query).split(' ').filter { it.isNotEmpty() }
        if (words.isEmpty()) return false
        val target = normalize(title)
        return words.all { it in target }
    }

    /** Library matches best first: exact title, then prefix, then the rest in [titles] order. */
    fun <T> rankLibrary(query: String, titles: List<T>, title: (T) -> String): List<T> =
        titles.filter { matches(query, title(it)) }
            .sortedByDescending { MediaSearchRanking.score(query, title(it)) }

    private fun normalize(text: String): String =
        text.lowercase().map { if (it.isLetterOrDigit()) it else ' ' }.joinToString("").replace(Regex(" +"), " ").trim()
}

/** Recent searches, newest first: at most [MAX], one entry per query whatever its case. */
object SearchHistory {
    const val MAX = 20

    fun add(history: List<String>, query: String): List<String> {
        val text = query.trim().replace(Regex("\\s+"), " ")
        if (text.isEmpty()) return history
        return (listOf(text) + history.filterNot { it.equals(text, ignoreCase = true) }).take(MAX)
    }

    fun remove(history: List<String>, query: String): List<String> =
        history.filterNot { it.equals(query, ignoreCase = true) }

    /** One query per line (queries never hold a line break). */
    fun encode(history: List<String>): String = history.joinToString("\n")

    fun decode(stored: String): List<String> = stored.split('\n').map { it.trim() }.filter { it.isNotEmpty() }
}
