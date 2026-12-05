package mihon.feature.suwayomi

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import java.io.IOException
import java.security.MessageDigest
import java.util.Base64

/** Why a Suwayomi call failed, in words the screens show as they are. */
sealed class SuwayomiException(message: String) : IOException(message) {
    class Unauthorized : SuwayomiException("Wrong username or password")
    class NotASuwayomiServer : SuwayomiException("No Suwayomi server at this address")
    class InvalidAddress : SuwayomiException("That doesn't look like a server address")
    class Http(status: Int) : SuwayomiException("The server answered HTTP $status")
    class TimedOut : SuwayomiException("The server didn't answer in time")
    class GraphQl(message: String) : SuwayomiException(message)
    class Removed :
        SuwayomiException("This Suwayomi server was removed. Add it again in Sources › Your servers & folders.")
}

/** A source installed on the server, as stored with the server record. [id] is the server's id (a `LongString`). */
@Serializable
data class SuwayomiRemoteSource(
    val id: String,
    val name: String,
    val lang: String,
    val displayName: String,
    val iconUrl: String? = null,
    val isNsfw: Boolean = false,
    val supportsLatest: Boolean = false,
)

data class SuwayomiAbout(val name: String, val version: String)

/** A manga as Yorin keeps it: [url] is the server's manga id as text; [thumbnailUrl] is absolute. */
data class SuwayomiManga(
    val url: String,
    val title: String,
    val thumbnailUrl: String?,
    val author: String?,
    val artist: String?,
    val description: String?,
    val genre: String?,
    val status: Int,
    val initialized: Boolean,
)

data class SuwayomiMangaPage(val mangas: List<SuwayomiManga>, val hasNextPage: Boolean)

/** A chapter: [url] is the server's chapter id as text. */
data class SuwayomiChapter(
    val url: String,
    val name: String,
    val chapterNumber: Float,
    val scanlator: String?,
    val dateUpload: Long,
    val sourceOrder: Int,
)

data class SuwayomiExtension(
    val pkgName: String,
    val name: String,
    val lang: String,
    val versionName: String,
    val iconUrl: String?,
    val isInstalled: Boolean,
    val hasUpdate: Boolean,
    val isObsolete: Boolean,
    val isNsfw: Boolean,
)

enum class SuwayomiBrowseType { POPULAR, LATEST, SEARCH }

/**
 * Suwayomi-Server (`docs/SUWAYOMI.md`): addresses, ids, auth and the GraphQL documents and answers. Every rule is
 * checked against `contracts/fixtures/suwayomi/expected.json`, the answer key iOS and desktop use too.
 *
 * The documents follow Suwayomi-Server's schema under `server/src/main/kotlin/suwayomi/tachidesk/graphql/`:
 * `queries/InfoQuery.kt` (aboutServer), `queries/SourceQuery.kt` (sources), `mutations/SourceMutation.kt`
 * (fetchSourceManga), `mutations/MangaMutation.kt` (fetchManga), `mutations/ChapterMutation.kt` (fetchChapters,
 * fetchChapterPages), `queries/ExtensionQuery.kt` and `mutations/ExtensionMutation.kt` (extensions, fetchExtensions,
 * updateExtension), `types/MangaType.kt`, `types/ChapterType.kt`, `types/SourceType.kt`, `types/ExtensionType.kt`.
 * Every Kotlin `Long` there is the `LongString` scalar, a JSON string in answers and in variables.
 */
object SuwayomiRules {
    const val GRAPHQL_PATH = "/api/graphql"
    private const val LOCAL_SOURCE_ID = "0"
    private const val DEFAULT_PORT = "4567"

    private const val MANGA_FIELDS =
        "id title thumbnailUrl author artist description genre status url realUrl initialized"
    private const val EXTENSION_FIELDS =
        "pkgName name lang versionName iconUrl isInstalled hasUpdate isObsolete isNsfw"

