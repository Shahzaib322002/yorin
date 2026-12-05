package mihon.feature.media.stremio

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import mihon.feature.media.core.CinemetaClient
import mihon.feature.media.core.CinemetaMeta
import mihon.feature.media.core.EpisodeExtra
import mihon.feature.media.runtime.MediaDetail
import mihon.feature.media.runtime.MediaEpisode
import mihon.feature.media.runtime.MediaItem
import mihon.feature.media.runtime.MediaSourceInfo
import java.time.Instant

/**
 * How Stremio titles become library entries. Every one has the synthetic Stremio source id and the url `type/id`;
 * series episodes have the url `type/videoId` (`series/tt0903747:1:1`), a movie has one episode `movie/videoId`.
 * Specials (season 0) are left out, as the show page has no place for them yet.
 */
object StremioLibrary {

    /** The source the show page and library see: types make it Movies & TV, not anime. */
    val sourceInfo = MediaSourceInfo(
        name = "Stremio",
        lang = "",
        baseUrl = "https://www.strem.io",
        logo = null,
        type = listOf("movie", "series"),
        version = null,
        raw = JsonObject(emptyMap()),
    )

    fun item(meta: StremioMeta): MediaItem = MediaItem(
        id = meta.id,
        title = meta.name,
        url = StremioRef(meta.type, meta.id).url,
        cover = meta.poster,
        englishTitle = null,
        type = if (meta.type == "movie") "movie" else meta.type,
        year = meta.year,
        genres = meta.genres,
        subCount = null,
        dubCount = null,
        raw = JsonObject(emptyMap()),
    )

    fun detail(meta: StremioMeta): MediaDetail = MediaDetail(
        item = item(meta),
        description = meta.description,
        status = meta.status,
        genres = meta.genres,
        studios = emptyList(),
        episodes = episodes(meta),
        malId = null,
        anilistId = null,
        tmdbId = (meta.raw["moviedb_id"] as? JsonPrimitive)?.content?.toLongOrNull(),
        tmdbIsTv = meta.type != "movie",
        raw = buildJsonObject {
            meta.background?.let { put("backdrop", it) }
            meta.imdbId?.let { put("imdbId", it) }
            meta.logo?.let { put("logo", it) }
            meta.trailers.firstOrNull()?.let { put("trailer", it) }
            meta.runtime?.let { put("runtime", it) }
        },
    )

    /** Series: every non-special video in (season, episode) order. Movies: one episode. */
    fun episodes(meta: StremioMeta): List<MediaEpisode> {
        if (meta.type == "movie" || meta.videos.isEmpty()) {
            val video = meta.videos.firstOrNull { it.id == meta.movieVideoId }
            return listOf(
                episode(
                    url = StremioRef(meta.type, meta.movieVideoId).url,
                    number = 1.0,
                    season = null,
                    title = meta.name,
                    thumbnail = video?.thumbnail ?: meta.background,
                    releasedMs = video?.releasedMs,
                    rating = null,
                ),
            )
        }
        return meta.videos
            .filter { (it.season ?: 1) > 0 }
            .sortedWith(compareBy({ it.season ?: 1 }, { it.episode ?: Int.MAX_VALUE }, { it.releasedMs ?: 0 }))
            .mapIndexed { index, video ->
                episode(
                    url = StremioRef(meta.type, video.id).url,
                    number = (video.episode ?: (index + 1)).toDouble(),
                    season = video.season ?: 1,
                    title = video.title,
                    thumbnail = video.thumbnail,
                    releasedMs = video.releasedMs,
                    rating = video.rating,
                )
            }
    }

    private fun episode(
        url: String,
        number: Double,
        season: Int?,
        title: String?,
        thumbnail: String?,
        releasedMs: Long?,
        rating: Double?,
    ): MediaEpisode {
        val raw = buildJsonObject {
            season?.let { put("season", it) }
            releasedMs?.let { put("releaseDate", Instant.ofEpochMilli(it).toString()) }
            rating?.let { put("rating", it) }
        }
        return MediaEpisode(id = url, number = number, title = title, url = url, thumbnail = thumbnail, raw = raw)
    }

    /** The show page's Cast and Details tabs read Cinemeta's shape; any meta add-on's meta fills it. */
    fun showMeta(meta: StremioMeta): CinemetaMeta = CinemetaMeta(
        imdbId = meta.imdbId ?: meta.id,
        cast = meta.cast,
        directors = meta.directors,
        writers = meta.writers,
        genres = meta.genres,
        imdbRating = meta.imdbRating,
        runtime = meta.runtime,
        releaseInfo = meta.releaseInfo,
        country = meta.country,
        awards = meta.awards,
        background = meta.background,
        logo = meta.logo ?: (meta.imdbId ?: meta.id).let(CinemetaClient::logoUrl),
        videos = meta.videos.mapNotNull { video ->
            val season = video.season ?: return@mapNotNull null
            val episode = video.episode ?: return@mapNotNull null
            (season to episode) to EpisodeExtra(
                airDateMs = video.releasedMs,
                rating = video.rating,
                title = video.title,
                image = video.thumbnail,
            )
        }.toMap(),
    )

    /** The external ids an entry gets: IMDb (subtitles, trackers) and the Stremio ref (backups). */
    fun externalIds(meta: StremioMeta): List<Pair<String, String>> = listOfNotNull(
        meta.imdbId?.let { "imdb" to it },
        "stremio:${meta.type}" to meta.id,
    )

    /** Share and "Open on web": the IMDb page when there is an IMDb id, else Stremio Web's page for the title. */
    fun webUrl(url: String, detailRaw: JsonObject?): String {
        val ref = StremioRef.parse(url)
        val imdb = (detailRaw?.get("imdbId") as? JsonPrimitive)?.content ?: ref?.id?.takeIf { IMDB.matches(it) }
        if (imdb != null) return "https://www.imdb.com/title/$imdb/"
        return "https://web.stremio.com/#/detail/${ref?.type.orEmpty()}/${ref?.id?.let(
            StremioRoutes::encode,
        ).orEmpty()}"
    }

    private val IMDB = Regex("^tt\\d+$")
}
