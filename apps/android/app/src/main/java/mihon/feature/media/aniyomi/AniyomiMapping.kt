package mihon.feature.media.aniyomi

import eu.kanade.tachiyomi.animesource.model.ChapterType
import eu.kanade.tachiyomi.animesource.model.SAnime
import eu.kanade.tachiyomi.animesource.model.SEpisode
import eu.kanade.tachiyomi.animesource.model.Video
import kotlinx.serialization.json.JsonObject
import mihon.feature.media.core.AudioTrackRef
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.SkipSegment
import mihon.feature.media.core.SkipType
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.SubtitleRef
import mihon.feature.media.core.TorrentMagnet
import mihon.feature.media.runtime.MediaDetail
import mihon.feature.media.runtime.MediaEpisode
import mihon.feature.media.runtime.MediaItem
import okhttp3.Headers
import kotlin.math.roundToLong

/** Aniyomi's models as the media runtime's. A title's and an episode's URL are the source's own relative URLs. */
object AniyomiMapping {

    private val EMPTY = JsonObject(emptyMap())
    private val RESOLUTION = Regex("""(\d{3,4})[pP]""")

    fun item(anime: SAnime): MediaItem = MediaItem(
        id = anime.url,
        title = anime.title,
        url = anime.url,
        cover = anime.thumbnail_url?.takeIf(String::isNotBlank),
        englishTitle = null,
        type = null,
        year = null,
        genres = genres(anime),
        subCount = null,
        dubCount = null,
        raw = EMPTY,
    )

    fun detail(anime: SAnime, episodes: List<SEpisode>): MediaDetail = MediaDetail(
        item = item(anime),
        description = anime.description?.takeIf(String::isNotBlank),
        status = status(anime.status),
        genres = genres(anime),
        studios = listOfNotNull(anime.author?.takeIf(String::isNotBlank)),
        episodes = episodes(episodes),
        malId = null,
        anilistId = null,
        tmdbId = null,
        tmdbIsTv = null,
        raw = EMPTY,
    )

    /** Aniyomi lists the newest episode first; the runtime wants them in order, numbered from 1 when unknown. */
    fun episodes(episodes: List<SEpisode>): List<MediaEpisode> = episodes.asReversed().mapIndexed { index, episode ->
        MediaEpisode(
            id = episode.url,
            number = episode.episode_number.takeIf { it >= 0f }?.toDouble() ?: (index + 1).toDouble(),
            title = episode.name.takeIf(String::isNotBlank),
            url = episode.url,
            thumbnail = episode.preview_url?.takeIf(String::isNotBlank),
            raw = EMPTY,
        )
    }

    fun stream(video: Video, fallbackHeaders: Headers?, hosterName: String? = null): MediaStream? {
        val url = video.videoUrl.takeIf { it.isNotBlank() && it != "null" } ?: return null
        val title = video.videoTitle.ifBlank { null }
        val torrent = AniyomiTorrents.torrentOf(url)
        val stream = MediaStream(
            url = url,
            quality = video.resolution?.let { "${it}p" } ?: title?.let { RESOLUTION.find(it)?.value?.lowercase() },
            label = label(hosterName, title),
            container = StreamContainer.sniff(url),
            headers = (video.headers ?: fallbackHeaders)?.toMap().orEmpty(),
            subtitles = video.subtitleTracks.map { SubtitleRef(url = it.url, label = it.lang.ifBlank { "Subtitles" }) },
            audioTracks = video.audioTracks.mapIndexed { i, track ->
                AudioTrackRef(url = track.url, label = track.lang.ifBlank { "Audio ${i + 1}" })
            },
            skips = video.timestamps.mapNotNull { stamp ->
                val type = when (stamp.type) {
                    ChapterType.Opening, ChapterType.MixedOp -> SkipType.OP
                    ChapterType.Ending -> SkipType.ED
                    else -> return@mapNotNull null
                }
                SkipSegment(type, (stamp.start * 1000).roundToLong(), (stamp.end * 1000).roundToLong())
            },
        )
        val (ref, file) = torrent ?: return stream
        // A P2P offer: its URL only identifies it until the torrent engine serves it.
        return stream.copy(
            url = TorrentMagnet.identity(ref.infoHash, ref.fileIdx),
            container = file?.filename?.let { StreamContainer.sniff("https://file/$it") } ?: StreamContainer.UNKNOWN,
            headers = emptyMap(),
            file = file,
            torrent = ref,
        )
    }

    /** "Hoster · video title", without Aniyomi's placeholder hoster name. */
    fun label(hosterName: String?, title: String? = null): String? =
        listOfNotNull(hosterName?.takeIf { it != NO_HOSTER }, title).distinct().joinToString(" · ").ifBlank { null }

    fun anime(url: String): SAnime = SAnime.create().also {
        it.url = url
        it.title = ""
    }

    /**
     * [details] copied over [base] (a copy of it is returned). A source's details object may leave its lateinit url
     * and title unset; those keep [base]'s values. Blank strings and nulls don't overwrite what [base] has.
     */
    fun merged(base: SAnime, details: SAnime): SAnime = base.copy().also { out ->
        runCatching { details.url }.getOrNull()?.takeIf { it.isNotBlank() }?.let { out.url = it }
        runCatching { details.title }.getOrNull()?.takeIf { it.isNotBlank() }?.let { out.title = it }
        details.artist?.let { out.artist = it }
        details.author?.let { out.author = it }
        details.description?.let { out.description = it }
        details.genre?.let { out.genre = it }
        details.thumbnail_url?.let { out.thumbnail_url = it }
        details.background_url?.let { out.background_url = it }
        if (details.status != SAnime.UNKNOWN) out.status = details.status
        out.update_strategy = details.update_strategy
        out.fetch_type = details.fetch_type
        out.season_number = details.season_number
        out.initialized = true
    }

    fun episode(url: String): SEpisode = SEpisode.create().also {
        it.url = url
        it.name = ""
    }

    private fun genres(anime: SAnime): List<String> =
        anime.genre?.split(",")?.map(String::trim)?.filter(String::isNotEmpty).orEmpty()

    private fun status(status: Int): String? = when (status) {
        SAnime.ONGOING -> "Ongoing"
        SAnime.COMPLETED -> "Completed"
        SAnime.LICENSED -> "Licensed"
        SAnime.PUBLISHING_FINISHED -> "Finished"
        SAnime.CANCELLED -> "Cancelled"
        SAnime.ON_HIATUS -> "On hiatus"
        else -> null
    }

    private const val NO_HOSTER = "no_hoster_list"
}
