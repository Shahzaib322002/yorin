package mihon.feature.media.tracking.tv

import eu.kanade.tachiyomi.network.HttpException
import eu.kanade.tachiyomi.network.await
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import shiori.domain.media.model.MediaKind

/** TMDB details, recommendations and IMDb ids, with the optional build-time read token (never logged). */
class TmdbClient(private val token: String, private val client: OkHttpClient) {

    val enabled: Boolean get() = token.isNotBlank()

    suspend fun recommendations(kind: MediaKind, tmdbId: Long): List<TvRec> =
        TmdbParser.recommendations(get("$API/${type(kind)}/$tmdbId/recommendations"), kind)

    /** The IMDb id of a TMDB entry, to open it through Cinemeta. */
    suspend fun imdbId(kind: MediaKind, tmdbId: Long): String? =
        TmdbParser.imdbId(get("$API/${type(kind)}/$tmdbId/external_ids"))

    /** The TMDB id behind an IMDb id. */
    suspend fun findByImdb(kind: MediaKind, imdbId: String): Long? =
        TmdbParser.found(get("$API/find/$imdbId?external_source=imdb_id"), kind)

    /** A title's page extras in one call: tagline, rating, certification, trailer, cast and recommendations. */
    suspend fun details(kind: MediaKind, tmdbId: Long): TmdbDetails? {
        val extras = if (kind == MediaKind.MOVIE) "release_dates" else "content_ratings"
        val body = get("$API/${type(kind)}/$tmdbId?append_to_response=$extras,videos,credits,recommendations")
        return TmdbParser.details(body, kind)
    }

    /** Episode ratings by (season, episode), 20 seasons per call as TMDB allows. */
    suspend fun episodeRatings(tvId: Long, seasons: List<Int>): Map<Pair<Int, Int>, Double> =
        seasons.chunked(20).flatMap { chunk ->
            val append = chunk.joinToString(",") { "season/$it" }
            TmdbParser.episodeRatings(get("$API/tv/$tvId?append_to_response=$append")).entries
        }.associate { it.key to it.value }

    private suspend fun get(url: String): String = withContext(Dispatchers.IO) {
        val request = Request.Builder().url(url).header("Authorization", "Bearer $token").get().build()
        client.newCall(request).await().use { response ->
            if (!response.isSuccessful) throw HttpException(response.code)
            response.body.string()
        }
    }

    companion object {
        const val API = "https://api.themoviedb.org/3"

        fun type(kind: MediaKind) = if (kind == MediaKind.MOVIE) "movie" else "tv"
    }
}

/** What a movie or show page takes from TMDB; every field is optional. */
data class TmdbDetails(
    val tmdbId: Long,
    val tagline: String?,
    /** `vote_average` out of 10, only with enough votes to mean something. */
    val rating: Double?,
    val runtimeMinutes: Int?,
    /** The US certification (`PG-13`, `TV-MA`). */
    val certification: String?,
    val networks: List<String>,
    val seasons: List<Int>,
    /** Season posters by season number, specials (0) included. */
    val seasonPosters: Map<Int, String> = emptyMap(),
    /** The YouTube key of the official trailer. */
    val trailerYoutube: String?,
    val cast: List<TmdbCast>,
    val recommendations: List<TvRec>,
)

data class TmdbCast(val id: Long, val name: String, val character: String?, val profile: String?)

object TmdbParser {
    private const val IMAGES = "https://image.tmdb.org/t/p/w342"
    private const val PROFILES = "https://image.tmdb.org/t/p/w185"

    /** Fewer votes than this and the average is noise. */
    private const val MIN_VOTES = 20

    fun found(body: String, kind: MediaKind): Long? {
        val root = parse(body) ?: return null
        val key = if (kind == MediaKind.MOVIE) "movie_results" else "tv_results"
        return ((root[key] as? JsonArray)?.firstOrNull() as? JsonObject)?.long("id")
    }

