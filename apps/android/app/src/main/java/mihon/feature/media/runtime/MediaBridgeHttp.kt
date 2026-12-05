package mihon.feature.media.runtime

import eu.kanade.tachiyomi.network.await
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.Serializable
import okhttp3.Headers
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.IOException
import java.io.InterruptedIOException
import java.util.Base64
import java.util.Locale
import java.util.concurrent.TimeUnit

/** A request the prelude hands to `__mediaHost.http` (docs/MEDIA-HOST.md). */
@Serializable
internal data class MediaBridgeRequest(
    val url: String,
    val method: String = "GET",
    val headers: Map<String, String> = emptyMap(),
    val body: String? = null,
    val timeoutMs: Long = MediaBridgeHttp.DEFAULT_TIMEOUT_MS,
    val followRedirects: Boolean = true,
    val responseType: String = "text",
    val sourceId: String = "",
)

/** The reply: every status is a response; `headers` are lower case without `set-cookie`, which is in [setCookie]. */
@Serializable
internal data class MediaBridgeResponse(
    val status: Int,
    val statusText: String,
    val url: String,
    val headers: Map<String, String>,
    val setCookie: List<String>,
    val body: String,
)

/**
 * The HTTP half of the bridge. Requests go through the app's client (its cookie jar, cache, DNS-over-HTTPS and default
 * User-Agent), with redirects followed here so [MediaNetworkGuard] sees every hop, a per-call timeout covering the
 * whole exchange, and a body cap. Cloudflare pages come back as ordinary responses: the prelude recognises them, and
 * the host never solves them.
 */
internal class MediaBridgeHttp(
    base: OkHttpClient,
    private val maxBodyBytes: Long = MAX_BODY_BYTES,
) {
    private val guarded: OkHttpClient = base.newBuilder()
        .followRedirects(false)
        .followSslRedirects(false)
        .dns(MediaNetworkGuard.dns(base.dns))
        .build()

    /** [extraHeaders] are set on every hop, for example the WebView's User-Agent after a passed challenge. */
    suspend fun send(
        request: MediaBridgeRequest,
        extraHeaders: (HttpUrl) -> Map<String, String> = { emptyMap() },
    ): MediaBridgeResponse {
        val timeout = request.timeoutMs.coerceIn(1, MAX_TIMEOUT_MS)
        val client = guarded.newBuilder().callTimeout(timeout, TimeUnit.MILLISECONDS).build()
        return try {
            withTimeout(timeout) { withContext(Dispatchers.IO) { follow(client, request, extraHeaders) } }
        } catch (e: TimeoutCancellationException) {
            throw IOException("timeout after $timeout ms")
        } catch (e: InterruptedIOException) {
            throw IOException("timeout after $timeout ms")
        }
    }

    private suspend fun follow(
        client: OkHttpClient,
        request: MediaBridgeRequest,
        extraHeaders: (HttpUrl) -> Map<String, String>,
    ): MediaBridgeResponse {
        var url = request.url.toHttpUrlOrNull() ?: throw IOException("invalid URL ${request.url}")
        var method = request.method.uppercase(Locale.ROOT)
        var body = request.body
        var headers = request.headers
        for (hop in 0..MAX_REDIRECTS) {
            MediaNetworkGuard.check(url)
            val response = client.newCall(build(url, method, headers + extraHeaders(url), body)).await()
            val next = if (request.followRedirects && response.isRedirect) {
                response.header("Location")?.let(url::resolve)
            } else {
                null
            }
            if (next == null) return response.use { read(it, request.responseType) }
            response.close()
            if (response.code == 303 || ((response.code == 301 || response.code == 302) && method == "POST")) {
                method = "GET"
                body = null
                headers = headers.filterKeys { !it.equals("Content-Type", ignoreCase = true) }
            }
            if (next.host != url.host) headers = headers.filterKeys { !it.equals("Authorization", ignoreCase = true) }
            url = next
        }
        throw IOException("too many redirects")
    }

    private fun build(url: HttpUrl, method: String, headers: Map<String, String>, body: String?): Request {
        val builder = Headers.Builder()
        headers.forEach { (name, value) ->
            // OkHttp decodes gzip only when it asked for it itself: a script's own Accept-Encoding would leave the
            // body compressed (providers then read `json()` as null).
            if (name.equals("Accept-Encoding", ignoreCase = true)) return@forEach
            builder.removeAll(name)
            builder.addUnsafeNonAscii(name, value)
        }
        val built = builder.build()
        val requestBody: RequestBody? = when {
            method == "GET" || method == "HEAD" -> null
            body != null -> body.toRequestBody(built["Content-Type"]?.toMediaTypeOrNull())
            method in METHODS_WITH_BODY -> ByteArray(0).toRequestBody(null)
            else -> null
        }
        return Request.Builder().url(url).headers(built).method(method, requestBody).build()
    }

    private fun read(response: Response, responseType: String): MediaBridgeResponse {
        val responseBody = response.body
        if (responseBody.contentLength() > maxBodyBytes) throw IOException("response too large")
        val source = responseBody.source()
        if (source.request(maxBodyBytes + 1)) throw IOException("response too large")
        val bytes = source.buffer.readByteArray()
        val text = if (responseType == "base64") {
            Base64.getEncoder().encodeToString(bytes)
        } else {
            String(bytes, responseBody.contentType()?.charset() ?: Charsets.UTF_8)
        }
        val headers = linkedMapOf<String, String>()
        response.headers.names().forEach { name ->
            val lower = name.lowercase(Locale.ROOT)
            if (lower != "set-cookie") headers[lower] = response.headers.values(name).joinToString(", ")
        }
        return MediaBridgeResponse(
            status = response.code,
            statusText = response.message,
            url = response.request.url.toString(),
            headers = headers,
            setCookie = response.headers.values("Set-Cookie"),
            body = text,
        )
    }

    companion object {
        const val DEFAULT_TIMEOUT_MS = 20_000L
        const val MAX_TIMEOUT_MS = 60_000L
        const val MAX_BODY_BYTES = 20L * 1024 * 1024
        private const val MAX_REDIRECTS = 20
        private val METHODS_WITH_BODY = setOf("POST", "PUT", "PATCH", "DELETE")
    }
}
