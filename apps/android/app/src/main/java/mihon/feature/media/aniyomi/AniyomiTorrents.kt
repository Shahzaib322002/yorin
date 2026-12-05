package mihon.feature.media.aniyomi

import eu.kanade.tachiyomi.torrentutils.TorrentUtils
import eu.kanade.tachiyomi.torrentutils.model.TorrentFile
import eu.kanade.tachiyomi.torrentutils.model.TorrentInfo
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import mihon.feature.media.core.TorrentMagnet
import mihon.feature.media.core.TorrentRef
import mihon.feature.media.core.VideoFileHints
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.IOException
import java.security.MessageDigest

/**
 * Aniyomi's `TorrentUtils` on Yorin's torrent engine. Extensions read a torrent's files with
 * `TorrentUtils.getTorrentInfo` and list each as a magnet (`&index=` is TorrServer's file id: 1-based in a multi-file
 * torrent, 0 for a single file); [torrentOf] turns such a video URL into a [TorrentRef], so it plays as a Yorin P2P
 * stream behind the usual gate (setting, VPN rule, free space). Nothing here starts the engine: a magnet's files
 * aren't known until it plays, so it reads as one file the engine picks itself.
 */
object AniyomiTorrents {

    /** Installs the bridge extensions call. */
    fun install(client: OkHttpClient) {
        TorrentUtils.resolver = TorrentUtils.Resolver { url, title ->
            if (url.startsWith("magnet:", ignoreCase = true)) {
                magnetInfo(url, title)
            } else {
                val bytes = withContext(Dispatchers.IO) {
                    client.newCall(Request.Builder().url(url).build()).execute().use { response ->
                        if (!response.isSuccessful) throw IOException("HTTP ${response.code}")
                        response.body.bytes()
                    }
                }
                torrentFileInfo(bytes, title)
            }
        }
    }

    private const val KNOWN_MAX = 64

