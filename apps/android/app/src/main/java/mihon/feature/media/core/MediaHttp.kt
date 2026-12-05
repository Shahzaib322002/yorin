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

    /** A `multipart/form-data` POST (TorBox's createtorrent). */
    suspend fun postForm(
        url: String,
        fields: List<Pair<String, String>>,
        headers: Map<String, String>,
    ): MediaHttpResponse =
        throw UnsupportedOperationException("POST forms are not supported")

    /** A DELETE (Jellyfin's "mark unwatched"). */
    suspend fun delete(url: String, headers: Map<String, String>): MediaHttpResponse =
        throw UnsupportedOperationException("DELETE is not supported")

    /** A WebDAV folder listing (shared folders); [headers] carry `Depth`. */
    suspend fun propfind(url: String, body: String, headers: Map<String, String>): MediaHttpResponse =
        throw UnsupportedOperationException("PROPFIND is not supported")
}
