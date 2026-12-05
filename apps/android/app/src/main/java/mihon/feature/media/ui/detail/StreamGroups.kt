package mihon.feature.media.ui.detail

import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.StreamRanker
import mihon.feature.media.core.TorrentMagnet
import mihon.feature.media.core.offerTorrent
import mihon.feature.media.torbox.TorBoxApi

/**
 * Stream lists grouped the way iOS (`StremioStreamGroups`) and the desktop list them: one group per add-on or server
 * in the order they first answer, every group with a web or debrid stream before the torrent-only ones. Inside a
 * group: web streams in the order given, then TorBox streams, then torrents (best quality, then most seeders).
 */
object StreamGroups {
    data class Server(val name: String, val streams: List<MediaStream>) {
        /** "1080p · 720p", or null when no stream names its quality. */
        val qualities: String? get() = streams.mapNotNull { it.quality }.distinct().joinToString(" · ").ifBlank { null }

        val torrentOnly: Boolean get() = streams.all { it.torrent != null }
    }

    /** The add-on or server a stream is listed under: TorBox streams stay under the add-on that found them. */
    fun provider(stream: MediaStream): String? {
        val label = stream.label?.ifBlank { null } ?: return null
        return if (stream.debrid != null) TorBoxApi.addonOf(label) else label
    }

    /** Groups of indices into [streams], named by [provider] (null for streams without one). */
    fun indexed(streams: List<MediaStream>): List<Pair<String?, List<Int>>> {
        val byName = LinkedHashMap<String?, MutableList<Int>>()
        streams.forEachIndexed { index, stream -> byName.getOrPut(provider(stream)) { mutableListOf() } += index }
        fun rank(stream: MediaStream) = when {
            stream.torrent != null -> 2
            stream.debrid != null -> 1
            else -> 0
        }
        val order = compareBy<Int>(
            { rank(streams[it]) },
            { if (rank(streams[it]) == 0) 0 else -(StreamRanker.qualityHeight(streams[it].quality) ?: 0) },
            { if (rank(streams[it]) == 0) 0 else -(streams[it].offerTorrent?.seeders ?: -1) },
        )
        val groups = byName.map { (name, indices) -> name to indices.sortedWith(order) }
        val (web, torrentOnly) = groups.partition { (_, indices) -> indices.any { streams[it].torrent == null } }
        return web + torrentOnly
    }

    /** Streams without a provider share one group, named "Server n" by [unnamed]. */
    fun group(streams: List<MediaStream>, unnamed: (Int) -> String): List<Server> {
        var unnamedCount = 0
        return indexed(streams).map { (name, indices) ->
            Server(name ?: unnamed(++unnamedCount), indices.map(streams::get))
        }
    }

    /** "Release name · HLS · SUB · ja": the source's own line first, when it has one. */
    fun describe(stream: MediaStream): String = listOfNotNull(
        stream.detail ?: stream.quality,
        stream.container.name.takeIf { name ->
            stream.container != StreamContainer.UNKNOWN && stream.detail?.contains(name, ignoreCase = true) != true
        },
        stream.kind.raw.uppercase().takeIf { stream.kind != StreamKind.UNKNOWN },
        stream.audioLang,
    ).joinToString(" · ")

    /** What a stream row shows besides its quality, read from the stream and its add-on's text. */
    data class Facts(
        /** Flag emoji the add-on lists for its audio ("🇬🇧 🇮🇹"). */
        val flags: String?,
        val audioLang: String?,
        val sizeBytes: Long?,
        val seeders: Int?,
        /** The add-on's own line (release name), without the TorBox prefix the chip already shows. */
        val release: String?,
    )

    fun facts(stream: MediaStream): Facts {
        val text = listOfNotNull(stream.detail, stream.file?.filename).joinToString(" ")
        return Facts(
            flags = flags(text),
            audioLang = stream.audioLang,
            sizeBytes = stream.file?.videoSize?.takeIf { it > 0 } ?: TorrentMagnet.sizeBytes(text),
            seeders = stream.offerTorrent?.seeders ?: TorrentMagnet.seeders(text),
            release = stream.detail?.removePrefix("${TorBoxApi.DEBRID_CODE} ⚡")?.removePrefix(" · ")?.ifBlank { null },
        )
    }

    /** Regional-indicator pairs (flag emoji) in [text], each once, in order; null when there are none. */
    fun flags(text: String): String? {
        val found = mutableListOf<String>()
        var pending: Int? = null
        var offset = 0
        while (offset < text.length) {
            val cp = text.codePointAt(offset)
            offset += Character.charCount(cp)
            if (cp !in 0x1F1E6..0x1F1FF) {
                pending = null
                continue
            }
            val first = pending
            if (first == null) {
                pending = cp
            } else {
                val flag = String(Character.toChars(first)) + String(Character.toChars(cp))
                if (flag !in found) found += flag
                pending = null
            }
        }
        return found.joinToString(" ").ifEmpty { null }
    }
}