    /** Info hash → the files its last [TorrentInfo] listed, so their streams carry a file name and size. */
    private val known = object : LinkedHashMap<String, List<TorrentFile>>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, List<TorrentFile>>) = size > KNOWN_MAX
    }

    fun magnetInfo(url: String, title: String): TorrentInfo {
        val hash = TorrentMagnet.hashOfMagnet(url) ?: throw IllegalArgumentException("Not a magnet link")
        val trackers = TorrentMagnet.trackersOfMagnet(url)
        val name = param(url, "dn") ?: title
        val file = TorrentFile(name, -1, -1, hash, trackers)
        return TorrentInfo(title, listOf(file), hash, -1, trackers)
    }

    fun torrentFileInfo(bytes: ByteArray, title: String): TorrentInfo {
        val parser = Bencode(bytes)
        val root = parser.parse() as? Map<*, *> ?: throw IOException("Invalid torrent file")
        val info = root["info"] as? Map<*, *> ?: throw IOException("Invalid torrent file")
        val range = parser.infoRange ?: throw IOException("Invalid torrent file")
        val hash = MessageDigest.getInstance("SHA-1").digest(bytes.copyOfRange(range.first, range.last + 1))
            .joinToString("") { "%02x".format(it) }
        val name = (info["name.utf-8"] ?: info["name"]).text() ?: title
        val trackers = (
            listOfNotNull(root["announce"].text()) +
                (root["announce-list"] as? List<*>).orEmpty().flatMap { tier ->
                    (tier as? List<*>).orEmpty().mapNotNull { it.text() }
                }
            ).distinct()
        val files = (info["files"] as? List<*>)?.mapIndexed { i, entry ->
            val file = entry as? Map<*, *> ?: throw IOException("Invalid torrent file")
            val path = ((file["path.utf-8"] ?: file["path"]) as? List<*>).orEmpty().mapNotNull { it.text() }
            TorrentFile(path.joinToString("/"), i + 1, file["length"] as? Long ?: 0, hash, trackers)
        } ?: listOf(TorrentFile(name, 0, info["length"] as? Long ?: 0, hash, trackers))
        synchronized(known) { known[hash] = files }
        return TorrentInfo(title, files, hash, files.sumOf { it.size }, trackers)
    }

    /** A torrent behind an extension's video URL: a magnet, or a TorrServer play link (`…?link=<hash>&index=…`). */
    fun torrentOf(url: String): Pair<TorrentRef, VideoFileHints?>? {
        val hash = TorrentMagnet.hashOfMagnet(url)
            ?: url.takeIf { it.startsWith("http://127.0.0.1") || it.startsWith("http://localhost") }
                ?.let { param(it, "link") }?.let(TorrentMagnet::infoHash)
            ?: return null
        val index = param(url, "index")?.toIntOrNull()
        val file = synchronized(known) { known[hash] }?.firstOrNull { it.indexFile == index }
        // TorrServer's ids start at 1; a single file (0) or none: the engine picks the video file.
        val fileIdx = index?.takeIf { it >= 1 }?.minus(1)
        val sources = TorrentMagnet.trackersOfMagnet(url).map { "tracker:$it" }
        val hints = file?.let { VideoFileHints(filename = it.path.substringAfterLast('/'), videoSize = it.size) }
        return TorrentRef(hash, fileIdx, sources) to hints
    }

    /** Whether an extension's video URL is a `.torrent` file to read first. */
    fun isTorrentFile(url: String): Boolean =
        (url.startsWith("http://") || url.startsWith("https://")) &&
            url.substringBefore('?').substringBefore('#').endsWith(".torrent", ignoreCase = true)

    private fun param(url: String, name: String): String? = url.substringAfter('?', "").split('&')
        .firstOrNull { it.substringBefore('=').equals(name, ignoreCase = true) && '=' in it }
        ?.substringAfter('=')
        ?.let { runCatching { java.net.URLDecoder.decode(it, "UTF-8") }.getOrDefault(it) }
        ?.takeIf(String::isNotBlank)

    private fun Any?.text(): String? = (this as? ByteArray)?.toString(Charsets.UTF_8)?.takeIf(String::isNotBlank)

    /** A bencode reader that remembers where the top-level `info` dictionary's bytes are (the info hash covers them). */
    private class Bencode(private val data: ByteArray) {
        private var pos = 0
        private var depth = 0
        var infoRange: IntRange? = null

        fun parse(): Any = value()

        private fun value(): Any {
            if (pos >= data.size) throw IOException("Invalid torrent file")
            return when (val c = data[pos].toInt().toChar()) {
                'i' -> {
                    val end = find('e')
                    String(data, pos + 1, end - pos - 1, Charsets.US_ASCII).toLong().also { pos = end + 1 }
                }
                'l' -> {
                    pos++
                    depth++
                    val list = mutableListOf<Any>()
                    while (peek() != 'e') list += value()
                    pos++
                    depth--
                    list
                }
                'd' -> {
                    pos++
                    depth++
                    val map = LinkedHashMap<String, Any>()
                    while (peek() != 'e') {
                        val key = bytes().toString(Charsets.UTF_8)
                        val start = pos
                        map[key] = value()
                        if (depth == 1 && key == "info") infoRange = start until pos
                    }
                    pos++
                    depth--
                    map
                }
                in '0'..'9' -> bytes()
                else -> throw IOException("Invalid torrent file at $pos: $c")
            }
        }

        private fun peek(): Char {
            if (pos >= data.size) throw IOException("Invalid torrent file")
            return data[pos].toInt().toChar()
        }

        private fun bytes(): ByteArray {
            val colon = find(':')
            val length = String(data, pos, colon - pos, Charsets.US_ASCII).toInt()
            val start = colon + 1
            if (length < 0 || start + length > data.size) throw IOException("Invalid torrent file")
            pos = start + length
            return data.copyOfRange(start, start + length)
        }

        private fun find(c: Char): Int {
            var i = pos
            while (i < data.size && data[i].toInt().toChar() != c) i++
            if (i >= data.size) throw IOException("Invalid torrent file")
            return i
        }
    }
}
