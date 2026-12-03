package mihon.feature.media.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject

/** The parts of a Cinemeta `meta` the Movies & TV show page uses. */
data class CinemetaMeta(
    val imdbId: String,
    val cast: List<String>,
    val directors: List<String>,
    val writers: List<String>,
    val genres: List<String>,
    val imdbRating: Double?,
    val runtime: String?,
    val releaseInfo: String?,
    val country: String?,
    val awards: String?,
    val background: String?,
    /** Episode extras keyed by (season, episode). */
    val videos: Map<Pair<Int, Int>, EpisodeExtra>,
)

/** Cinemeta (Stremio's built-in catalogue): `/meta/{series|movie}/{imdbId}.json`. */
class CinemetaClient(private val http: MediaHttp) {

    suspend fun fetch(imdbId: String, movie: Boolean): CinemetaMeta? {
        val type = if (movie) "movie" else "series"
        val response = try {
            http.get("$BASE_URL/meta/$type/$imdbId.json", emptyMap())
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: Exception) {
            return null
        }
        if (response.status != 200) return null
        return parse(response.body)
    }

    companion object {
        const val BASE_URL = "https://v3-cinemeta.strem.io"

        fun parse(body: String): CinemetaMeta? {
            val meta = try {
                Json.parseToJsonElement(body).jsonObject["meta"] as? JsonObject
            } catch (_: IllegalArgumentException) {
                null
            } ?: return null
            val id = meta.text("imdb_id") ?: meta.text("id") ?: return null
            return CinemetaMeta(
                imdbId = id,
                cast = meta.strings("cast"),
                directors = meta.strings("director"),
                writers = meta.strings("writer"),
                genres = meta.strings("genres").ifEmpty { meta.strings("genre") },
                imdbRating = meta.text("imdbRating")?.toDoubleOrNull()?.takeIf { it > 0 },
                runtime = meta.text("runtime"),
                releaseInfo = meta.text("releaseInfo"),
                country = meta.text("country"),
                awards = meta.text("awards"),
                background = meta.text("background"),
                videos = (meta["videos"] as? JsonArray).orEmpty().mapNotNull { element ->
                    val video = element as? JsonObject ?: return@mapNotNull null
                    val season = (video["season"] as? JsonPrimitive)?.intOrNull ?: return@mapNotNull null
                    val episode = ((video["episode"] ?: video["number"]) as? JsonPrimitive)?.intOrNull
                        ?: return@mapNotNull null
                    (season to episode) to EpisodeExtra(
                        airDateMs = EpisodeExtras.parseDate(video.text("released") ?: video.text("firstAired")),
                        rating = (video["rating"] as? JsonPrimitive)?.let {
                            it.doubleOrNull
                                ?: it.contentOrNull?.toDoubleOrNull()
                        }
                            ?.takeIf { it > 0 },
                        title = video.text("name") ?: video.text("title"),
                        image = video.text("thumbnail"),
                    )
                }.toMap(),
            )
        }

        /** An IMDb id (`tt…`) a source gave in `imdbId`, `imdb_id` or as the item id. */
        fun imdbIdOf(raw: JsonObject, itemId: String?): String? {
            val candidates = listOf(raw.text("imdbId"), raw.text("imdb_id"), raw.text("imdb"), itemId)
            return candidates.firstOrNull { it != null && Regex("^tt\\d+$").matches(it) }
        }

        private fun JsonObject.text(key: String): String? =
            (this[key] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.contentOrNull?.takeIf { it.isNotBlank() }

        private fun JsonObject.strings(key: String): List<String> = when (val value = this[key]) {
            is JsonArray -> value.mapNotNull { (it as? JsonPrimitive)?.contentOrNull?.takeIf(String::isNotBlank) }
            is JsonPrimitive -> value.contentOrNull?.split(',')?.map { it.trim() }?.filter { it.isNotEmpty() }.orEmpty()
            else -> emptyList()
        }
    }
}
