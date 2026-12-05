package mihon.feature.media.aniyomi

import eu.kanade.tachiyomi.animesource.model.Hoster
import eu.kanade.tachiyomi.animesource.model.Video
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.withTimeoutOrNull
import java.net.URLDecoder
import java.net.URLEncoder

/**
 * Where to watch for an Aniyomi source the way Aniyomi's player loads it: the hoster list first, each hoster's videos
 * on their own, and a video resolved only when it plays. A hoster whose videos aren't there within the grace period
 * (or that the source marks lazy) is listed as one row that finds its best video when played.
 */
object AniyomiHosters {

    sealed interface Row {
        val index: Int
        val hoster: Hoster

        data class Listed(override val index: Int, override val hoster: Hoster, val videos: List<Video>) : Row

        /** Its videos are found when it plays. */
        data class Waiting(override val index: Int, override val hoster: Hoster) : Row
    }

    /**
     * The rows once every started list answered or [graceMs] passed. [lists] is index-aligned with [hosters]: null for
     * a hoster not loaded yet (lazy). A hoster whose list failed or came back empty is left out.
     */
    @OptIn(ExperimentalCoroutinesApi::class)
    suspend fun rows(hosters: List<Hoster>, lists: List<Deferred<List<Video>>?>, graceMs: Long): List<Row> {
        withTimeoutOrNull(graceMs) { lists.forEach { it?.join() } }
        return hosters.mapIndexedNotNull { index, hoster ->
            val list = lists.getOrNull(index)
            when {
                list == null || !list.isCompleted -> Row.Waiting(index, hoster)
                list.getCompletionExceptionOrNull() != null -> null
                else -> list.getCompleted().takeIf { it.isNotEmpty() }?.let { Row.Listed(index, hoster, it) }
            }
        }
    }

    /** Aniyomi's pick within a hoster: its preferred videos first, then the others in the source's order. */
    fun bestOrder(videos: List<Video>): List<Video> {
        val (preferred, others) = videos.partition { it.preferred }
        return preferred + others
    }

    /** The first of [candidates] that [resolve] turns into a video with a URL; failures move on to the next. */
    suspend fun firstResolved(candidates: List<Video>, resolve: suspend (Video) -> Video?): Video? =
        candidates.firstNotNullOfOrNull { video ->
            try {
                resolve(video)?.takeIf { it.videoUrl.isNotBlank() && it.videoUrl != "null" }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                null
            }
        }

    /** What a placeholder stream points at: a hoster by index and name, and one of its videos or its best one. */
    data class Ref(val episodeUrl: String, val hoster: Int, val hosterName: String, val video: Int?) {
        fun encode(): String = "$hoster|${video ?: ""}|${URLEncoder.encode(hosterName, "UTF-8")}|$episodeUrl"

        companion object {
            fun decode(raw: String): Ref? {
                val parts = raw.split('|', limit = 4)
                if (parts.size != 4) return null
                return Ref(
                    episodeUrl = parts[3],
                    hoster = parts[0].toIntOrNull() ?: return null,
                    hosterName = URLDecoder.decode(parts[2], "UTF-8"),
                    video = parts[1].ifEmpty { null }?.let { it.toIntOrNull() ?: return null },
                )
            }
        }
    }

    /** The hoster [ref] means in a fresh hoster list: the same index while the name matches, else by name. */
    fun hosterIndex(hosters: List<Hoster>, ref: Ref): Int? =
        ref.hoster.takeIf { hosters.getOrNull(it)?.hosterName == ref.hosterName }
            ?: hosters.indexOfFirst { it.hosterName == ref.hosterName }.takeIf { it >= 0 }
}
