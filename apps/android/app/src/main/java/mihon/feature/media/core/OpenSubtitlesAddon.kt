package mihon.feature.media.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject

/** The OpenSubtitles v3 Stremio add-on: subtitles by IMDb id (plus season and episode for series). */
class OpenSubtitlesAddon(private val http: MediaHttp) {
    /** Empty on any failure. */
    suspend fun subtitles(imdbId: String, season: Int? = null, episode: Int? = null): List<SubtitleRef> {
        val response = try {
            http.get(url(imdbId, season, episode), mapOf("Accept" to "application/json"))
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: Exception) {
            return emptyList()
        }
        if (response.status != 200) return emptyList()
        return parse(response.body)
    }

    companion object {
        const val BASE_URL = "https://opensubtitles-v3.strem.io"

        /** Series when both season and episode are given, otherwise movie. */
        fun url(imdbId: String, season: Int?, episode: Int?): String =
            if (season != null && episode != null) {
                "$BASE_URL/subtitles/series/$imdbId:$season:$episode.json"
            } else {
                "$BASE_URL/subtitles/movie/$imdbId.json"
            }

        /** Entries without a URL and repeated URLs are dropped. Labels are language names; repeats get " 2", " 3" …. */
        fun parse(body: String): List<SubtitleRef> {
            val root = try {
                Json.parseToJsonElement(body).jsonObject
            } catch (_: IllegalArgumentException) {
                return emptyList()
            }
            val items = root["subtitles"] as? JsonArray ?: return emptyList()
            val seenUrls = mutableSetOf<String>()
            val labelCounts = mutableMapOf<String, Int>()
            return items.mapNotNull { element ->
                val item = element as? JsonObject ?: return@mapNotNull null
                val url = (item["url"] as? JsonPrimitive)?.contentOrNull
                if (url.isNullOrEmpty() || !seenUrls.add(url)) return@mapNotNull null
                val lang = (item["lang"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotEmpty() }
                val name = MediaLanguage.displayName(lang)
                val count = (labelCounts[name] ?: 0) + 1
                labelCounts[name] = count
                SubtitleRef(url, if (count == 1) name else "$name $count", lang)
            }
        }
    }
}
