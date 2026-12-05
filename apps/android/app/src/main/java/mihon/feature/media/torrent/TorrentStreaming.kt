package mihon.feature.media.torrent

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import logcat.LogPriority
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamContainer
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.core.common.util.system.logcat
import tachiyomi.i18n.MR
import java.io.File
import java.io.IOException
import java.net.URLEncoder
import java.security.SecureRandom

/** A torrent stream that may not start now; the message says why. */
class TorrentBlockedException(message: String) : IOException(message)

/**
 * Opt-in torrent streaming (docs in apps/android/README.md, "Torrent streaming"), as desktop's `TorrentService`:
 *
 * - A torrent starts only from the source picker, through the gate ([gate]: setting on, and a VPN when required).
 * - The engine starts with the first torrent and stops [IDLE_STOP_MS] after the last one closed; its data
 *   (`<cache>/torrents`, capped by [TorrentPreferences.cacheGb]) is deleted when a stream closes, when the engine
 *   stops and at launch. The session never listens and never uploads, so nothing is seeded.
 * - While torrents are open a watchdog checks the VPN every [WATCH_MS]: losing it pauses them, its return resumes
 *   them. Turning the setting off closes them.
 */
@Inject
@SingleIn(AppScope::class)
class TorrentStreaming(
    private val context: Context,
    private val preferences: TorrentPreferences,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val lock = Mutex()
    private val random = SecureRandom()

    val cacheDir: File get() = File(context.cacheDir, "torrents")

    private var port: Int? = null

    /** Loopback URL → engine stream id. */
    private val open = mutableMapOf<String, Long>()

    @Volatile
    private var vpnPaused = false
    private var watchdog: Job? = null

    fun vpnActive(): Boolean {
        val connectivity = context.getSystemService(ConnectivityManager::class.java) ?: return false
        val capabilities = connectivity.getNetworkCapabilities(connectivity.activeNetwork) ?: return false
        return capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
    }

    fun gate(): TorrentGate {
        val enabled = preferences.enabled.get()
        val requireVpn = preferences.requireVpn.get()
        // The library loads only once torrent streaming is on.
        return TorrentGate.of(
            enabled = enabled,
            available = enabled && TorrentNative.available,
            requireVpn = requireVpn,
            vpnActive = enabled && requireVpn && vpnActive(),
        )
    }

    /** Whether the player lists the add-ons' torrents (after every web stream); each still passes [gate] to start. */
    fun offersTorrents(): Boolean = gate().let { it != TorrentGate.OFF && it != TorrentGate.UNAVAILABLE }

    val warningSeen: Boolean get() = preferences.warningSeen.get()

    fun acceptWarning() = preferences.warningSeen.set(true)

    /** Why [gate] blocks, for the user; null when torrents may start. */
    fun blockedReason(gate: TorrentGate = gate()): String? = when (gate) {
        TorrentGate.READY -> null
        TorrentGate.NEEDS_VPN -> context.stringResource(MR.strings.torrent_needs_vpn)
        TorrentGate.OFF -> context.stringResource(MR.strings.torrent_turned_off)
        TorrentGate.UNAVAILABLE -> context.stringResource(MR.strings.torrent_unavailable)
    }

    /**
     * Starts [stream] (a torrent from a [mihon.feature.media.core.StreamOffer]) and returns it with the loopback URL
     * the player reads. [episode] is (season, number) for season packs. Throws [TorrentBlockedException] when the gate
     * blocks.
     */
    suspend fun start(stream: MediaStream, episode: Pair<Int, Int>?, title: String?): MediaStream =
        withContext(Dispatchers.IO) {
            val torrent = requireNotNull(stream.torrent) { "Not a torrent stream" }
            blockedReason()?.let { throw TorrentBlockedException(it) }
            lock.withLock {
                val serverPort = port ?: TorrentNative.start(cacheDir.path, preferences.cacheGb.get() * GB).also {
                    port = it
                    vpnPaused = false
                }
                // Before open, which can throw: a running engine always has its idle stop and VPN pause.
                watch()
                val token = ByteArray(16).also(random::nextBytes).joinToString("") { "%02x".format(it) }
                val filename = stream.file?.filename
                val id = TorrentNative.open(
                    infoHash = torrent.infoHash,
                    fileIdx = torrent.fileIdx ?: -1,
                    sources = torrent.sources.toTypedArray(),
                    filename = filename,
                    season = episode?.first ?: -1,
                    episode = episode?.second ?: -1,
                    name = title,
                    token = token,
                )
                // The name only helps ExoPlayer and logs; the token finds the stream.
                val name = URLEncoder.encode(filename?.substringAfterLast('/') ?: "video", "UTF-8").replace("+", "%20")
                val url = "http://127.0.0.1:$serverPort/t/$token/$name"
                open[url] = id
                stream.copy(
                    url = url,
                    container = stream.container.takeIf { it != StreamContainer.UNKNOWN } ?: StreamContainer.MKV,
                    headers = emptyMap(),
                )
            }
        }

    /** The player left [stream]: its torrent is removed with its data. */
    fun close(stream: MediaStream) {
        if (stream.torrent == null) return
        scope.launch {
            lock.withLock {
                val id = open.remove(stream.url) ?: return@withLock
                TorrentNative.close(id)
            }
        }
    }

    /** The chip's status, every second while collected; null once the stream is closed. */
    fun status(stream: MediaStream): Flow<TorrentStatus?> = flow {
        while (true) {
            val id = lock.withLock { open[stream.url] }
            if (id == null) {
                emit(null)
                return@flow
            }
            emit(TorrentStatus.from(TorrentNative.status(id), TorrentNative.error(id), vpnPaused))
            delay(STATUS_MS)
        }
    }.flowOn(Dispatchers.IO)

    /** Bytes free where torrent data goes. */
    fun freeSpace(): Long = context.cacheDir.usableSpace

    /** Bytes in the torrent cache. */
    suspend fun cacheSize(): Long = withContext(Dispatchers.IO) {
        cacheDir.walkBottomUp().filter(File::isFile).sumOf(File::length)
    }

    /** Closes every torrent, stops the engine and empties the cache. */
    suspend fun clear() = withContext(Dispatchers.IO) {
        lock.withLock { stopLocked() }
        cacheDir.deleteRecursively()
    }

    /** At launch: whatever an earlier run left behind goes (the engine isn't running yet). */
    fun clearAtLaunch() {
        scope.launch { if (port == null) cacheDir.deleteRecursively() }
    }

    private fun stopLocked() {
        open.clear()
        if (port != null) {
            TorrentNative.stop()
            port = null
        }
        vpnPaused = false
        cacheDir.deleteRecursively()
    }

    /** Under [lock]: a start() after this (also before the loop ends) launches a new watchdog. */
    private fun stopWatching(): Boolean {
        watchdog = null
        return true
    }

    private fun watch() {
        if (watchdog?.isActive == true) return
        watchdog = scope.launch {
            var idleSince: Long? = null
            while (isActive) {
                delay(WATCH_MS)
                val done = lock.withLock {
                    if (port == null) return@withLock stopWatching()
                    if (!preferences.enabled.get()) {
                        stopLocked()
                        return@withLock stopWatching()
                    }
                    if (open.isEmpty()) {
                        val since = idleSince ?: System.currentTimeMillis().also { idleSince = it }
                        if (System.currentTimeMillis() - since >= IDLE_STOP_MS) {
                            stopLocked()
                            return@withLock stopWatching()
                        }
                        return@withLock false
                    }
                    idleSince = null
                    if (preferences.requireVpn.get()) {
                        val vpn = vpnActive()
                        if (!vpn && !vpnPaused) {
                            logcat(LogPriority.INFO) { "Torrent: VPN lost, pausing" }
                            TorrentNative.pauseAll()
                            vpnPaused = true
                        } else if (vpn && vpnPaused) {
                            TorrentNative.resumeAll()
                            vpnPaused = false
                        }
                    } else if (vpnPaused) {
                        TorrentNative.resumeAll()
                        vpnPaused = false
                    }
                    false
                }
                if (done) break
            }
        }
    }

    companion object {
        private const val GB = 1024L * 1024 * 1024
        const val WATCH_MS = 4_000L
        const val STATUS_MS = 1_000L
        const val IDLE_STOP_MS = 60_000L
    }
}
