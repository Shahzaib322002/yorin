package mihon.feature.media.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put

/** The next episode AniList expects for an entry. [airingAtMs] is epoch milliseconds. */
data class NextAiring(val anilistId: Int, val episode: Int, val airingAtMs: Long)

/** AniList's `nextAiringEpisode` for library titles, which feeds "Upcoming" in Updates. */
class AniListAiring(private val http: MediaHttp) {

    /** Empty on any failure; ids beyond the first [MAX_IDS] are ignored. */
    suspend fun nextAiring(ids: List<Int>): List<NextAiring> {
        if (ids.isEmpty()) return emptyList()
        val response = try {
            http.postJson(API_URL, body(ids.distinct().take(MAX_IDS)), mapOf("Accept" to "application/json"))
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: Exception) {
            return emptyList()
        }
        if (response.status != 200) return emptyList()
        return parse(response.body)
    }

    companion object {
        const val API_URL = "https://graphql.anilist.co/"
        const val MAX_IDS = 50

        private const val QUERY =
            "query (\$ids: [Int]) { Page(perPage: 50) { media(id_in: \$ids, type: ANIME) " +
                "{ id nextAiringEpisode { episode airingAt } } } }"

        fun body(ids: List<Int>): String = buildJsonObject {
            put("query", QUERY)
            put("variables", buildJsonObject { put("ids", buildJsonArray { ids.forEach { add(JsonPrimitive(it)) } }) })
        }.toString()

        fun parse(body: String): List<NextAiring> {
            val root = try {
                Json.parseToJsonElement(body).jsonObject
            } catch (_: IllegalArgumentException) {
                return emptyList()
            }
            val media = ((root["data"] as? JsonObject)?.get("Page") as? JsonObject)?.get("media") as? JsonArray
                ?: return emptyList()
            return media.mapNotNull { element ->
                val item = element as? JsonObject ?: return@mapNotNull null
                val id = (item["id"] as? JsonPrimitive)?.intOrNull ?: return@mapNotNull null
                val next = item["nextAiringEpisode"] as? JsonObject ?: return@mapNotNull null
                val episode = (next["episode"] as? JsonPrimitive)?.intOrNull ?: return@mapNotNull null
                val airingAt = (next["airingAt"] as? JsonPrimitive)?.longOrNull ?: return@mapNotNull null
                NextAiring(id, episode, airingAt * 1000)
            }
        }

        /**
         * "2d 4h", "4h 12m", "12m"; anything under a minute (or already past) is "<1m". Same wording as iOS.
         */
        fun countdown(millisLeft: Long): String {
            val minutes = millisLeft / 60_000
            if (minutes < 1) return "<1m"
            val days = minutes / (24 * 60)
            val hours = (minutes / 60) % 24
            val mins = minutes % 60
            return when {
                days > 0 -> "${days}d ${hours}h"
                hours > 0 -> "${hours}h ${mins}m"
                else -> "${mins}m"
            }
        }
    }
}
