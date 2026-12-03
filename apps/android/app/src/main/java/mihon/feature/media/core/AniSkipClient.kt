package mihon.feature.media.core

import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonObject
import kotlin.math.roundToLong

/**
 * Opening/ending/recap times from AniSkip, cached in memory for seven days per (MAL id, episode).
 * Any failure (network, bad JSON) gives an empty list.
 */
class AniSkipClient(
    private val http: MediaHttp,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val mutex = Mutex()
    private val cache = mutableMapOf<String, Pair<Long, List<SkipSegment>>>()

    suspend fun skipTimes(malId: Int, episode: Int, durationMs: Long): List<SkipSegment> {
        val key = cacheKey(malId, episode)
        mutex.withLock { cache[key] }?.let { (savedAt, segments) ->
            if (now() - savedAt < CACHE_TTL_MS) return segments
        }
        val response = try {
            http.get(url(malId, episode, durationMs), mapOf("Accept" to "application/json"))
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: Exception) {
            return emptyList()
        }
        // AniSkip answers 404 with `found: false` for episodes it does not know; that is a real (empty) answer.
        if (response.status != 200 && response.status != 404) return emptyList()
        val segments = parse(response.body, durationMs)
        mutex.withLock { cache[key] = now() to segments }
        return segments
    }

    companion object {
        const val CACHE_TTL_MS = 7L * 24 * 60 * 60 * 1000

        /** [episode] is relative to the MAL entry (see [EpisodeMapping.trackerEpisode]). */
        fun url(malId: Int, episode: Int, durationMs: Long): String =
            "https://api.aniskip.com/v2/skip-times/$malId/$episode" +
                "?types=op&types=ed&types=mixed-op&types=mixed-ed&types=recap" +
                "&episodeLength=${maxOf(0L, durationMs) / 1000}"

        fun cacheKey(malId: Int, episode: Int): String = "aniskip:$malId:$episode"

        /**
         * Segments from an AniSkip body: nothing unless `found` is true; unknown types and broken intervals dropped;
         * seconds rounded to milliseconds; then [SkipLogic.sanitize].
         */
        fun parse(body: String, durationMs: Long): List<SkipSegment> {
            val root = try {
                Json.parseToJsonElement(body).jsonObject
            } catch (_: IllegalArgumentException) {
                return emptyList()
            }
            if ((root["found"] as? JsonPrimitive)?.booleanOrNull != true) return emptyList()
            val results = root["results"] as? JsonArray ?: return emptyList()
            val segments = results.mapNotNull { element ->
                val result = element as? JsonObject ?: return@mapNotNull null
                val type = (result["skipType"] as? JsonPrimitive)?.contentOrNull?.let(SkipLogic::classify)
                    ?: return@mapNotNull null
                val interval = result["interval"] as? JsonObject ?: return@mapNotNull null
                val start = (interval["startTime"] as? JsonPrimitive)?.doubleOrNull ?: return@mapNotNull null
                val end = (interval["endTime"] as? JsonPrimitive)?.doubleOrNull ?: return@mapNotNull null
                SkipSegment(type, (start * 1000).roundToLong(), (end * 1000).roundToLong())
            }
            return SkipLogic.sanitize(segments, durationMs)
        }
    }
}
