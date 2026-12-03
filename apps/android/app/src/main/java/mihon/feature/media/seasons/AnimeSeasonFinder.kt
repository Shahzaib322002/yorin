package mihon.feature.media.seasons

import android.content.Context
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import mihon.feature.media.anilist.AniListAnimeProvider
import mihon.feature.media.runtime.MediaItem
import mihon.feature.media.runtime.MediaSourceManager
import mihon.feature.tracklibrary.TitleMatcher
import shiori.domain.media.model.MediaSources
import java.io.File
import kotlin.math.abs

/** Which entry on a source is which season: remembered per (source, AniList id), misses for a day. */
@Inject
@SingleIn(AppScope::class)
class AnimeSeasonSourceMap(context: Context) {

    @Serializable
    data class Hit(val url: String, val title: String, val cover: String? = null)

    @Serializable
    private data class Stored(val hits: Map<String, Hit> = emptyMap(), val misses: Map<String, Long> = emptyMap())

    private val file = File(context.filesDir, "anime-season-sources.json")
    private val json = Json { ignoreUnknownKeys = true }
    private var stored: Stored? = null

    private fun key(sourceId: Long, anilistId: Long) = "$sourceId|$anilistId"

    private fun load(): Stored = stored
        ?: (runCatching { json.decodeFromString(Stored.serializer(), file.readText()) }.getOrNull() ?: Stored())
            .also { stored = it }

    private suspend fun update(change: (Stored) -> Stored?) {
        val text = synchronized(this) {
            val next = change(load()) ?: return
            stored = next
            json.encodeToString(Stored.serializer(), next)
        }
        withContext(Dispatchers.IO) { runCatching { file.writeText(text) } }
    }

    suspend fun hit(sourceId: Long, anilistId: Long): Hit? = withContext(Dispatchers.IO) {
        synchronized(this@AnimeSeasonSourceMap) { load().hits[key(sourceId, anilistId)] }
    }

    suspend fun missedRecently(sourceId: Long, anilistId: Long): Boolean = withContext(Dispatchers.IO) {
        val at = synchronized(this@AnimeSeasonSourceMap) { load().misses[key(sourceId, anilistId)] }
        at != null && System.currentTimeMillis() - at < MISS_LIFETIME_MS
    }

    suspend fun remember(sourceId: Long, anilistId: Long, hit: Hit) = update { value ->
        val key = key(sourceId, anilistId)
        if (value.hits[key] == hit && key !in value.misses) return@update null
        val hits = if (value.hits.size >= MAX_HITS) emptyMap() else value.hits
        Stored(hits + (key to hit), value.misses - key)
    }

    suspend fun rememberMiss(sourceId: Long, anilistId: Long) = update { value ->
        val now = System.currentTimeMillis()
        val misses = value.misses.filterValues { now - it < MISS_LIFETIME_MS }
        value.copy(misses = misses + (key(sourceId, anilistId) to now))
    }

    companion object {
        const val MISS_LIFETIME_MS = 24 * 3_600_000L
        private const val MAX_HITS = 2000
    }
}

/** Finds a season of the franchise on one source by its titles, strictly (docs/anime-seasons.md, section 3). */
@Inject
@SingleIn(AppScope::class)
class AnimeSeasonFinder(private val manager: MediaSourceManager, private val map: AnimeSeasonSourceMap) {

    /** The remembered entry, else a search; null when the source doesn't have the season. */
    suspend fun find(season: AnimeSeason, list: AnimeSeasonList, sourceId: Long): AnimeSeasonSourceMap.Hit? {
        // An AniList-backed page has every season: the season's own AniList page.
        if (sourceId == MediaSources.ANILIST_ID) {
            return AnimeSeasonSourceMap.Hit(AniListAnimeProvider.url(season.id), season.title, season.cover)
        }
        map.hit(sourceId, season.id)?.let { return it }
        if (map.missedRecently(sourceId, season.id)) return null
        manager.start()
        val host = manager.source(sourceId) ?: return null
        for (query in season.searchTitles.take(MAX_QUERIES)) {
            val items = withTimeoutOrNull(SEARCH_TIMEOUT_MS) {
                try {
                    host.search(query)
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    null
                }
            }.orEmpty()
            val match = best(season, list.all, items.take(20)) ?: continue
            return AnimeSeasonSourceMap.Hit(match.url, match.title, match.cover)
                .also { map.remember(sourceId, season.id, it) }
        }
        map.rememberMiss(sourceId, season.id)
        return null
    }

    companion object {
        private const val SEARCH_TIMEOUT_MS = 12_000L

        /** Romaji, English and the first two synonyms, at most. */
        private const val MAX_QUERIES = 4

        /** How well a source title matches a season: the best of its titles against the candidate's, 0-100. */
        fun score(season: AnimeSeason, item: MediaItem): Int =
            TitleMatcher.score(season.searchTitles, listOfNotNull(item.title, item.englishTitle))

        /**
         * The strong match for [season] among [candidates]: strong, the year within one when both are known, and not
         * a better fit for another season of the franchise. The highest score wins, then the earlier result.
         */
        fun best(season: AnimeSeason, siblings: List<AnimeSeason>, candidates: List<MediaItem>): MediaItem? {
            var best: Pair<MediaItem, Int>? = null
            for (item in candidates) {
                val wanted = season.year
                val year = item.year
                if (wanted != null && year != null && abs(year - wanted) > 1) continue
                val score = score(season, item)
                if (!TitleMatcher.isStrong(score)) continue
                val other = siblings.filter { it.id != season.id }.maxOfOrNull { score(it, item) } ?: 0
                if (other > score) continue
                if (score > (best?.second ?: -1)) best = item to score
            }
            return best?.first
        }
    }
}
