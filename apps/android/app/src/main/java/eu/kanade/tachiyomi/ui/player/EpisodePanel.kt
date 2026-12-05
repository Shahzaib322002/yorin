package eu.kanade.tachiyomi.ui.player

import kotlin.math.roundToInt

/**
 * The player's Episodes panel, like desktop's `episode-panel.ts`: one season at a time, picked with chips (a few
 * seasons) or a menu (many), opening on the playing episode's season. Specials last; episodes without a season (most
 * anime, absolute numbering) make no selector.
 */
object EpisodePanel {

    /** Seasons shown as chips up to this many; a menu beyond. */
    const val CHIP_LIMIT = 6

    /** Episodes without a season next to ones with one, listed last as "Other". */
    const val NO_SEASON = -1

    data class Season(val number: Int, val count: Int)

    /** The seasons to pick from, in order (1, 2, 3…, Specials, Other); empty when there is only one group. */
    fun seasons(episodes: List<PlayerEpisode>): List<Season> {
        val numbers = episodes.mapNotNull { it.season?.takeIf { s -> s >= 0 } }.distinct()
        val regular = numbers.filter { it > 0 }.sorted() + numbers.filter { it == 0 }
        val loose = episodes.any { it.season == null || it.season < 0 }
        val all = if (loose && regular.isNotEmpty()) regular + NO_SEASON else regular
        if (all.size < 2) return emptyList()
        return all.map { number -> Season(number, episodes.count { group(it) == number }) }
    }

    /** The season the panel opens on: the playing episode's, else the first. Null without a selector. */
    fun openingSeason(episodes: List<PlayerEpisode>, playingId: String?, seasons: List<Season>): Int? {
        if (seasons.isEmpty()) return null
        val playing = episodes.firstOrNull { it.id == playingId }?.let(::group)
        return seasons.firstOrNull { it.number == playing }?.number ?: seasons.first().number
    }

    /** That season's episodes in order (all of them, in season order, when [season] is null). */
    fun episodes(episodes: List<PlayerEpisode>, season: Int?): List<PlayerEpisode> {
        val list = if (season == null) episodes else episodes.filter { group(it) == season }
        return list.sortedWith(compareBy<PlayerEpisode> { rank(group(it)) }.thenBy { it.number })
    }

    /** A partly watched episode's progress (0–1); null when unstarted, finished or without a runtime. */
    fun progress(episode: PlayerEpisode): Float? {
        if (episode.seen || episode.positionMs <= 0 || episode.durationMs <= 0) return null
        return (episode.positionMs.toFloat() / episode.durationMs).coerceAtMost(1f)
    }

    /** Minutes of the episode, or minutes left when partly watched (then `left` is true); null without a runtime. */
    fun runtime(episode: PlayerEpisode): Runtime? {
        if (episode.durationMs <= 0) return null
        val left = progress(episode) != null
        val ms = if (left) episode.durationMs - episode.positionMs else episode.durationMs
        return Runtime(maxOf(1, (ms / 60_000.0).roundToInt()), left)
    }

    data class Runtime(val minutes: Int, val left: Boolean)

    private fun group(episode: PlayerEpisode): Int = episode.season?.takeIf { it >= 0 } ?: NO_SEASON

    private fun rank(season: Int): Int = when {
        season < 0 -> 1_000_001
        season == 0 -> 1_000_000
        else -> season
    }
}