    const val ABOUT = "query { aboutServer { name version buildType } }"
    const val SOURCES = "query { sources { nodes { id name lang displayName iconUrl isNsfw supportsLatest } } }"
    const val BROWSE =
        "mutation(\$source: LongString!, \$type: FetchSourceMangaType!, \$page: Int!, \$query: String) " +
            "{ fetchSourceManga(input: {source: \$source, type: \$type, page: \$page, query: \$query}) " +
            "{ hasNextPage mangas { $MANGA_FIELDS } } }"
    const val MANGA = "mutation(\$id: Int!) { fetchManga(input: {id: \$id}) { manga { $MANGA_FIELDS } } }"
    const val CHAPTERS =
        "mutation(\$mangaId: Int!) { fetchChapters(input: {mangaId: \$mangaId}) " +
            "{ chapters { id name chapterNumber scanlator uploadDate sourceOrder } } }"
    const val PAGES = "mutation(\$chapterId: Int!) { fetchChapterPages(input: {chapterId: \$chapterId}) { pages } }"
    const val EXTENSIONS = "query { extensions { nodes { $EXTENSION_FIELDS } } }"
    const val FETCH_EXTENSIONS = "mutation { fetchExtensions(input: {}) { extensions { $EXTENSION_FIELDS } } }"
    const val UPDATE_EXTENSION =
        "mutation(\$id: String!, \$install: Boolean, \$update: Boolean, \$uninstall: Boolean) " +
            "{ updateExtension(input: {id: \$id, " +
            "patch: {install: \$install, update: \$update, uninstall: \$uninstall}}) " +
            "{ extension { pkgName isInstalled hasUpdate } } }"

    private val json = Json { ignoreUnknownKeys = true }

    /**
     * A typed server address as the base URL: trimmed; no scheme → `http://` on a home or Tailscale network or on
     * port 4567, else `https://`; http(s) only; scheme and host lower-cased; `user:password@`, query and fragment
     * dropped; a pasted `/api/…` path cut off; no trailing slash; a base path kept.
     */
    fun normalizeUrl(input: String): String? {
        val raw = input.trim()
        if (raw.isEmpty()) return null
        var scheme = ""
        var rest = raw
        raw.indexOf("://").takeIf { it >= 0 }?.let {
            scheme = raw.substring(0, it).lowercase()
            rest = raw.substring(it + 3)
        }
        rest = rest.split('?', '#').first()
        val slash = rest.indexOf('/')
        val authority = (if (slash >= 0) rest.substring(0, slash) else rest).substringAfterLast('@').lowercase()
        var path = if (slash >= 0) rest.substring(slash) else ""
        if (authority.isEmpty() || authority.any { it.isWhitespace() }) return null
        val finalScheme = when (scheme) {
            "" -> if (prefersHttp(authority)) "http" else "https"
            "http", "https" -> scheme
            else -> return null
        }
        val api = Regex("(?i)(^|/)api(/|$)").find(path)
        if (api != null) path = path.substring(0, api.range.first)
        path = path.trimEnd('/')
        return "$finalScheme://$authority$path"
    }

    private fun prefersHttp(authority: String): Boolean {
        val colon = authority.lastIndexOf(':')
        val port = if (colon >= 0) authority.substring(colon + 1) else ""
        val host = if (colon >= 0 && port.all { it.isDigit() }) authority.substring(0, colon) else authority
        if (port == DEFAULT_PORT) return true
        if (host == "localhost" || host.endsWith(".local") || host.endsWith(".lan")) return true
        val parts = host.split('.')
        val n = parts.mapNotNull { it.toIntOrNull()?.takeIf { v -> v in 0..255 } }
        if (parts.size != 4 || n.size != 4) return false
        return n[0] == 10 || n[0] == 127 || (n[0] == 192 && n[1] == 168) || (n[0] == 172 && n[1] in 16..31) ||
            (n[0] == 100 && n[1] in 64..127)
    }

