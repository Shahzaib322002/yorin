package mihon.feature.suwayomi

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import mihon.feature.media.core.MediaHttp

/** One Suwayomi server. The password only travels in the `Authorization` header; `toString` never shows it. */
class SuwayomiClient(
    private val http: MediaHttp,
    val base: String,
    private val user: String,
    private val password: String,
) {
    /** The auth header for GraphQL, covers, icons and pages (empty without a user name). */
    fun headers(): Map<String, String> =
        SuwayomiRules.authHeader(user, password)?.let { mapOf("Authorization" to it) }.orEmpty()

    override fun toString(): String = "SuwayomiClient($base, user $user)"

    private suspend fun call(query: String, variables: JsonObject = JsonObject(emptyMap())): JsonObject {
        val body = buildJsonObject {
            put("query", query)
            put("variables", variables)
        }
        val response = try {
            withTimeout(TIMEOUT_MS) {
                http.postJson(
                    base + SuwayomiRules.GRAPHQL_PATH,
                    body.toString(),
                    headers() + ("Accept" to "application/json"),
                )
            }
        } catch (_: TimeoutCancellationException) {
            throw SuwayomiException.TimedOut()
        }
        // Answers (a server's whole extension list) can be large: parse them off the main thread.
        return withContext(Dispatchers.Default) { SuwayomiRules.data(response.status, response.body) }
    }

    suspend fun about(): SuwayomiAbout = SuwayomiRules.about(call(SuwayomiRules.ABOUT))

    suspend fun sources(): List<SuwayomiRemoteSource> = SuwayomiRules.sources(call(SuwayomiRules.SOURCES))

    suspend fun browse(source: String, type: SuwayomiBrowseType, page: Int, query: String? = null): SuwayomiMangaPage {
        val variables = buildJsonObject {
            put("source", source)
            put("type", type.name)
            put("page", page)
            if (query != null) put("query", query)
        }
        return SuwayomiRules.browse(base, call(SuwayomiRules.BROWSE, variables))
    }

    suspend fun manga(id: Int): SuwayomiManga =
        SuwayomiRules.mangaDetails(base, call(SuwayomiRules.MANGA, buildJsonObject { put("id", id) }))

    suspend fun chapters(mangaId: Int): List<SuwayomiChapter> =
        SuwayomiRules.chapters(call(SuwayomiRules.CHAPTERS, buildJsonObject { put("mangaId", mangaId) }))

    suspend fun pages(chapterId: Int): List<String> =
        SuwayomiRules.pages(base, call(SuwayomiRules.PAGES, buildJsonObject { put("chapterId", chapterId) }))

    suspend fun extensions(): List<SuwayomiExtension> = call(SuwayomiRules.EXTENSIONS).let {
        withContext(Dispatchers.Default) { SuwayomiRules.extensions(base, it) }
    }

    /** Re-reads the extension list from the server's repositories. */
    suspend fun fetchExtensions(): List<SuwayomiExtension> = call(SuwayomiRules.FETCH_EXTENSIONS).let {
        withContext(Dispatchers.Default) { SuwayomiRules.extensions(base, it) }
    }

    suspend fun updateExtension(
        pkgName: String,
        install: Boolean = false,
        update: Boolean = false,
        uninstall: Boolean = false,
    ) {
        val variables = buildJsonObject {
            put("id", pkgName)
            if (install) put("install", true)
            if (update) put("update", true)
            if (uninstall) put("uninstall", true)
        }
        call(SuwayomiRules.UPDATE_EXTENSION, variables)
    }

    companion object {
        // Installing an extension downloads and loads an APK on the server.
        const val TIMEOUT_MS = 60_000L
    }
}
