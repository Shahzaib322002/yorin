package mihon.feature.media.tracking

import eu.kanade.tachiyomi.data.track.anime.AnimeTrackers
import shiori.domain.media.model.MediaKind

/**
 * Which trackers an entry may use, by kind: anime follows AniList, MyAnimeList and Kitsu; movies and TV follow Trakt
 * and Simkl. Every place that lists, binds, syncs or badges media trackers goes through here, so a movie never
 * shows AniList and an anime never shows Simkl.
 */
object TrackerScope {
    private val ANIME = listOf(AnimeTrackers.ANILIST, AnimeTrackers.MAL, AnimeTrackers.KITSU)
    private val MOVIES_TV = listOf(AnimeTrackers.TRAKT, AnimeTrackers.SIMKL)

    /** The trackers for [kind], in the order the page lists them. */
    fun trackerIds(kind: MediaKind): List<Long> = when (kind) {
        MediaKind.TV, MediaKind.MOVIE -> MOVIES_TV
        MediaKind.ANIME, MediaKind.OTHER -> ANIME
    }

    fun allows(trackerId: Long, kind: MediaKind): Boolean = trackerId in trackerIds(kind)

    /** The trackers' names for [kind], for "Tracks with …" and log-in hints. */
    fun names(kind: MediaKind): List<String> = trackerIds(kind).map {
        when (it) {
            AnimeTrackers.ANILIST -> "AniList"
            AnimeTrackers.MAL -> "MyAnimeList"
            AnimeTrackers.KITSU -> "Kitsu"
            AnimeTrackers.TRAKT -> "Trakt"
            else -> "Simkl"
        }
    }
}
