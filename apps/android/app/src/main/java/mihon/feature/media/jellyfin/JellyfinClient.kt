package mihon.feature.media.jellyfin

import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.core.MediaHttpResponse
import java.io.IOException

/** Why a server call failed, in words the add sheet and the show page show as they are. */
sealed class JellyfinException(message: String) : IOException(message) {
    /** 401/403: wrong username or password, or the token was revoked. */
    class Unauthorized : JellyfinException("Wrong username or password, or you were signed out on the server")

    class Http(val status: Int) : JellyfinException(
        if (status == 404) "The server doesn't have this" else "The server answered HTTP $status",
    )

    class TimedOut : JellyfinException("The server didn't answer in time")

    class NotAServer : JellyfinException("No Jellyfin or Emby server at this address")

    class InvalidAddress : JellyfinException("That doesn't look like a server address")

    class SignedOut(name: String) : JellyfinException("Sign in to $name again in Extensions › Servers")
}

/** One server account. [token] and [userId] are empty before sign-in. Its `toString` never shows the token. */
class JellyfinClient(
    private val http: MediaHttp,
    val base: String,
    val kind: ServerKind,
    private val client: ClientInfo,
    private val token: String? = null,
    val userId: String = "",
) {
    private val json = Json { ignoreUnknownKeys = true }

    fun signedIn(token: String, userId: String) = JellyfinClient(http, base, kind, client, token, userId)

    /** The auth headers, for requests and for the player. */
    fun headers(): Map<String, String> = JellyfinRules.headers(kind, client, token)

    override fun toString(): String = "JellyfinClient($base, $kind, $userId)"

    private suspend fun call(
        method: String,
        path: String,
        body: JsonObject? = null,
        timeoutMs: Long = TIMEOUT_MS,
    ): String {
        val headers = headers() + ("Accept" to "application/json")
        val url = base + path
        val response: MediaHttpResponse = try {
            withTimeout(timeoutMs) {
                when (method) {
                    "GET" -> http.get(url, headers)
                    "DELETE" -> http.delete(url, headers)
                    else -> http.postJson(url, body?.toString() ?: "{}", headers)
                }
            }
        } catch (_: TimeoutCancellationException) {
            throw JellyfinException.TimedOut()
        }
        return when (response.status) {
            in 200..299 -> response.body
            401, 403 -> throw JellyfinException.Unauthorized()
            else -> throw JellyfinException.Http(response.status)
        }
    }

    private suspend fun get(path: String): JsonElement = try {
        json.parseToJsonElement(call("GET", path))
    } catch (e: kotlinx.serialization.SerializationException) {
        throw JellyfinException.NotAServer()
    }

    suspend fun systemInfo(): ServerInfo {
        val answer = try {
            get(JellyfinPaths.SYSTEM_INFO)
        } catch (e: JellyfinException.Http) {
            if (e.status == 404) throw JellyfinException.NotAServer() else throw e
        }
        return ServerInfo.parse(answer) ?: throw JellyfinException.NotAServer()
    }

    /** Signs in; the password is used for this request only. */
    suspend fun authenticate(username: String, password: String): JellyfinAuth {
        val body = buildJsonObject {
            put("Username", username)
            put("Pw", password)
        }
        val text = call("POST", JellyfinPaths.AUTHENTICATE, body)
        val answer = runCatching { json.parseToJsonElement(text) }.getOrNull()
        return JellyfinParser.auth(answer) ?: throw JellyfinException.NotAServer()
    }

    suspend fun logout() {
        runCatching { call("POST", JellyfinPaths.LOGOUT, timeoutMs = REPORT_TIMEOUT_MS) }
    }

    suspend fun libraries(): List<JellyfinLibrary> = JellyfinParser.libraries(get(JellyfinPaths.views(userId)))

    /** A page of a library (`start` = how many were loaded) and the library's total. */
    suspend fun library(parent: String, start: Int): Pair<List<JellyfinCard>, Int> {
        val answer = get(JellyfinPaths.library(userId, parent, start))
        val total = ((answer as? JsonObject)?.int("TotalRecordCount") ?: 0L).toInt()
        return JellyfinParser.cards(base, answer) to total
    }

    /** A page of a library's items of [types] (`start` = how many were loaded) and their total. */
    suspend fun items(parent: String, types: String, start: Int): Pair<List<JellyfinCard>, Int> {
        val answer = get(JellyfinPaths.items(userId, parent, types, start))
        val total = ((answer as? JsonObject)?.int("TotalRecordCount") ?: 0L).toInt()
        return JellyfinParser.cards(base, answer) to total
    }

    suspend fun latest(parent: String): List<JellyfinCard> =
        JellyfinParser.cards(base, get(JellyfinPaths.latest(userId, parent)))

    suspend fun resume(): List<JellyfinCard> = JellyfinParser.cards(base, get(JellyfinPaths.resume(userId)))

    suspend fun nextUp(): List<JellyfinCard> = JellyfinParser.cards(base, get(JellyfinPaths.nextUp(userId)))

    suspend fun search(query: String): List<JellyfinCard> =
        if (query.isBlank()) emptyList() else JellyfinParser.cards(base, get(JellyfinPaths.search(userId, query)))

    suspend fun counts(): JellyfinCounts = JellyfinParser.counts(get(JellyfinPaths.counts(userId)))

    suspend fun item(id: String): JsonElement = get(JellyfinPaths.item(userId, id))

    suspend fun episodes(series: String): List<JellyfinEpisode> =
        JellyfinParser.episodes(base, get(JellyfinPaths.episodes(userId, series)))

    suspend fun playbackInfo(item: String): JellyfinPlaybackInfo =
        JellyfinParser.playbackInfo(base, item, get(JellyfinPaths.playbackInfo(userId, item)))

    suspend fun reportPlaying(report: JellyfinReport) {
        call("POST", JellyfinPaths.PLAYING, report.playing(), REPORT_TIMEOUT_MS)
    }

    suspend fun reportProgress(report: JellyfinReport, paused: Boolean) {
        call("POST", JellyfinPaths.PROGRESS, report.progress(paused), REPORT_TIMEOUT_MS)
    }

    suspend fun reportStopped(report: JellyfinReport) {
        call("POST", JellyfinPaths.STOPPED, report.stopped(), REPORT_TIMEOUT_MS)
    }

    /** Marks an item watched (or not) on the server. */
    suspend fun setPlayed(item: String, played: Boolean) {
        call(if (played) "POST" else "DELETE", JellyfinPaths.played(userId, item), timeoutMs = REPORT_TIMEOUT_MS)
    }

    companion object {
        const val TIMEOUT_MS = 20_000L
        const val REPORT_TIMEOUT_MS = 8_000L
    }
}
