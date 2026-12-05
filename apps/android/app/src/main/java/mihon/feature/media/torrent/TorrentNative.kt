package mihon.feature.media.torrent

/**
 * The torrent engine in `libyorin_torrent_jni.so` (apps/android/torrent-core, on the desktop's `yorin-torrent`).
 * Every call blocks; call them off the main thread. Failures throw [java.io.IOException].
 */
object TorrentNative {

    /** False on an ABI the library wasn't built for (`-Pyorin.torrentAbis`); torrent streaming is then unavailable. */
    val available: Boolean by lazy {
        try {
            System.loadLibrary("yorin_torrent_jni")
            true
        } catch (_: UnsatisfiedLinkError) {
            false
        }
    }

    /** Starts the session (never listening, upload off) and the loopback server; returns the server's port. */
    external fun start(cacheDir: String, capBytes: Long): Int

    /**
     * Starts resolving a torrent, served at `/t/<token>/…`. [fileIdx], [season] and [episode] are −1 when unknown.
     * Returns the stream id.
     */
    external fun open(
        infoHash: String,
        fileIdx: Int,
        sources: Array<String>,
        filename: String?,
        season: Int,
        episode: Int,
        name: String?,
        token: String,
    ): Long

    /** `[phase, peers, seeders, down B/s, up B/s, have, len, uploaded]`, see [TorrentStatus.from]. */
    external fun status(id: Long): LongArray

    external fun error(id: Long): String?

    /** Removes the torrent with its data. */
    external fun close(id: Long)

    external fun pauseAll()

    external fun resumeAll()

    /** Closes everything, stops the session and the server. */
    external fun stop()
}