    /** `md5(key)` as a Tachiyomi id: first 8 bytes big-endian, sign bit cleared (the Stremio rule). */
    private fun md5Id(key: String): Long {
        val digest = MessageDigest.getInstance("MD5").digest(key.toByteArray())
        var high = 0L
        for (i in 0 until 8) high = (high shl 8) or (digest[i].toLong() and 0xff)
        return high and Long.MAX_VALUE
    }

    fun serverId(url: String, user: String): Long = md5Id("suwayomi/$url/$user")

    fun sourceId(serverId: Long, remoteSourceId: String): Long = md5Id("suwayomi/$serverId/$remoteSourceId")

    /** `Basic base64(user:password)` (UTF-8); null without a user name. */
    fun authHeader(user: String, password: String): String? {
        if (user.isEmpty()) return null
        return "Basic " + Base64.getEncoder().encodeToString("$user:$password".toByteArray(Charsets.UTF_8))
    }

    /** A server path made absolute on [base]; absolute URLs stay; blank → null. */
    fun absolute(base: String, path: String?): String? {
        if (path.isNullOrBlank()) return null
        if (path.startsWith("http://", ignoreCase = true) || path.startsWith("https://", ignoreCase = true)) {
            return path
        }
        return base + (if (path.startsWith("/")) path else "/$path")
    }

    /** The name a new server gets when none is typed: its host, without a port. */
    fun defaultName(url: String): String {
        val authority = url.substringAfter("://").substringBefore('/')
        val colon = authority.lastIndexOf(':')
        return if (colon >= 0) authority.substring(0, colon) else authority
    }

    fun statusCode(status: String?): Int = when (status) {
        "ONGOING" -> 1
        "COMPLETED" -> 2
        "LICENSED" -> 3
        "PUBLISHING_FINISHED" -> 4
        "CANCELLED" -> 5
        "ON_HIATUS" -> 6
        else -> 0
    }

    /**
     * The `data` object of an answer. HTTP 401/403 → wrong login; a body that isn't JSON (or has neither `data` nor
     * `errors`) → not a Suwayomi server; `errors` with no non-null `data` → the first error's message.
     */
    fun data(status: Int, body: String): JsonObject {
        if (status == 401 || status == 403) throw SuwayomiException.Unauthorized()
        val answer = runCatching { json.parseToJsonElement(body) }.getOrNull() as? JsonObject
            ?: throw if (status in 200..299) SuwayomiException.NotASuwayomiServer() else SuwayomiException.Http(status)
        val data = answer["data"] as? JsonObject
        val hasData = data != null && data.values.any { it !is JsonNull }
        val errors = answer["errors"] as? JsonArray
        if (!hasData) {
            val message = (errors?.firstOrNull() as? JsonObject)?.str("message")
            if (message != null) throw SuwayomiException.GraphQl(message)
            if (status !in 200..299) throw SuwayomiException.Http(status)
            throw SuwayomiException.NotASuwayomiServer()
        }
        return data!!
    }

    fun about(data: JsonObject): SuwayomiAbout {
        val about = data.obj("aboutServer") ?: throw SuwayomiException.NotASuwayomiServer()
        return SuwayomiAbout(about.str("name").orEmpty(), about.str("version").orEmpty())
    }

    /** The server's sources without its Local source, sorted by lower-cased name, then lang. */
    fun sources(data: JsonObject): List<SuwayomiRemoteSource> =
        data.obj("sources")?.objects("nodes").orEmpty()
            .mapNotNull { node ->
                val id = node.str("id") ?: return@mapNotNull null
                if (id == LOCAL_SOURCE_ID) return@mapNotNull null
                val name = node.str("name").orEmpty()
                SuwayomiRemoteSource(
                    id = id,
                    name = name,
                    lang = node.str("lang").orEmpty(),
                    displayName = node.str("displayName") ?: name,
                    iconUrl = node.str("iconUrl"),
                    isNsfw = node.bool("isNsfw"),
                    supportsLatest = node.bool("supportsLatest"),
                )
            }
            .sortedWith(compareBy({ it.name.lowercase() }, { it.lang }))

