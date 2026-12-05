package mihon.feature.media.servers

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.core.MediaHttpResponse

/** How a server or share answered last, for the Library's "Your servers" cards. */
sealed interface ServerStatus {
    /** [movies] and [shows] when the server told them (Jellyfin and Emby), else null. */
    data class SignedIn(val movies: Int? = null, val shows: Int? = null) : ServerStatus

    data object SignedOut : ServerStatus

    data object Unreachable : ServerStatus
}

/** The last answer of every server and share this session; in memory only. */
class ServerHealth {
    private val _states = MutableStateFlow<Map<Long, ServerStatus>>(emptyMap())
    val states: StateFlow<Map<Long, ServerStatus>> = _states.asStateFlow()

    /** Answered: keeps the counts it already told. */
    fun reachable(sourceId: Long) = _states.update { map ->
        map + (sourceId to (map[sourceId] as? ServerStatus.SignedIn ?: ServerStatus.SignedIn()))
    }

    fun counts(sourceId: Long, movies: Int?, shows: Int?) =
        _states.update { it + (sourceId to ServerStatus.SignedIn(movies, shows)) }

    fun signedOut(sourceId: Long) = _states.update { it + (sourceId to ServerStatus.SignedOut) }

    fun unreachable(sourceId: Long) = _states.update { it + (sourceId to ServerStatus.Unreachable) }

    fun forget(sourceId: Long) = _states.update { it - sourceId }

    /** Runs a request and records its outcome; the result or the error passes through unchanged. */
    suspend fun <T> record(sourceId: Long, status: (T) -> Int?, block: suspend () -> T): T {
        val result = try {
            block()
        } catch (e: TimeoutCancellationException) {
            unreachable(sourceId)
            throw e
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            unreachable(sourceId)
            throw e
        }
        when (status(result)) {
            401, 403 -> signedOut(sourceId)
            in 500..599 -> unreachable(sourceId)
            else -> reachable(sourceId)
        }
        return result
    }

    /** [http] with every call's outcome recorded for [sourceId]. */
    fun track(sourceId: Long, http: MediaHttp): MediaHttp = object : MediaHttp {
        private suspend fun call(block: suspend () -> MediaHttpResponse) =
            record(sourceId, MediaHttpResponse::status, block)

        override suspend fun get(url: String, headers: Map<String, String>) = call { http.get(url, headers) }

        override suspend fun postJson(url: String, body: String, headers: Map<String, String>) =
            call { http.postJson(url, body, headers) }

        override suspend fun postForm(url: String, fields: List<Pair<String, String>>, headers: Map<String, String>) =
            call { http.postForm(url, fields, headers) }

        override suspend fun delete(url: String, headers: Map<String, String>) = call { http.delete(url, headers) }

        override suspend fun propfind(url: String, body: String, headers: Map<String, String>) =
            call { http.propfind(url, body, headers) }
    }
}
