// Adapted from https://github.com/aniyomiorg/aniyomi
// Copyright The Aniyomi Open Source Project, Apache-2.0
package eu.kanade.tachiyomi.torrentutils.model

import java.net.URLEncoder

/**
 * One file of a torrent, as extensions turn it into a video URL with [toMagnetURI]. Yorin: an [indexFile] below 0 means
 * the file isn't known yet (a magnet's files are only known once its metadata arrived); its magnet then carries no
 * `index`, and the torrent engine picks the episode's video file itself.
 */
data class TorrentFile(
    val path: String,
    val indexFile: Int,
    val size: Long,
    private val torrentHash: String,
    private val trackers: List<String> = emptyList(),
) {
    fun toMagnetURI(): String {
        val trackers = trackers.joinToString("&tr=") { URLEncoder.encode(it, "UTF-8") }
        return "magnet:?xt=urn:btih:$torrentHash" +
            (if (trackers.isNotEmpty()) "&tr=$trackers" else "") +
            (if (indexFile >= 0) "&index=$indexFile" else "")
    }
}
