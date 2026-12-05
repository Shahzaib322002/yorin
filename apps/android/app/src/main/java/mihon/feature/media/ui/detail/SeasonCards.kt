package mihon.feature.media.ui.detail

/** A season of a show as the season row draws it: its poster (TMDB's, else the show's) and episode count. */
data class SeasonCard(val season: Double, val poster: String?, val episodes: Int) {
    val specials: Boolean get() = season == 0.0
}

/** The season row of a show page, Nuvio style: numbered seasons in order, then Specials (season 0). */
object SeasonCards {

    /** The distinct seasons of [seasons], specials last; an unknown season (below 0) is left out. */
    fun ordered(seasons: List<Double>): List<Double> =
        seasons.filter { it >= 0 }.distinct().sortedWith(compareBy({ it == 0.0 }, { it }))

    /** One card per season of [episodes], with [posters] by season number and [fallback] (the show's poster). */
    fun cards(episodes: List<EpisodeRow>, posters: Map<Int, String>, fallback: String?): List<SeasonCard> {
        val counts = episodes.groupingBy { it.season }.eachCount()
        return ordered(episodes.map { it.season }).map { season ->
            SeasonCard(season, posters[season.toInt()] ?: fallback, counts[season] ?: 0)
        }
    }
}