    fun manga(base: String, node: JsonObject): SuwayomiManga = SuwayomiManga(
        url = node.str("id").orEmpty(),
        title = node.str("title").orEmpty(),
        thumbnailUrl = absolute(base, node.str("thumbnailUrl")),
        author = node.str("author"),
        artist = node.str("artist"),
        description = node.str("description"),
        genre = (node["genre"] as? JsonArray)
            ?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull?.trim()?.ifEmpty { null } }
            ?.joinToString(", ")
            ?.ifEmpty { null },
        status = statusCode(node.str("status")),
        initialized = node.bool("initialized"),
    )

    fun browse(base: String, data: JsonObject): SuwayomiMangaPage {
        val answer = data.obj("fetchSourceManga") ?: throw SuwayomiException.NotASuwayomiServer()
        return SuwayomiMangaPage(answer.objects("mangas").map { manga(base, it) }, answer.bool("hasNextPage"))
    }

    fun mangaDetails(base: String, data: JsonObject): SuwayomiManga {
        val node = data.obj("fetchManga")?.obj("manga") ?: throw SuwayomiException.NotASuwayomiServer()
        return manga(base, node)
    }

    /** Newest first: `sourceOrder` descending (the server numbers 1 = oldest). */
    fun chapters(data: JsonObject): List<SuwayomiChapter> =
        data.obj("fetchChapters")?.objects("chapters").orEmpty()
            .map { node ->
                SuwayomiChapter(
                    url = node.str("id").orEmpty(),
                    name = node.str("name").orEmpty(),
                    chapterNumber = ((node["chapterNumber"] as? JsonPrimitive)?.doubleOrNull ?: -1.0).toFloat(),
                    scanlator = node.str("scanlator")?.ifBlank { null },
                    dateUpload = node.str("uploadDate")?.toLongOrNull() ?: 0L,
                    sourceOrder = node.str("sourceOrder")?.toIntOrNull() ?: 0,
                )
            }
            .sortedByDescending { it.sourceOrder }

    fun pages(base: String, data: JsonObject): List<String> =
        (data.obj("fetchChapterPages")?.get("pages") as? JsonArray).orEmpty()
            .mapNotNull { absolute(base, (it as? JsonPrimitive)?.contentOrNull) }

    /** Sorted by name (case-insensitive); icons made absolute. Reads `extensions` or `fetchExtensions`. */
    fun extensions(base: String, data: JsonObject): List<SuwayomiExtension> {
        val nodes = data.obj("extensions")?.objects("nodes") ?: data.obj("fetchExtensions")?.objects("extensions")
        return nodes.orEmpty()
            .map { node ->
                SuwayomiExtension(
                    pkgName = node.str("pkgName").orEmpty(),
                    name = node.str("name").orEmpty(),
                    lang = node.str("lang").orEmpty(),
                    versionName = node.str("versionName").orEmpty(),
                    iconUrl = absolute(base, node.str("iconUrl")),
                    isInstalled = node.bool("isInstalled"),
                    hasUpdate = node.bool("hasUpdate"),
                    isObsolete = node.bool("isObsolete"),
                    isNsfw = node.bool("isNsfw"),
                )
            }
            .sortedBy { it.name.lowercase() }
    }

    private fun JsonObject.obj(key: String): JsonObject? = this[key] as? JsonObject
    private fun JsonObject.objects(key: String): List<JsonObject> =
        (this[key] as? JsonArray).orEmpty().mapNotNull { it as? JsonObject }
    private fun JsonObject.str(key: String): String? = (this[key] as? JsonPrimitive)?.contentOrNull
    private fun JsonObject.bool(key: String): Boolean = (this[key] as? JsonPrimitive)?.booleanOrNull ?: false
}