    fun details(body: String, kind: MediaKind): TmdbDetails? {
        val root = parse(body) ?: return null
        val id = root.long("id") ?: return null
        val votes = root.int("vote_count") ?: 0
        return TmdbDetails(
            tmdbId = id,
            tagline = root.text("tagline")?.takeIf { it.isNotBlank() },
            rating = root.double("vote_average")?.takeIf { it > 0 && votes >= MIN_VOTES },
            runtimeMinutes = root.int("runtime")?.takeIf { it > 0 }
                ?: (root["episode_run_time"] as? JsonArray)?.firstNotNullOfOrNull { (it as? JsonPrimitive)?.intOrNull }
                    ?.takeIf { it > 0 },
            certification = certification(root, kind),
            networks = root.objects("networks").mapNotNull { it.text("name") },
            seasons = root.objects("seasons").mapNotNull { it.int("season_number") }.filter { it > 0 },
            seasonPosters = root.objects("seasons").mapNotNull { season ->
                val number = season.int("season_number") ?: return@mapNotNull null
                season.text("poster_path")?.let { number to IMAGES + it }
            }.toMap(),
            trailerYoutube = trailer(root),
            cast = (root["credits"] as? JsonObject)?.objects("cast").orEmpty().take(30).mapNotNull { person ->
                TmdbCast(
                    id = person.long("id") ?: return@mapNotNull null,
                    name = person.text("name") ?: return@mapNotNull null,
                    character = person.text("character")?.takeIf { it.isNotBlank() },
                    profile = person.text("profile_path")?.let { PROFILES + it },
                )
            },
            recommendations = (root["recommendations"] as? JsonObject)?.let { recommendations(it.toString(), kind) }
                .orEmpty(),
        )
    }

    fun episodeRatings(body: String): Map<Pair<Int, Int>, Double> {
        val root = parse(body) ?: return emptyMap()
        return root.entries.filter { it.key.startsWith("season/") }.flatMap { (_, value) ->
            (value as? JsonObject)?.objects("episodes").orEmpty().mapNotNull { episode ->
                val season = episode.int("season_number") ?: return@mapNotNull null
                val number = episode.int("episode_number") ?: return@mapNotNull null
                val rating = episode.double("vote_average")?.takeIf { it > 0 } ?: return@mapNotNull null
                if ((episode.int("vote_count") ?: 0) < 1) return@mapNotNull null
                (season to number) to rating
            }
        }.toMap()
    }

    private fun certification(root: JsonObject, kind: MediaKind): String? {
        val key = if (kind == MediaKind.MOVIE) "release_dates" else "content_ratings"
        val countries = (root[key] as? JsonObject)?.objects("results").orEmpty()
        val us = countries.firstOrNull { it.text("iso_3166_1") == "US" } ?: return null
        return if (kind == MediaKind.MOVIE) {
            us.objects("release_dates").firstNotNullOfOrNull { it.text("certification")?.takeIf(String::isNotBlank) }
        } else {
            us.text("rating")?.takeIf { it.isNotBlank() }
        }
    }

    private fun trailer(root: JsonObject): String? {
        val videos = (root["videos"] as? JsonObject)?.objects("results").orEmpty()
            .filter { it.text("site") == "YouTube" && it.text("type") == "Trailer" }
        val official = videos.firstOrNull { (it["official"] as? JsonPrimitive)?.contentOrNull == "true" }
        return (official ?: videos.firstOrNull())?.text("key")
    }

    private fun parse(body: String) = runCatching { Json.parseToJsonElement(body) as? JsonObject }.getOrNull()

    private fun JsonObject.objects(key: String) = (this[key] as? JsonArray).orEmpty().filterIsInstance<JsonObject>()

    private fun JsonObject.long(key: String) = (this[key] as? JsonPrimitive)?.longOrNull

    private fun JsonObject.int(key: String) = (this[key] as? JsonPrimitive)?.intOrNull

    private fun JsonObject.double(key: String) = (this[key] as? JsonPrimitive)?.doubleOrNull

    fun recommendations(body: String, kind: MediaKind): List<TvRec> {
        val root = runCatching { Json.parseToJsonElement(body) as? JsonObject }.getOrNull() ?: return emptyList()
        return (root["results"] as? JsonArray).orEmpty().mapNotNull { element ->
            val row = element as? JsonObject ?: return@mapNotNull null
            val id = (row["id"] as? JsonPrimitive)?.longOrNull ?: return@mapNotNull null
            val title = row.text("title") ?: row.text("name") ?: return@mapNotNull null
            val date = row.text("release_date") ?: row.text("first_air_date")
            TvRec(
                kind = kind,
                title = title,
                year = date?.take(4)?.toIntOrNull(),
                imdbId = null,
                tmdbId = id,
                traktId = null,
                poster = row.text("poster_path")?.let { IMAGES + it },
            )
        }
    }

    fun imdbId(body: String): String? = runCatching { Json.parseToJsonElement(body) as? JsonObject }.getOrNull()
        ?.text("imdb_id")?.takeIf { it.startsWith("tt") }

    private fun JsonObject.text(key: String) = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull
}
