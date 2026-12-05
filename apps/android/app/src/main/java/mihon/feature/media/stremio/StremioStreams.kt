package mihon.feature.media.stremio

import mihon.feature.media.core.MediaLanguage
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.StreamLink
import mihon.feature.media.core.StreamOffer
import mihon.feature.media.core.StreamRanker
import mihon.feature.media.core.SubtitleRef
import mihon.feature.media.core.TorrentMagnet
import mihon.feature.media.core.TorrentRef
import mihon.feature.media.core.VideoFileHints

/**
 * Turns an add-on's streams into what the app can use:
 * - `url`: played, labelled with the add-on's name so the picker groups by add-on and the player remembers it;
 *   `proxyHeaders.request` become the player's request headers; `notWebReady` doesn't matter to ExoPlayer.
 * - `ytId`: a trailer link that opens YouTube.
 * - `externalUrl`: a link opened outside the app.
 * - `infoHash` or a `magnet:` url: counted in [StreamOffer.hiddenTorrents] and, when the hash is valid, kept in
 *   [StreamOffer.torrents] (best quality, then most seeders, first). Only the picker lists them, and only when the
 *   user turned torrent streaming on; nothing here starts one.
 */
object StremioStreams {

    private val QUALITY =
        Regex("\\b(4320p|2160p|4k|uhd|1440p|1080p|720p|576p|480p|360p|240p)\\b", RegexOption.IGNORE_CASE)

    fun offer(addonName: String, streams: List<StremioStream>): StreamOffer {
        val playable = mutableListOf<MediaStream>()
        val links = mutableListOf<StreamLink>()
        val torrents = mutableListOf<MediaStream>()
        var torrentCount = 0
        streams.forEach { stream ->
            val url = stream.url
            when {
                url != null && url.isPlayableUrl() -> playable += play(addonName, stream, url)
                stream.ytId != null -> links += StreamLink(
                    title = stream.title ?: stream.name ?: "Trailer",
                    source = addonName,
                    url = "https://www.youtube.com/watch?v=${stream.ytId}",
                    trailer = true,
                )
                stream.externalUrl != null -> links += StreamLink(
                    title = stream.title ?: stream.name ?: stream.externalUrl,
                    source = addonName,
                    url = stream.externalUrl,
                    trailer = false,
                )
                stream.infoHash != null || url?.startsWith("magnet:", ignoreCase = true) == true -> {
                    torrentCount++
                    torrent(addonName, stream)?.let(torrents::add)
                }
            }
        }
        // Grouped by add-on already; within it the picker's second step reads best quality first.
        val ordered = playable.withIndex()
            .sortedWith(compareBy({ -(StreamRanker.qualityHeight(it.value.quality) ?: 0) }, { it.index }))
            .map { it.value }
        // One add-on can list the same file twice (indexer aggregators do); the pickers key rows by URL.
        val orderedTorrents = torrents.sortedWith(
            compareBy({ -(StreamRanker.qualityHeight(it.quality) ?: 0) }, { -(it.torrent?.seeders ?: -1) }),
        ).distinctBy { it.url }
        return StreamOffer(ordered, links, torrentCount - (torrents.size - orderedTorrents.size), orderedTorrents)
    }

    /** A torrent stream for the picker; null when its info hash isn't one. */
    fun torrent(addonName: String, stream: StremioStream): MediaStream? {
        val magnet = stream.url?.takeIf { it.startsWith("magnet:", ignoreCase = true) }
        val hash = stream.infoHash?.let(TorrentMagnet::infoHash) ?: magnet?.let(TorrentMagnet::hashOfMagnet)
            ?: return null
        val fileIdx = stream.fileIdx?.takeIf { it >= 0 }
        // A magnet's own trackers, as `tracker:` sources.
        val sources = stream.sources + magnet?.let(TorrentMagnet::trackersOfMagnet).orEmpty().map { "tracker:$it" }
        val text = listOfNotNull(stream.name, stream.title, stream.description).joinToString(" ")
        val played = play(addonName, stream, TorrentMagnet.identity(hash, fileIdx))
        val hints = played.file ?: VideoFileHints()
        return played.copy(
            container = StreamContainer.sniff("https://file/${stream.filename.orEmpty()}"),
            bingeGroup = null,
            file = hints.copy(videoSize = hints.videoSize ?: TorrentMagnet.sizeBytes(text)),
            torrent = TorrentRef(hash, fileIdx, sources, TorrentMagnet.seeders(text)),
        )
    }

    private fun String.isPlayableUrl() = startsWith("http://", true) || startsWith("https://", true)

    private fun play(addonName: String, stream: StremioStream, url: String): MediaStream {
        val text = listOfNotNull(stream.name, stream.title, stream.description, stream.filename).joinToString(" ")
        return MediaStream(
            url = url,
            quality = quality(text),
            label = addonName,
            container = container(url, stream.filename),
            headers = stream.headers,
            subtitles = stream.subtitles.map { subtitleRef(it) },
            file = VideoFileHints(stream.filename, stream.videoSize, stream.videoHash).takeUnless {
                it.filename == null && it.videoSize == null && it.videoHash == null
            },
            detail = detail(stream),
            bingeGroup = stream.bingeGroup,
        )
    }

    /** "1080p" from a stream's name or title ("4k" reads as 2160p); null when none says. */
    fun quality(text: String): String? {
        val match = QUALITY.find(text)?.value?.lowercase() ?: return null
        return when (match) {
            "4k", "uhd" -> "2160p"
            else -> match
        }
    }

    /** From the URL, else the file name the add-on gave. */
    fun container(url: String, filename: String?): StreamContainer {
        val fromUrl = StreamContainer.sniff(url)
        if (fromUrl != StreamContainer.UNKNOWN || filename == null) return fromUrl
        return StreamContainer.sniff("https://file/$filename")
    }

    /** One quiet line: the stream's title (first line) or name, whitespace folded. */
    private fun detail(stream: StremioStream): String? {
        val text = stream.title ?: stream.description ?: stream.name ?: return null
        return text.lines().map(String::trim).filter(String::isNotEmpty).joinToString(" · ").ifBlank { null }
    }

    fun subtitleRef(subtitle: StremioSubtitle): SubtitleRef =
        SubtitleRef(subtitle.url, MediaLanguage.displayName(subtitle.lang), subtitle.lang)

    /**
     * For the next episode: the stream of the same binge group goes first, so autoplay stays on the same release
     * (same add-on, same quality). Order is otherwise unchanged.
     */
    fun preferGroup(streams: List<MediaStream>, bingeGroup: String?): List<MediaStream> {
        if (bingeGroup == null) return streams
        val (same, rest) = streams.partition { it.bingeGroup == bingeGroup }
        return same + rest
    }

    /** Subtitle refs from several add-ons: duplicates dropped, repeated language names numbered ("English 2"). */
    fun subtitleRefs(subtitles: List<StremioSubtitle>): List<SubtitleRef> {
        val counts = mutableMapOf<String, Int>()
        return subtitles.distinctBy { it.url }.map { subtitle ->
            val name = MediaLanguage.displayName(subtitle.lang)
            val count = (counts[name] ?: 0) + 1
            counts[name] = count
            SubtitleRef(subtitle.url, if (count == 1) name else "$name $count", subtitle.lang)
        }
    }
}
