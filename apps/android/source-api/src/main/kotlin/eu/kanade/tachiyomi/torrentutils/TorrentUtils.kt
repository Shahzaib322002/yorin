// Adapted from https://github.com/aniyomiorg/aniyomi
// Copyright The Aniyomi Open Source Project, Apache-2.0
package eu.kanade.tachiyomi.torrentutils

import eu.kanade.tachiyomi.torrentutils.model.TorrentInfo
import kotlinx.coroutines.runBlocking

/**
 * What Aniyomi extensions call for magnet and `.torrent` videos. Aniyomi asks its TorrServer; Yorin reads the magnet
 * or the torrent file itself ([resolver], set by the app), and the video URLs the extension builds from the result
 * play through Yorin's own torrent engine like any other P2P stream.
 */
object TorrentUtils {

    /** How the app reads a torrent's details. */
    fun interface Resolver {
        suspend fun torrentInfo(url: String, title: String): TorrentInfo
    }

    @Volatile
    var resolver: Resolver? = null

    suspend fun getTorrentInfo(
        url: String,
        title: String,
    ): TorrentInfo {
        val current = resolver ?: throw IllegalStateException("Torrent streaming is not available")
        return current.torrentInfo(url, title)
    }

    // A suspend function has a different signature in the JVM than a regular function (an additional Continuation
    // parameter is added by the Kotlin compiler). This overload keeps extensions targeting forks where getTorrentInfo
    // was not a suspend function working.
    @Deprecated(
        message = "This overload of getTorrentInfo exists only for binary compatibility with extensions targeting" +
            " other forks where getTorrentInfo was not a suspend function",
        level = DeprecationLevel.HIDDEN,
    )
    @JvmName("getTorrentInfo")
    fun blockingShimForGetTorrentInfo(
        url: String,
        title: String,
    ): TorrentInfo {
        return runBlocking {
            getTorrentInfo(url, title)
        }
    }
}
