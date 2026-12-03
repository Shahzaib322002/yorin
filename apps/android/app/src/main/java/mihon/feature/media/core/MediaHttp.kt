package mihon.feature.media.core

/** [headers] have lower-case names. */
class MediaHttpResponse(
    val status: Int,
    val body: String,
    val headers: Map<String, String> = emptyMap(),
)

/**
 * The HTTP calls MediaCore clients make, injectable so tests use stubs and the app can route through its own
 * client (proxy, user agent, rate limits).
 */
fun interface MediaHttp {
    suspend fun get(url: String, headers: Map<String, String>): MediaHttpResponse

    /** A JSON POST (AniList GraphQL). */
    suspend fun postJson(url: String, body: String, headers: Map<String, String>): MediaHttpResponse =
        throw UnsupportedOperationException("POST is not supported")
}
