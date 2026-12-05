package mihon.feature.media.jellyfin

import eu.kanade.tachiyomi.ui.player.PlaybackEvent
import kotlinx.coroutines.channels.Channel
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import mihon.feature.media.core.CinemetaMeta
import mihon.feature.media.core.EpisodeExtra
import mihon.feature.media.core.MediaStream
import mihon.feature.media.runtime.MediaDetail
import mihon.feature.media.runtime.MediaEpisode
import mihon.feature.media.runtime.MediaItem
import mihon.feature.media.runtime.MediaOptions
import mihon.feature.media.runtime.MediaProvider
import mihon.feature.media.runtime.MediaSourceInfo
import java.time.Instant
import java.util.concurrent.ConcurrentHashMap

/**
 * One server account as a media source: titles are Jellyfin item ids (a Movie or a Series), episodes are Episode item
 * ids, a movie is its own single episode. Episodes carry the server's watch state (`serverPositionMs`,
 * `serverPlayed`), which [mihon.feature.media.ui.detail.MediaSync] merges into the stored rows.
 */
class JellyfinProvider(private val servers: JellyfinServers, val sourceId: Long) : MediaProvider {

    private val record get() = servers.record(sourceId)

    override val name: String get() = record?.name ?: "Media server"

    override val info: MediaSourceInfo
        get() = MediaSourceInfo(
            name = name,
            lang = "",
            baseUrl = record?.url,
            logo = null,
            type = listOf("movie", "series"),
            version = null,
            raw = JsonObject(emptyMap()),
        )

    private val details = ConcurrentHashMap<String, JellyfinDetails>()

    /** The play session and first version per item, from the last stream lookup, for playback reports. */
    private val sessions = ConcurrentHashMap<String, Pair<String?, String>>()

    override suspend fun getDetail(url: String, options: MediaOptions): MediaDetail {
        val client = servers.client(sourceId)
        val item = client.item(url)
        val d = JellyfinParser.details(client.base, item) ?: throw JellyfinException.Http(404)
        details[url] = d
        val episodes = when (d.kind) {
            JellyfinKind.TV -> client.episodes(url)
            JellyfinKind.MOVIE -> listOfNotNull(JellyfinParser.movieEpisode(item))
        }
        return detail(url, d, episodes)
    }

    override suspend fun episodesOf(url: String, options: MediaOptions): List<MediaEpisode> = emptyList()

    override suspend fun getVideoSources(episodeUrl: String, options: MediaOptions): List<MediaStream> {
        val client = servers.client(sourceId)
        val info = client.playbackInfo(episodeUrl)
        info.streams.firstOrNull()?.let { sessions[episodeUrl] = info.playSessionId to it.mediaSourceId }
        val headers = client.headers()
        return info.streams.map { it.toMediaStream(headers) }
    }

    /** The show page's Cast and Details tabs, from the server (no other host is asked). */
    fun showMeta(url: String): CinemetaMeta? {
        val d = details[url] ?: return null
        return CinemetaMeta(
            imdbId = d.externalIds["imdb"].orEmpty(),
            cast = d.cast.map { it.name },
            directors = listOfNotNull(d.director),
            writers = emptyList(),
            genres = d.genres,
            imdbRating = d.rating,
            runtime = d.runtimeMinutes?.let { "$it min" },
            releaseInfo = d.year?.toString(),
            country = null,
            awards = null,
            background = d.backdropUrl,
            videos = emptyMap<Pair<Int, Int>, EpisodeExtra>(),
        )
    }

    fun webUrl(url: String): String? = record?.let { "${it.url}/web/#/details?id=$url" }

    fun report(itemId: String, positionMs: Long): JellyfinReport {
        val (session, source) = sessions[itemId] ?: (null to itemId)
        return JellyfinReport(itemId, source, session, positionMs)
    }

    companion object {
        fun detail(url: String, d: JellyfinDetails, episodes: List<JellyfinEpisode>): MediaDetail = MediaDetail(
            item = MediaItem(
                id = url,
                title = d.title,
                url = url,
                cover = d.posterUrl,
                englishTitle = null,
                type = if (d.kind == JellyfinKind.MOVIE) "movie" else "series",
                year = d.year,
                genres = d.genres,
                subCount = null,
                dubCount = null,
                raw = JsonObject(emptyMap()),
            ),
            description = d.description,
            status = d.status,
            genres = d.genres,
            studios = listOfNotNull(d.studio),
            episodes = episodes.map(::episode),
            malId = null,
            anilistId = null,
            tmdbId = d.externalIds["tmdb"]?.toLongOrNull(),
            tmdbIsTv = d.kind == JellyfinKind.TV,
            raw = buildJsonObject {
                d.backdropUrl?.let { put("backdrop", it) }
                d.externalIds["imdb"]?.let { put("imdbId", it) }
                d.externalIds["tvdb"]?.let { put("tvdbId", it) }
            },
        )

        fun episode(e: JellyfinEpisode): MediaEpisode = MediaEpisode(
            id = e.url,
            number = e.number,
            title = e.title,
            url = e.url,
            thumbnail = e.stillUrl,
            raw = buildJsonObject {
                e.season?.let { put("season", it) }
                e.airDateMs?.let { put("airDate", Instant.ofEpochMilli(it).toString()) }
                e.durationMs?.let { put("duration", it / 1000.0) }
                e.summary?.let { put("description", it) }
                put(SERVER_POSITION, e.positionMs)
                put(SERVER_PLAYED, e.played)
            },
        )

        const val SERVER_POSITION = "serverPositionMs"
        const val SERVER_PLAYED = "serverPlayed"
    }
}

/**
 * The server side of one player session: Playing when an episode starts reporting, Progress on every progress write
 * and pause, Stopped on close or when another episode starts, PlayedItems at the watched line. The player calls none of
 * this in incognito. Reports run in order in the background and never reach the player when they fail.
 */
class JellyfinPlayerHooks(private val servers: JellyfinServers, private val provider: JellyfinProvider) {
    private val queue = Channel<suspend () -> Unit>(Channel.UNLIMITED)
    private var current: String? = null
    private var lastPosition = 0L

    init {
        servers.background {
            for (job in queue) runCatching { job() }
        }
    }

    private fun send(block: suspend (JellyfinClient) -> Unit) {
        queue.trySend { block(servers.client(provider.sourceId)) }
    }

    @Synchronized
    fun onProgress(itemId: String, positionMs: Long, paused: Boolean = false) {
        val previous = current
        if (previous != itemId) {
            if (previous != null) {
                val stopped = provider.report(previous, lastPosition)
                send { it.reportStopped(stopped) }
            }
            val start = provider.report(itemId, positionMs)
            send { it.reportPlaying(start) }
            current = itemId
        }
        lastPosition = positionMs
        val report = provider.report(itemId, positionMs)
        send { it.reportProgress(report, paused) }
    }

    @Synchronized
    fun onPlayback(itemId: String, event: PlaybackEvent, positionMs: Long) {
        when (event) {
            PlaybackEvent.PLAY -> onProgress(itemId, positionMs)
            PlaybackEvent.PAUSE -> onProgress(itemId, positionMs, paused = true)
            PlaybackEvent.CLOSE -> {
                current?.let { item ->
                    val stopped = provider.report(item, if (item == itemId) positionMs else lastPosition)
                    send { it.reportStopped(stopped) }
                }
                current = null
            }
        }
    }

    fun onWatched(itemId: String) {
        send { it.setPlayed(itemId, true) }
    }
}
