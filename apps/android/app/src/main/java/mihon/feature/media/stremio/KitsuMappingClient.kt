package mihon.feature.media.stremio

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import mihon.feature.media.core.MediaHttp
import java.io.File
import java.security.MessageDigest

/**
 * Kitsu's mappings API (AniList/MAL id → Kitsu id) for anime add-on streams (`docs/stremio-anime.md`). Answers are
 * cached on disk for 30 days ("no mapping" for a day), keyed by SHA-256 of the URL, first line the save time; a failed
 * request falls back to a stale answer. One request at a time; a 429 or 5xx leaves Kitsu alone for 10 minutes.
 */
class KitsuMappingClient(
    private val http: MediaHttp,
    private val directory: File?,
    private val now: () -> Long = System::currentTimeMillis,
    private val timeoutMs: Long = 10_000,
) {
    private val mutex = Mutex()
    private var pausedUntil = 0L

    /** The Kitsu entry for an AniList id, else a MAL id; null when neither maps. */
    suspend fun entry(anilist: Long?, mal: Long?): AnimeStremio.KitsuEntry? {
        anilist?.let { lookUp(AnimeStremio.kitsuMappingUrl(AnimeStremio.Site.ANILIST, it)) }?.let { return it }
        return mal?.let { lookUp(AnimeStremio.kitsuMappingUrl(AnimeStremio.Site.MAL, it)) }
    }

    private suspend fun lookUp(url: String): AnimeStremio.KitsuEntry? = mutex.withLock {
        val file = directory?.let { File(it, sha256(url)) }
        val cached = file?.let { readCache(it) }
        if (cached != null) {
            val (savedAt, body) = cached
            val entry = AnimeStremio.parseKitsuMapping(body)
            val maxAge = if (entry == null) AnimeStremio.MISS_MAX_AGE_MS else AnimeStremio.MAPPING_MAX_AGE_MS
            if (now() - savedAt < maxAge) return entry
        }
        val stale = cached?.second?.let(AnimeStremio::parseKitsuMapping)
        if (now() < pausedUntil) return stale
        val response = try {
            withTimeoutOrNull(timeoutMs) { http.get(url, mapOf("Accept" to AnimeStremio.KITSU_ACCEPT)) }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            null
        } ?: return stale
        if (response.status == 429 || response.status >= 500) pausedUntil = now() + AnimeStremio.KITSU_PAUSE_MS
        if (response.status != 200) return stale
        file?.let { writeCache(it, response.body) }
        AnimeStremio.parseKitsuMapping(response.body)
    }

    private suspend fun readCache(file: File): Pair<Long, String>? = withContext(Dispatchers.IO) {
        runCatching {
            val text = file.takeIf { it.exists() }?.readText() ?: return@runCatching null
            val savedAt = text.substringBefore('\n').trim().toLongOrNull() ?: return@runCatching null
            savedAt to text.substringAfter('\n', "")
        }.getOrNull()
    }

    private suspend fun writeCache(file: File, body: String) = withContext(Dispatchers.IO) {
        runCatching {
            file.parentFile?.mkdirs()
            file.writeText("${now()}\n$body")
        }
    }

    private fun sha256(text: String): String =
        MessageDigest.getInstance("SHA-256").digest(text.toByteArray()).joinToString("") { "%02x".format(it) }
}
