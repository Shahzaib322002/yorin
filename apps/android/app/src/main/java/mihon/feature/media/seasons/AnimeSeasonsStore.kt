package mihon.feature.media.seasons

import android.content.Context
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.ui.player.OkHttpMediaHttp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import mihon.core.metro.AppCoroutineScope
import mihon.feature.media.core.AniListAiring
import mihon.feature.media.core.MediaHttp
import java.io.File

/** The AniList side: one batched request per round until the walk has every reachable entry. */
class AnimeSeasonsClient(private val http: MediaHttp) {

    /** The graph and whether the walk finished (false after a failed round). */
    suspend fun walk(anilistId: Long): Pair<AnimeFranchiseGraph, Boolean> {
        val graph = AnimeFranchiseGraph()
        repeat(AnimeFranchiseGraph.MAX_ROUNDS) {
            val ids = graph.frontier(anilistId)
            if (ids.isEmpty()) return graph to true
            val body = post(ids.take(50)) ?: return graph to false
            if (!graph.merge(body)) return graph to false
        }
        return graph to graph.frontier(anilistId).isEmpty()
    }

    private suspend fun post(ids: List<Long>): String? = try {
        val response = http.postJson(
            AniListAiring.API_URL,
            AnimeFranchiseGraph.body(ids),
            mapOf("Accept" to "application/json"),
        )
        response.body.takeIf { response.status == 200 }
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        null
    }
}

/**
 * A franchise's season row from AniList (docs/anime-seasons.md), cached on disk for a week under every member's
 * AniList id, so any season of a franchise opens with the row at once.
 */
@Inject
@SingleIn(AppScope::class)
class AnimeSeasonsStore(
    context: Context,
    network: NetworkHelper,
    @AppCoroutineScope private val scope: CoroutineScope,
) {
    @Serializable
    private data class Entry(val fetchedAt: Long, val lifetime: Long, val list: AnimeSeasonList)

    private val client = AnimeSeasonsClient(OkHttpMediaHttp(network.client))
    private val file = File(context.cacheDir, "anime-seasons.json")
    private val json = Json { ignoreUnknownKeys = true }
    private val serializer = ListSerializer(Entry.serializer())

    /** Every member's id to its franchise's entry; the file holds each franchise once. */
    private var entries: MutableMap<Long, Entry>? = null
    private val inFlight = mutableMapOf<Long, Deferred<AnimeSeasonList?>>()
    private val filling = Mutex()

    /** What this app run may still ask AniList for while filling the library's grouping. */
    private var fillBudget = FILL_LIMIT

    /** The cached row for [anilistId], fresh or not; null when never fetched. */
    suspend fun cached(anilistId: Long): AnimeSeasonList? = withContext(Dispatchers.IO) {
        synchronized(this@AnimeSeasonsStore) { loaded()[anilistId]?.list }
    }

    /** The row for [anilistId]: the cache while fresh, else the walk. Null when AniList fails and nothing is cached. */
    suspend fun seasons(anilistId: Long): AnimeSeasonList? {
        // Reads the file off the main thread first.
        cached(anilistId)
        val running = synchronized(this) {
            val entry = loaded()[anilistId]
            if (entry != null && System.currentTimeMillis() - entry.fetchedAt < entry.lifetime) return entry.list
            inFlight.getOrPut(anilistId) {
                scope.async {
                    try {
                        fetch(anilistId)
                    } finally {
                        synchronized(this@AnimeSeasonsStore) { inFlight.remove(anilistId) }
                    }
                }
            }
        }
        return running.await() ?: cached(anilistId)
    }

    private suspend fun fetch(anilistId: Long): AnimeSeasonList? {
        val (graph, complete) = client.walk(anilistId)
        if (graph.nodes[anilistId] == null) return null
        val list = AnimeSeasons.build(graph, anilistId)
        store(list, if (complete) LIFETIME_MS else PARTIAL_LIFETIME_MS)
        return list
    }

    /**
     * Looks up, one every [FILL_PAUSE_MS] and at most [FILL_LIMIT] per app run, the franchises of [anilistIds] not
     * cached yet; true when anything new was cached.
     */
    suspend fun fill(anilistIds: Collection<Long>): Boolean {
        if (!filling.tryLock()) return false
        try {
            var added = false
            for (id in anilistIds.toSortedSet()) {
                if (fillBudget <= 0) break
                if (cached(id) != null) continue
                fillBudget--
                if (seasons(id) != null) added = true
                delay(FILL_PAUSE_MS)
            }
            return added
        } finally {
            filling.unlock()
        }
    }

    private fun loaded(): MutableMap<Long, Entry> {
        entries?.let { return it }
        val decoded = runCatching { json.decodeFromString(serializer, file.readText()) }.getOrNull().orEmpty()
        val map = mutableMapOf<Long, Entry>()
        decoded.forEach { entry -> entry.list.memberIds.forEach { map[it] = entry } }
        return map.also { entries = it }
    }

    private suspend fun store(list: AnimeSeasonList, lifetime: Long) {
        val text = synchronized(this) {
            val all = loaded()
            val entry = Entry(System.currentTimeMillis(), lifetime, list)
            list.memberIds.forEach { all[it] = entry }
            val franchises = all.entries.groupBy { it.value.list.key ?: it.key }
            if (franchises.size > MAX_FRANCHISES) {
                franchises.values
                    .sortedBy { members -> members.first().value.fetchedAt }
                    .take(franchises.size - MAX_FRANCHISES)
                    .forEach { members -> members.map { it.key }.forEach(all::remove) }
            }
            json.encodeToString(serializer, all.values.distinct())
        }
        withContext(Dispatchers.IO) { runCatching { file.writeText(text) } }
    }

    companion object {
        const val LIFETIME_MS = 7 * 24 * 3_600_000L
        const val PARTIAL_LIFETIME_MS = 24 * 3_600_000L
        const val MAX_FRANCHISES = 300
        const val FILL_LIMIT = 30
        const val FILL_PAUSE_MS = 2_000L
    }
}
