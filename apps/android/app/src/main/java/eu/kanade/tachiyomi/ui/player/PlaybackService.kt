package eu.kanade.tachiyomi.ui.player

import android.app.PendingIntent
import android.content.Intent
import androidx.media3.common.Player
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import java.lang.ref.WeakReference

/**
 * Lock screen / notification controls for the player, and what keeps playback alive in the background. It wraps the
 * player [PlayerActivity] owns (handed over with [attach]); the activity connects a controller while it is open,
 * and Media3 posts the media notification and moves the service in and out of the foreground itself.
 *
 * Nothing here blocks: callbacks only build or swap the session. A service the system restarts after process death
 * has no player to wrap and stops at once.
 */
class PlaybackService : MediaSessionService() {

    private var session: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        val player = current
        if (player == null) {
            stopSelf()
            return
        }
        session = buildSession(player)
        running = WeakReference(this)
    }

    private fun buildSession(player: Player): MediaSession {
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, PlayerActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return MediaSession.Builder(this, player).setSessionActivity(open).build()
    }

    /** A new player for the same service (another title opened in the running player). */
    private fun swap(player: Player?) {
        val session = session ?: return
        if (player == null) {
            release()
            stopSelf()
        } else if (session.player !== player) {
            session.player = player
        }
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = session

    override fun onTaskRemoved(rootIntent: Intent?) {
        pauseAllPlayersAndStopSelf()
    }

    override fun onDestroy() {
        release()
        super.onDestroy()
    }

    private fun release() {
        session?.let {
            removeSession(it)
            it.release()
        }
        session = null
        if (running?.get() === this) running = null
    }

    companion object {
        @Volatile
        private var current: Player? = null

        private var running: WeakReference<PlaybackService>? = null

        /** Main thread: hands [player] to the service (or the one that starts when a controller connects). */
        fun attach(player: Player) {
            current = player
            running?.get()?.swap(player)
        }

        /**
         * Main thread, before the player is released: drops the session and stops the service, so no notification
         * or controller is left on a dead player.
         */
        fun detach(player: Player) {
            if (current !== player) return
            current = null
            running?.get()?.swap(null)
        }
    }
}
