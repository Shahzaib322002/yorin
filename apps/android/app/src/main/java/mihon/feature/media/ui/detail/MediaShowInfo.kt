package mihon.feature.media.ui.detail

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.ui.player.OkHttpMediaHttp
import kotlinx.coroutines.CancellationException
import mihon.feature.media.core.AniListShow
import mihon.feature.media.core.AniListShowClient
import mihon.feature.media.core.CinemetaClient
import mihon.feature.media.core.CinemetaMeta
import mihon.feature.media.core.EpisodeExtra
import mihon.feature.media.core.EpisodeExtras
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.tracking.tv.TmdbDetails
import mihon.feature.media.tracking.tv.TvTrackers
import shiori.domain.media.model.MediaKind

/** Everything the show page knows beyond the source: AniList for anime, Cinemeta for Movies & TV. */
data class ShowInfo(
    val anilist: AniListShow? = null,
    val cinemeta: CinemetaMeta? = null,
    /** ani.zip's episode extras by entry episode number. */
    val episodeExtras: Map<Int, EpisodeExtra> = emptyMap(),
    /** Movies & TV: TMDB's tagline, certification, trailer, cast and recommendations (needs the build's token). */
    val tmdb: TmdbDetails? = null,
    /** TMDB episode ratings by (season, episode), for episodes Cinemeta has no rating for. */
    val tmdbEpisodeRatings: Map<Pair<Int, Int>, Double> = emptyMap(),
) {
    /** The series rating out of 10 and where it came from. */
    val rating: Pair<Double, String>?
        get() = anilist?.rating?.let { it to "AniList" } ?: cinemeta?.imdbRating?.let { it to "IMDb" }
}

/** Looks show info up once per title and app run; failures come back empty so the page simply shows less. */
@Inject
@SingleIn(AppScope::class)
class MediaShowInfo(network: NetworkHelper, private val tvTrackers: TvTrackers) {

    private val http: MediaHttp = OkHttpMediaHttp(network.client)
    private val anilist = AniListShowClient(http)
    private val cinemeta = CinemetaClient(http)
    private val cache = object : LinkedHashMap<String, ShowInfo>(32, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, ShowInfo>?) = size > 40
    }
    private val aniZipCache = object : LinkedHashMap<String, String>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, String>?) = size > 20
    }

    suspend fun anime(anilistId: Long?, malId: Long?, title: String?): ShowInfo {
        val key = "a:$anilistId:$malId:$title"
        synchronized(cache) { cache[key] }?.let { return it }
        val show = anilist.fetch(anilistId, malId, title)
        val extras = aniZip(show?.id ?: anilistId, show?.malId ?: malId)
        return ShowInfo(anilist = show, episodeExtras = extras).also { synchronized(cache) { cache[key] = it } }
    }

    suspend fun anime(anilistId: Long): ShowInfo = anime(anilistId, null, null)

    suspend fun tv(imdbId: String, movie: Boolean): ShowInfo {
        val key = "c:$imdbId:$movie"
        synchronized(cache) { cache[key] }?.let { return it }
        val meta = cinemeta.fetch(imdbId, movie)
        return ShowInfo(cinemeta = meta).also { if (meta != null) synchronized(cache) { cache[key] = it } }
    }

    /** [info] with TMDB's extras for a movie or show, found by [tmdbId] or else by [imdbId]; unchanged on failure. */
    suspend fun withTmdb(info: ShowInfo, kind: MediaKind, tmdbId: Long?, imdbId: String?): ShowInfo {
        val tmdb = tvTrackers.tmdb
        if (!tmdb.enabled || kind == MediaKind.ANIME) return info
        val key = "t:$kind:$tmdbId:$imdbId"
        synchronized(cache) { cache[key] }?.let {
            return info.copy(tmdb = it.tmdb, tmdbEpisodeRatings = it.tmdbEpisodeRatings)
        }
        return try {
            val id = tmdbId ?: imdbId?.let { tmdb.findByImdb(kind, it) } ?: return info
            val details = tmdb.details(kind, id) ?: return info
            val ratings = if (kind == MediaKind.TV && details.seasons.isNotEmpty()) {
                tmdb.episodeRatings(id, details.seasons)
            } else {
                emptyMap()
            }
            val found = ShowInfo(tmdb = details, tmdbEpisodeRatings = ratings)
            synchronized(cache) { cache[key] = found }
            info.copy(tmdb = details, tmdbEpisodeRatings = ratings)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            info
        }
    }

    /** Cinemeta's IMDb id for a title by its exact name and year ([CinemetaClient.searchImdb]). */
    suspend fun cinemetaImdb(titles: List<String>, year: Int?, movie: Boolean): String? =
        cinemeta.searchImdb(titles, year, movie)

    private suspend fun aniZip(anilistId: Long?, malId: Long?): Map<Int, EpisodeExtra> =
        aniZipJson(anilistId, malId)?.let(EpisodeExtras::fromAniZip).orEmpty()

    /** ani.zip's mappings for an entry (null when it has none or can't be reached), kept for the app run. */
    suspend fun aniZipJson(anilistId: Long?, malId: Long?): String? {
        val query = when {
            anilistId != null -> "anilist_id=$anilistId"
            malId != null -> "mal_id=$malId"
            else -> return null
        }
        synchronized(aniZipCache) { aniZipCache[query] }?.let { return it }
        return try {
            val response = http.get("https://api.ani.zip/mappings?$query", emptyMap())
            response.body.takeIf {
                response.status == 200
            }?.also { synchronized(aniZipCache) { aniZipCache[query] = it } }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            null
        }
    }
}
