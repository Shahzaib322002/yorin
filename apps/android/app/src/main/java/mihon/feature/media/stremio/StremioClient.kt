package mihon.feature.media.stremio

import kotlinx.coroutines.CancellationException
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.core.VideoFileHints
import mihon.feature.media.discover.CatalogCache
import java.io.IOException
import java.security.MessageDigest

/** An add-on answered with an HTTP error. */
class StremioHttpException(val status: Int, val url: String) : IOException("HTTP $status")

/**
 * Talks to add-ons. Catalogs are cached on disk for [catalogTtlMs] (6 h) and metas for [metaTtlMs] (24 h); a failed
 * request falls back to a stale cached answer. Streams and subtitles are always fetched fresh, as their URLs expire.
 * Cache keys are hashes, so configured URLs never land in file names.
 */
class StremioClient(
    private val http: MediaHttp,
    private val cache: CatalogCache,
    private val now: () -> Long = System::currentTimeMillis,
    private val catalogTtlMs: Long = 6 * HOUR,
    private val metaTtlMs: Long = 24 * HOUR,
) {

    suspend fun manifest(manifestUrl: String): StremioManifest = StremioManifest.parse(get(manifestUrl))

    suspend fun catalog(
        manifestUrl: String,
        catalog: StremioCatalog,
        extra: List<Pair<String, String>> = emptyList(),
    ): List<StremioMetaPreview> {
        val url = StremioRoutes.catalog(manifestUrl, catalog, extra)
        return StremioParser.catalog(cached(url, catalogTtlMs) ?: return emptyList())
    }

    suspend fun meta(manifestUrl: String, type: String, id: String): StremioMeta? {
        val url = StremioRoutes.meta(manifestUrl, type, id)
        return StremioParser.meta(cached(url, metaTtlMs) ?: return null)
    }

    suspend fun streams(manifestUrl: String, type: String, videoId: String): List<StremioStream> {
        val body = getOrNullOn404(StremioRoutes.stream(manifestUrl, type, videoId)) ?: return emptyList()
        return StremioParser.streams(body)
    }

    suspend fun subtitles(
        manifestUrl: String,
        type: String,
        videoId: String,
        hints: VideoFileHints? = null,
    ): List<StremioSubtitle> {
        val body = getOrNullOn404(StremioRoutes.subtitles(manifestUrl, type, videoId, hints)) ?: return emptyList()
        return StremioParser.subtitles(body)
    }

    /** Null for a 404 (the add-on has nothing for this id). */
    private suspend fun cached(url: String, ttl: Long): String? {
        val key = key(url)
        val hit = cache.get(key)
        if (hit != null && now() - hit.first < ttl) return hit.second
        return try {
            getOrNullOn404(url)?.also { cache.put(key, now(), it) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            hit?.second ?: throw e
        }
    }

    private suspend fun getOrNullOn404(url: String): String? = try {
        get(url)
    } catch (e: StremioHttpException) {
        if (e.status == 404) null else throw e
    }

    private suspend fun get(url: String): String {
        val response = http.get(url, mapOf("Accept" to "application/json"))
        if (response.status !in 200..299) throw StremioHttpException(response.status, url)
        return response.body
    }

    companion object {
        private const val HOUR = 60 * 60_000L

        fun key(url: String): String = "s-" + MessageDigest.getInstance("SHA-256").digest(url.toByteArray())
            .take(16).joinToString("") { "%02x".format(it) }
    }
}
