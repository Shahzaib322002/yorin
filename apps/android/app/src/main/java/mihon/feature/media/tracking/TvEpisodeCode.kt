package mihon.feature.media.tracking

import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaTrack
import kotlin.math.floor

/**
 * How Movies & TV progress fits `media_track.last_episode_seen` / `total_episodes`, shared with the iOS app:
 *
 * - **TV:** `season × 1000 + episode` ("S2E5" is 2005), so "only forward" and "last episode → Completed" work on the
 *   same numbers as anime. `total_episodes` is the code of the final episode once the show has ended, else 0.
 * - **Movie:** one episode: 1 once watched, total 1.
 * - **Anime** (Simkl): the episode within the entry, as for AniList / MAL.
 */
object TvEpisodeCode {
    const val SEASON_FACTOR = 1000

    fun encode(season: Int, episode: Int): Int = season.coerceAtLeast(1) * SEASON_FACTOR + episode

    fun season(code: Int): Int = code / SEASON_FACTOR

    fun episode(code: Int): Int = code % SEASON_FACTOR

    /** "S1E5", or null for nothing watched. */
    fun label(code: Int): String? = if (code <= 0) null else "S${season(code)}E${episode(code)}"

    /** The chip and notice text of a progress value for an entry of [kind]. */
    fun progressLabel(kind: MediaKind, progress: Int): String? = when (kind) {
        MediaKind.TV -> label(progress)
        MediaKind.MOVIE -> null
        else -> progress.takeIf { it > 0 }?.toString()
    }

    /**
     * The tracker progress number of a stored episode: a season code for TV (season 0 and half episodes are
     * specials and never sent; an unknown season counts as season 1), 1 for a movie.
     */
    fun of(kind: MediaKind, number: Double, season: Double): Int? = when (kind) {
        MediaKind.MOVIE -> 1
        MediaKind.TV -> {
            if (number < 1 || number != floor(number) || season == 0.0) {
                null
            } else {
                encode(if (season < 1) 1 else season.toInt(), number.toInt())
            }
        }
        else -> null
    }
}

/** The Movies & TV additions to [TrackingRules]. */
object TvTrackingRules {

    /** Movies are watched once they cross the threshold; a rewatch of a completed movie adds a play instead. */
    fun isMovieRewatch(track: MediaTrack): Boolean =
        track.status == AnimeStatus.COMPLETED.value && track.lastEpisodeSeen >= 1

    /** A movie's track after it was watched: Completed, watched once, with the dates. */
    fun movieWatched(track: MediaTrack, now: Long): MediaTrack? {
        if (isMovieRewatch(track)) return null
        return track.copy(
            status = AnimeStatus.COMPLETED.value,
            lastEpisodeSeen = 1.0,
            totalEpisodes = 1,
            startDate = track.startDate.takeIf { it > 0 } ?: now,
            finishDate = now,
        )
    }

    /**
     * The episodes a history sync adds and removes when progress moves from [previous] to [target] (season codes),
     * given the aired episodes and which of them the tracker already has as watched.
     *
     * Forward: every aired episode up to [target] that isn't watched remotely yet. Backward (Undo, "−" in the sheet):
     * only the episodes after [target] up to [previous], so a forward sync never wipes plays made elsewhere.
     */
    fun historyDiff(aired: List<Int>, watched: Set<Int>, previous: Int?, target: Int): HistoryDiff {
        val add = aired.filter { it <= target && it !in watched }
        val remove = if (previous != null && previous > target) {
            aired.filter { it in (target + 1)..previous && it in watched }
        } else {
            emptyList()
        }
        return HistoryDiff(add.sorted(), remove.sorted())
    }

    data class HistoryDiff(val add: List<Int>, val remove: List<Int>) {
        val isEmpty: Boolean get() = add.isEmpty() && remove.isEmpty()
    }

    /** Groups season codes as season → episode numbers, the shape both Trakt and Simkl take. */
    fun bySeason(codes: List<Int>): Map<Int, List<Int>> =
        codes.groupBy(TvEpisodeCode::season).mapValues { (_, list) -> list.map(TvEpisodeCode::episode).sorted() }
            .toSortedMap()
}
