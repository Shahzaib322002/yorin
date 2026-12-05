package mihon.feature.media.ui.detail

import eu.kanade.tachiyomi.ui.player.LiveSources
import eu.kanade.tachiyomi.ui.player.PlaybackEvent
import eu.kanade.tachiyomi.ui.player.PlaybackSession
import eu.kanade.tachiyomi.ui.player.PlayerEpisode
import eu.kanade.tachiyomi.ui.player.PlayerMediaKind
import eu.kanade.tachiyomi.ui.player.PlayerNotice
import eu.kanade.tachiyomi.ui.player.PlayerTitlePage
import eu.kanade.tachiyomi.ui.player.SourceSwitch
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.SubDubChoice
import mihon.feature.media.torrent.TorrentStatus
import mihon.feature.media.ui.library.MediaLibraryGrouping
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaKind
import shiori.domain.media.repository.MediaEpisodeRepository

/** Per-title subtitle and audio language: what was stored, and where new picks go. */
class TrackMemory(
    val subtitle: String? = null,
    val audio: String? = null,
    val onSubtitle: (String) -> Unit = {},
    val onAudio: (String) -> Unit = {},
)

/** Turns stored episodes into a [PlaybackSession] whose hooks write the media database. */
object MediaPlayback {

    fun playerKind(kind: MediaKind): PlayerMediaKind = when (kind) {
        MediaKind.TV -> PlayerMediaKind.TV
        MediaKind.MOVIE -> PlayerMediaKind.MOVIE
        MediaKind.ANIME, MediaKind.OTHER -> PlayerMediaKind.ANIME
    }

    fun playerEpisode(episode: MediaEpisode, fallbackStill: String? = null): PlayerEpisode = PlayerEpisode(
        id = episode.id.toString(),
        number = episode.episodeNumber,
        title = episode.name.takeIf { it.isNotBlank() },
        still = episode.previewUrl ?: fallbackStill,
        season = episode.seasonNumber.takeIf { it > 0 }?.toInt(),
        filler = episode.filler,
        positionMs = episode.positionMs,
        durationMs = episode.durationMs,
        seen = episode.seen,
    )

    /** [requested] if given, else where the user left off, else the first episode. */
    fun startEpisode(ordered: List<MediaEpisode>, requested: Long? = null): MediaEpisode? =
        ordered.firstOrNull { it.id == requested }
            ?: MediaLibraryGrouping.resumeEpisode(ordered)
            ?: ordered.firstOrNull { !it.seen }
            ?: ordered.firstOrNull()

    fun streamKind(category: String?): StreamKind? = when (category) {
        "sub" -> StreamKind.SUB
        "dub" -> StreamKind.DUB
        else -> null
    }

