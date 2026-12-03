package mihon.feature.media.discover

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.runtime.MediaPrelude
import java.io.File
import java.io.IOException

/** AniList asked us to slow down; nothing cached could stand in. [retryAtMs] is when it accepts requests again. */
class AniListRateLimited(val retryAtMs: Long) : IOException("AniList rate limit")

/** Stored AniList answers: the body and when it was fetched. */
interface CatalogCache {
    fun get(key: String): Pair<Long, String>?
    fun put(key: String, fetchedAt: Long, body: String)
}

class MemoryCatalogCache : CatalogCache {
    private val map = mutableMapOf<String, Pair<Long, String>>()
    override fun get(key: String) = synchronized(map) { map[key] }
    override fun put(key: String, fetchedAt: Long, body: String) = synchronized(map) { map[key] = fetchedAt to body }
}

/** One file per request under [directory], with a memory layer in front; survives restarts. */
class FileCatalogCache(private val directory: File) : CatalogCache {
    private val memory = MemoryCatalogCache()

    override fun get(key: String): Pair<Long, String>? = memory.get(key) ?: run {
        val file = File(directory, "$key.json")
        if (!file.exists()) return null
        val text = runCatching { file.readText() }.getOrNull() ?: return null
        val at = text.substringBefore('\n').toLongOrNull() ?: return null
        (at to text.substringAfter('\n')).also { memory.put(key, it.first, it.second) }
    }

    override fun put(key: String, fetchedAt: Long, body: String) {
        memory.put(key, fetchedAt, body)
        runCatching {
            directory.mkdirs()
            File(directory, "$key.json").writeText("$fetchedAt\n$body")
        }
    }
}

/**
 * AniList's public GraphQL API for Discover and Schedule, without an account. Answers are cached for [ttlMs]
 * (6 h; the schedule for [scheduleTtlMs]). Requests go one at a time, [gapMs] apart. A 429 is honoured: its
 * `Retry-After` blocks further requests until then, and meanwhile a stale cached answer is served when there is one.
 */
class AniListCatalogClient(
    private val http: MediaHttp,
    private val cache: CatalogCache,
    private val now: () -> Long = System::currentTimeMillis,
    private val sleep: suspend (Long) -> Unit = { delay(it) },
    private val ttlMs: Long = 6 * 60 * 60_000L,
    private val scheduleTtlMs: Long = 30 * 60_000L,
    private val gapMs: Long = 350,
) {
    private val mutex = Mutex()
    private var nextAt = 0L

    @Volatile
    private var blockedUntil = 0L

    suspend fun browse(query: CatalogQuery, page: Int = 1, perPage: Int = 20): CatalogPage =
        AniListParser.page(post(AniListQueries.browse(query, page, perPage), ttlMs))

    suspend fun recommendations(id: Int): List<CatalogMedia> =
        AniListParser.recommendations(post(AniListQueries.recommendations(id), ttlMs))

    suspend fun media(id: Int): CatalogMedia? = AniListParser.single(post(AniListQueries.media(id), ttlMs))

    suspend fun search(text: String, adult: Boolean): List<CatalogMedia> =
        browse(CatalogQuery(sort = CatalogSort.SEARCH_MATCH, search = text, adult = adult), perPage = 10).items

    /** Every episode airing between [fromMs] and [toMs], in time order (at most [MAX_SCHEDULE_PAGES] pages). */
    suspend fun schedule(fromMs: Long, toMs: Long): List<AiringEntry> {
        val all = mutableListOf<AiringEntry>()
        var page = 1
        while (page <= MAX_SCHEDULE_PAGES) {
            val body = post(AniListQueries.schedule(fromMs / 1000 - 1, toMs / 1000, page), scheduleTtlMs)
            val (entries, more) = AniListParser.schedule(body)
            all += entries
            if (!more) break
            page++
        }
        return all.distinctBy { it.id }
    }

    private suspend fun post(body: String, ttl: Long): String {
        val key = MediaPrelude.sha256(body.toByteArray()).take(32)
        val cached = cache.get(key)
        if (cached != null && now() - cached.first < ttl) return cached.second
        if (now() < blockedUntil) return cached?.second ?: throw AniListRateLimited(blockedUntil)
        return try {
            fetch(body).also { cache.put(key, now(), it) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            cached?.second ?: throw e
        }
    }

    private suspend fun fetch(body: String): String = mutex.withLock {
        repeat(2) { attempt ->
            val wait = maxOf(nextAt, blockedUntil) - now()
            if (wait > 0) sleep(wait)
            nextAt = now() + gapMs
            val response = withContext(Dispatchers.IO) {
                http.postJson(AniListQueries.API_URL, body, mapOf("Accept" to "application/json"))
            }
            when {
                response.status == 200 -> return response.body
                response.status == 429 -> {
                    val seconds = response.headers["retry-after"]?.trim()?.toLongOrNull() ?: DEFAULT_RETRY_AFTER_S
                    blockedUntil = now() + seconds * 1000
                    // A short wait is worth sitting out once; a long one fails the row so it can show Retry.
                    if (attempt > 0 || seconds > MAX_INLINE_WAIT_S) throw AniListRateLimited(blockedUntil)
                }
                // AniList answers a search or recommendation lookup without a match with 404.
                response.status == 404 -> return "{\"data\":{}}"
                else -> throw IOException("AniList HTTP ${response.status}")
            }
        }
        throw AniListRateLimited(blockedUntil)
    }

    companion object {
        const val MAX_SCHEDULE_PAGES = 4
        private const val DEFAULT_RETRY_AFTER_S = 60L
        private const val MAX_INLINE_WAIT_S = 3L
    }
}
