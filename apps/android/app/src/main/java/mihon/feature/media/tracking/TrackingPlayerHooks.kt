package mihon.feature.media.tracking

import eu.kanade.tachiyomi.ui.player.PlaybackEvent
import kotlinx.coroutines.channels.Channel
import shiori.domain.media.model.Media
import java.util.concurrent.ConcurrentHashMap

/**
 * The tracking side of one player session, for any caller that builds a
 * [eu.kanade.tachiyomi.ui.player.PlaybackSession] (anime sources, Stremio items):
 *
 * - pass [onPlayback] events through to Trakt / Simkl scrobbles ([ScrobblePolicy]);
 * - call [onWatched] from the session's `onWatched` once the episode is stored as watched: it stops the scrobble (so
 *   Trakt adds the play itself) and then runs the list update with its notice and Undo.
 *
 * Episodes are given by their stored number and season (season 0 = specials, never sent). Events run in order on
 * the app scope, so closing the player doesn't cut them short.
 */
class TrackingPlayerHooks(
    private val manager: MediaTrackingManager,
    private val media: Media,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    private val policy = ScrobblePolicy()
    private val queue = Channel<suspend () -> Unit>(Channel.UNLIMITED)
    private var lastProgress = 0f
    private val numbers = ConcurrentHashMap<String, Pair<Double, Double>>()

    init {
        manager.launch {
            for (job in queue) {
                runCatching { job() }
            }
        }
    }

    fun onPlayback(
        episodeId: String,
        number: Double,
        season: Double,
        event: PlaybackEvent,
        positionMs: Long,
        durationMs: Long,
    ) {
        numbers[episodeId] = number to season
        val progress = ScrobblePolicy.percent(positionMs, durationMs)
        lastProgress = progress
        val now = clock()
        val sends = synchronized(policy) {
            when (event) {
                PlaybackEvent.PLAY -> policy.onPlay(episodeId, progress, now)
                PlaybackEvent.PAUSE -> policy.onPause(episodeId, progress, now)
                PlaybackEvent.CLOSE -> policy.onClose(progress, now)
            }
        }
        send(sends)
        if (event == PlaybackEvent.CLOSE) queue.close()
    }

    fun onWatched(episodeId: String, number: Double, season: Double) {
        numbers[episodeId] = number to season
        val sends = synchronized(policy) { policy.onWatched(episodeId, lastProgress, clock()) }
        send(sends)
        queue.trySend { manager.episodeWatched(media, number, season) }
    }

    private fun send(sends: List<ScrobblePolicy.Send>) {
        sends.forEach { send ->
            val (number, season) = numbers[send.episodeId] ?: return@forEach
            queue.trySend { manager.scrobble(media, number, season, send.action, send.progress) }
        }
    }
}