    /**
     * @param resolve the source's `getVideoSources(episodeUrl, {category})`.
     * @param downloaded the finished download of an episode, which then plays first and without the network; the
     *   source's streams become its fallback.
     * @param fallback more streams once every stream has failed (other add-ons that have the episode).
     * @param chosen a stream picked in the source picker; it is tried first for the start episode.
     * @param onStreamChosen remembers the label and kind the user ends up on for this title.
     * @param onEpisodeWatched runs after the episode is stored as watched (tracker updates).
     * @param onPlayback play / pause / close of a stored episode, for scrobbling trackers.
     * @param onProgressWritten after each progress write (media servers report it back).
     * @param live the providers still answering after [resolve] returned (see [PlaybackSession.live]).
     */
    fun session(
        media: Media,
        episodes: List<MediaEpisode>,
        startEpisodeId: Long?,
        repository: MediaEpisodeRepository,
        resolve: suspend (episodeUrl: String, category: String?) -> List<MediaStream>,
        category: String?,
        rememberedLabel: String?,
        malId: Int?,
        incognito: Boolean,
        chosen: MediaStream? = null,
        onStreamChosen: (MediaStream) -> Unit = {},
        imdbId: String? = null,
        memory: TrackMemory = TrackMemory(),
        onEpisodeWatched: suspend (MediaEpisode) -> Unit = {},
        onPlayback: (MediaEpisode, PlaybackEvent, Long, Long) -> Unit = { _, _, _, _ -> },
        onProgressWritten: (MediaEpisode, Long) -> Unit = { _, _ -> },
        notices: Flow<PlayerNotice?> = flowOf(null),
        onNoticeAction: suspend (PlayerNotice) -> Unit = {},
        onNoticeDismiss: (PlayerNotice) -> Unit = {},
        now: () -> Long = System::currentTimeMillis,
        downloaded: suspend (episodeId: Long) -> MediaStream? = { null },
        fallback: suspend (episodeUrl: String, category: String?) -> List<MediaStream> = { _, _ -> emptyList() },
        offersSubAndDub: Boolean = false,
        onKindChosen: (StreamKind) -> Unit = {},
        sourceSwitch: SourceSwitch? = null,
        onStreamClosed: (MediaStream) -> Unit = {},
        torrentStatus: (MediaStream) -> Flow<TorrentStatus?> = { flowOf(null) },
        torrentFreeSpace: () -> Long? = { null },
        onClose: () -> Unit = {},
        startOffer: (suspend (PlayerEpisode, MediaStream) -> MediaStream)? = null,
        torrentWarningSeen: () -> Boolean = { true },
        acceptTorrentWarning: () -> Unit = {},
        live: ((episodeUrl: String, category: String?) -> Flow<LiveSources>)? = null,
        onlySource: String? = null,
        onSourceUnavailable: (episodeId: Long, source: String, missing: Boolean) -> Unit = { _, _, _ -> },
        logoUrl: String? = null,
    ): PlaybackSession {
        val ordered = MediaLibraryGrouping.ordered(episodes)
        val start = startEpisode(ordered, startEpisodeId) ?: error("No episodes")
        val urls = ordered.associate { it.id.toString() to it.url }
        val byId = ordered.associateBy { it.id.toString() }
        // Progress writes after the watched threshold must not clear `seen` again.
        val watched = ordered.filter { it.seen }.mapTo(mutableSetOf()) { it.id.toString() }
        val positions = ordered.associate { it.id.toString() to (it.positionMs to it.durationMs) }.toMutableMap()
        var pinned = chosen
        val preferred = streamKind(category)

        // The kind goes to the source both ways: as the category, and in the episode address for sources that read it
        // from there (`example://sub/…`).
        suspend fun streamsFor(episode: PlayerEpisode, kind: StreamKind?): List<MediaStream> {
            val first = pinned?.takeIf { episode.id == start.id.toString() }
            pinned = null
            val local = downloaded(episode.id.toLong())
            val url = SubDubChoice.episodeUrl(urls.getValue(episode.id), kind)
            val streams = if (local != null) listOf(local) else resolve(url, SubDubChoice.category(kind))
            // A picked torrent isn't listed a second time as one to start.
            return if (first == null) {
                streams
            } else {
                listOf(first) + streams.filterNot { it.url == first.url || it.sameTorrent(first) }
            }
        }
        return PlaybackSession(
            mediaId = media.id.toString(),
            title = media.title,
            kind = playerKind(media.kind),
            episodes = ordered.map { playerEpisode(it) },
            startEpisodeId = start.id.toString(),
            resolve = { episode -> streamsFor(episode, preferred) },
            resolveKind = { episode, kind -> streamsFor(episode, kind) },
            offersSubAndDub = offersSubAndDub,
            onKindChosen = onKindChosen,
            fallback = { episode ->
                val url = urls.getValue(episode.id)
                val online = if (downloaded(episode.id.toLong()) !=
                    null
                ) {
                    orEmpty { resolve(url, category) }
                } else {
                    emptyList()
                }
                online + orEmpty { fallback(url, category) }
            },
            onProgress = { episode, position, duration ->
                positions[episode.id] = position to duration
                repository.updateProgress(episode.id.toLong(), episode.id in watched, position, duration)
                byId[episode.id]?.let { onProgressWritten(it, position) }
            },
            onWatched = { episode ->
                watched += episode.id
                val (position, duration) = positions[episode.id] ?: (episode.positionMs to episode.durationMs)
                repository.updateProgress(episode.id.toLong(), true, position, duration)
                byId[episode.id]?.let { onEpisodeWatched(it) }
            },
            onHistory = { episode -> repository.upsertHistory(episode.id.toLong(), now(), 0) },
            onPlayback = { episode, event, position, duration ->
                byId[episode.id]?.let { onPlayback(it, event, position, duration) }
            },
            onStreamChosen = { _, stream -> onStreamChosen(stream) },
            onSubtitleChosen = memory.onSubtitle,
            onAudioChosen = memory.onAudio,
            malId = malId,
            titlePage = PlayerTitlePage(media.sourceId, media.url, media.title, media.thumbnailUrl),
            imdbId = imdbId,
            rememberedSubtitle = memory.subtitle?.takeIf { it.isNotBlank() },
            rememberedAudio = memory.audio?.takeIf { it.isNotBlank() },
            preferredKind = streamKind(category),
            rememberedLabel = rememberedLabel?.takeIf { it.isNotBlank() },
            incognito = incognito,
            posterUrl = media.thumbnailUrl,
            backdropUrl = media.backgroundUrl,
            logoUrl = logoUrl,
            description = media.description,
            notices = notices,
            onNoticeAction = onNoticeAction,
            onNoticeDismiss = onNoticeDismiss,
            sourceSwitch = sourceSwitch,
            onStreamClosed = onStreamClosed,
            torrentStatus = torrentStatus,
            torrentFreeSpace = torrentFreeSpace,
            onClose = onClose,
            startOffer = startOffer,
            torrentWarningSeen = torrentWarningSeen,
            acceptTorrentWarning = acceptTorrentWarning,
            live = live?.let { follow ->
                { episode, kind ->
                    follow(SubDubChoice.episodeUrl(urls.getValue(episode.id), kind), SubDubChoice.category(kind))
                }
            },
            onlySource = onlySource,
            onSourceUnavailable = { episode, source, missing ->
                onSourceUnavailable(episode.id.toLong(), source, missing)
            },
        )
    }

    /** One failing fallback must not hide the other's streams. */
    private suspend fun orEmpty(block: suspend () -> List<MediaStream>): List<MediaStream> = try {
        block()
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        emptyList()
    }
}

private fun MediaStream.sameTorrent(other: MediaStream): Boolean {
    val mine = torrent ?: return false
    val theirs = other.torrent ?: return false
    return mine.infoHash == theirs.infoHash && mine.fileIdx == theirs.fileIdx
}
