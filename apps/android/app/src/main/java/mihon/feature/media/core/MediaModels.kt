package mihon.feature.media.core

/** How a stream is packaged. `UNKNOWN` streams are still tried; only MKV needs a dedicated engine. */
enum class StreamContainer(val raw: String) {
    HLS("hls"),
    MP4("mp4"),
    MKV("mkv"),
    UNKNOWN("unknown"),
    ;

    companion object {
        /**
         * Guesses the container from the URL path (query and fragment ignored): the last path segment's extension
         * first, then any `.m3u8` anywhere in the path.
         */
        fun sniff(url: String): StreamContainer {
            val path = urlPath(url).lowercase()
            val last = path.substringAfterLast('/')
            if ('.' in last) {
                when (last.substringAfterLast('.')) {
                    "m3u8", "m3u" -> return HLS
                    "mp4", "m4v", "mov" -> return MP4
                    "mkv" -> return MKV
                }
            }
            return if (".m3u8" in path) HLS else UNKNOWN
        }

        /** The path part of a URL string without query, fragment, scheme or host. Empty when there is no path. */
        internal fun urlPath(url: String): String {
            var rest = url
            val cut = rest.indexOfFirst { it == '?' || it == '#' }
            if (cut >= 0) rest = rest.substring(0, cut)
            val scheme = rest.indexOf("://")
            if (scheme < 0) return rest
            rest = rest.substring(scheme + 3)
            val slash = rest.indexOf('/')
            return if (slash < 0) "" else rest.substring(slash)
        }
    }
}

/** Which audio a stream carries, as the source labels it. */
enum class StreamKind(val raw: String) {
    SUB("sub"),
    DUB("dub"),
    RAW("raw"),
    UNKNOWN("unknown"),
    ;

    companion object {
        fun from(raw: String?): StreamKind = entries.firstOrNull { it.raw == raw?.lowercase() } ?: UNKNOWN
    }
}

/** A subtitle track offered alongside a stream (or found by an add-on). [lang] is the provider's code, if any. */
data class SubtitleRef(
    val url: String,
    val label: String,
    val lang: String? = null,
)

/** An audio track served apart from the video (Aniyomi `Video.audioTracks`), offered in the player's Audio menu. */
data class AudioTrackRef(
    val url: String,
    val label: String,
    val lang: String? = null,
)

/**
 * A stream its source finds only when it plays: an Aniyomi hoster whose videos weren't listed in time, or a video
 * not resolved yet. [ref] is the source's own; [sourceId] finds the source that resolves it.
 */
data class PendingRef(val sourceId: Long, val ref: String)

/** The kinds of skippable interval AniSkip (and sources) report. */
enum class SkipType(val raw: String) {
    OP("op"),
    ED("ed"),
    MIXED_OP("mixed-op"),
    MIXED_ED("mixed-ed"),
    RECAP("recap"),
    ;

    companion object {
        fun fromRaw(raw: String?): SkipType? = entries.firstOrNull { it.raw == raw }
    }
}

/** One skippable interval, in milliseconds. */
data class SkipSegment(
    val type: SkipType,
    val startMs: Long,
    val endMs: Long,
)

/** One playable stream returned by a media source's `getVideoSources`. [container] defaults to a guess from the URL. */
data class MediaStream(
    val url: String,
    val quality: String? = null,
    val label: String? = null,
    val container: StreamContainer = StreamContainer.sniff(url),
    val headers: Map<String, String> = emptyMap(),
    val kind: StreamKind = StreamKind.UNKNOWN,
    val audioLang: String? = null,
    val subtitles: List<SubtitleRef> = emptyList(),
    val audioTracks: List<AudioTrackRef> = emptyList(),
    val skips: List<SkipSegment> = emptyList(),
    /** What the stream says about its file, for subtitle add-ons that match releases. */
    val file: VideoFileHints? = null,
    /** The source's own line about this stream (release name, size), shown in the picker. */
    val detail: String? = null,
    /** Streams of one release group: the next episode prefers the group the user is watching. */
    val bingeGroup: String? = null,
    /** Set on a downloaded copy: the player reads it from the download cache instead of the network. */
    val downloadId: String? = null,
    /**
     * Set on a torrent stream. In a [StreamOffer] its [url] only identifies it ([TorrentMagnet.identity]); once
     * started, [url] is the loopback address the torrent engine serves the file at.
     */
    val torrent: TorrentRef? = null,
    /**
     * Set on a torrent a debrid service (TorBox) has cached. In a [StreamOffer] its [url] is a `yorin-torbox://`
     * placeholder; once its link was fetched, [url] is the service's HTTPS link. Never peer to peer.
     */
    val debrid: DebridRef? = null,
    /** From a Nuvio or SkyStream plugin: never the automatic first pick while an add-on or source has a stream. */
    val plugin: Boolean = false,
    /** Set on a stream resolved when it plays; in a [StreamOffer] its [url] is a `yorin-pending:` placeholder. */
    val pending: PendingRef? = null,
)

/** A stream's file name, size and OpenSubtitles hash, when its source knows them. */
data class VideoFileHints(
    val filename: String? = null,
    val videoSize: Long? = null,
    val videoHash: String? = null,
)
