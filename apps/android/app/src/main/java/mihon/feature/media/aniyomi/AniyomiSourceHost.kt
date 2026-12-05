package mihon.feature.media.aniyomi

import eu.kanade.tachiyomi.animesource.AnimeCatalogueSource
import eu.kanade.tachiyomi.animesource.AnimeSource
import eu.kanade.tachiyomi.animesource.ConfigurableAnimeSource
import eu.kanade.tachiyomi.animesource.model.AnimeFilterList
import eu.kanade.tachiyomi.animesource.model.AnimesPage
import eu.kanade.tachiyomi.animesource.model.Hoster
import eu.kanade.tachiyomi.animesource.model.Video
import eu.kanade.tachiyomi.animesource.online.AnimeHttpSource
import eu.kanade.tachiyomi.animesource.online.ParsedAnimeHttpSource
import eu.kanade.tachiyomi.torrentutils.TorrentUtils
import eu.kanade.tachiyomi.torrentutils.model.TorrentFile
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.PendingRef
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.StreamOffer
import mihon.feature.media.runtime.MediaDescription
import mihon.feature.media.runtime.MediaDetail
import mihon.feature.media.runtime.MediaEpisode
import mihon.feature.media.runtime.MediaHomeRow
import mihon.feature.media.runtime.MediaItem
import mihon.feature.media.runtime.MediaOptions
import mihon.feature.media.runtime.MediaSettingDef
import mihon.feature.media.runtime.MediaSourceHost
import mihon.feature.media.runtime.MediaSourceInfo
import mihon.feature.media.runtime.SourceError
import java.net.URLEncoder

/**
 * An installed Aniyomi [AnimeSource] behind the media runtime's interface, so Browse, the title page, Where to watch,
 * the player, downloads and library updates use it like any other anime source. Its id is the extension's own source
 * id, the one Aniyomi backups store, so restored titles reconnect to it.
 */
class AniyomiSourceHost(
    val source: AnimeSource,
    val extension: AniyomiExtension.Installed,
    private val rowTitle: (String) -> String,
) : MediaSourceHost {

    override val id: Long get() = source.id
    override val key: String get() = extension.pkgName

    override val description = MediaDescription(
        mediaApi = 1,
        format = FORMAT,
        info = MediaSourceInfo(
            name = source.name,
            lang = source.lang,
            baseUrl = (source as? AnimeHttpSource)?.baseUrl,
            logo = null,
            type = listOf("anime"),
            version = extension.versionName,
            raw = JsonObject(emptyMap()),
        ),
        settings = emptyList(),
        methods = listOf("getHome", "getHomePage", "search", "getDetail", "getEpisodes", "getVideoSources"),
    )

    val isConfigurable: Boolean get() = source is ConfigurableAnimeSource

    private val catalogue get() = source as? AnimeCatalogueSource

    override suspend fun getInfo(): MediaSourceInfo = description.info

    override suspend fun getHome(options: MediaOptions): List<MediaHomeRow> = coroutineScope {
        val rows = listOfNotNull(ROW_POPULAR, ROW_LATEST.takeIf { source.supportsLatest })
        rows.map { row ->
            async {
                runCatching { MediaHomeRow(rowTitle(row), row, getHomePage(row, 1, options)) }
                    .onFailure { if (it is CancellationException) throw it }
            }
        }.awaitAll().let { results ->
            // Fail like a JS source when nothing loaded, so the error screen (and its WebView check) shows
            if (results.all { it.isFailure }) throw results.first().exceptionOrNull()!!
            results.mapNotNull { it.getOrNull() }
        }
    }

    override suspend fun getHomePage(rowId: String, page: Int, options: MediaOptions): List<MediaItem> =
        call(rowId) {
            when (rowId) {
                ROW_LATEST -> source.getLatestUpdates(page)
                else -> source.getPopularAnime(page)
            }.items()
        }

    override suspend fun search(query: String, page: Int, options: MediaOptions): List<MediaItem> =
        search(query, page, source.getFilterList())

    suspend fun search(query: String, page: Int, filters: AnimeFilterList): List<MediaItem> =
        call("search") { source.getSearchAnime(page, query, filters).items() }

    override suspend fun getDetail(url: String, options: MediaOptions): MediaDetail = call("getDetail") {
        val update = source.getAnimeEpisodeUpdate(
            AniyomiMapping.anime(url),
            emptyList(),
            fetchDetails = true,
            fetchEpisodes = true,
        )
        // Sources return a fresh SAnime from getAnimeDetails, usually without url (and sometimes title): lateinit
        // fields that throw when read. Merge it into the title we asked about, like Aniyomi does.
        AniyomiMapping.detail(AniyomiMapping.merged(AniyomiMapping.anime(url), update.anime), update.episodes)
    }

    override suspend fun episodesOf(url: String, options: MediaOptions): List<MediaEpisode> = getEpisodes(url, options)

    override suspend fun getEpisodes(url: String, options: MediaOptions): List<MediaEpisode> = call("getEpisodes") {
        val update = source.getAnimeEpisodeUpdate(
            AniyomiMapping.anime(url),
            emptyList(),
            fetchDetails = false,
            fetchEpisodes = true,
        )
        AniyomiMapping.episodes(update.episodes)
    }

    /** One episode's hosters and their video lists (index-aligned; null until a lazy hoster is asked). */
    private class Listing(val hosters: List<Hoster>, val lists: MutableList<Deferred<List<Video>>?>)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** Episode URL → its last listing, so a row picked later resolves without asking for the hosters again. */
    private val listings = object : LinkedHashMap<String, Listing>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Listing>) = size > LISTINGS_MAX
    }

    private val http get() = source as? AnimeHttpSource

    private val resolves: Boolean by lazy { http?.let(::overridesResolve) == true }

    /** Fetches the hoster list and starts every hoster's video list that isn't lazy. */
    private suspend fun listing(episodeUrl: String): Listing {
        val http = http
        val episode = AniyomiMapping.episode(episodeUrl)
        val hosters = if (http != null && !usesHosters(http)) {
            @Suppress("DEPRECATION")
            val videos = with(http) { source.getVideoList(episode).sortVideos() }
            listOf(Hoster(hosterName = NO_HOSTER, videoList = videos))
        } else {
            source.getHosterList(episode).let { list -> http?.run { list.sortHosters() } ?: list }
        }
        val lists = hosters.map { hoster -> if (hoster.lazy && hoster.videoList == null) null else load(hoster) }
        return Listing(hosters, lists.toMutableList()).also { synchronized(listings) { listings[episodeUrl] = it } }
    }

    private fun load(hoster: Hoster): Deferred<List<Video>> {
        hoster.videoList?.let { listed -> return CompletableDeferred(http?.run { listed.sortVideos() } ?: listed) }
        return scope.async {
            val videos = source.getVideoList(hoster)
            http?.run { videos.sortVideos() } ?: videos
        }
    }

    /** A hoster's videos: started now for a lazy hoster, again after a failure. */
    private suspend fun videosOf(listing: Listing, index: Int): List<Video> {
        val list = synchronized(listing) {
            val current = listing.lists[index]
            if (current == null || current.isCancelled) {
                load(listing.hosters[index]).also { listing.lists[index] = it }
            } else {
                current
            }
        }
        return list.await()
    }

    private fun needsResolving(video: Video): Boolean =
        (http != null && !video.initialized && (video.videoUrl == "null" || resolves)) ||
            AniyomiTorrents.isTorrentFile(video.videoUrl)

    /** The video's playable URL: a pre-lib-16 second call, `resolveVideo`, and a `.torrent` file read as a magnet. */
    private suspend fun resolve(video: Video): Video? {
        val http = http
        var current = video
        if (current.videoUrl == "null" && http != null) current = current.copy(videoUrl = http.getVideoUrl(current))
        if (http != null && !current.initialized && resolves) current = http.resolveVideo(current) ?: return null
        if (AniyomiTorrents.isTorrentFile(current.videoUrl)) {
            val info = TorrentUtils.getTorrentInfo(current.videoUrl, current.videoTitle)
            val file = info.files.singleOrNull() ?: TorrentFile(info.title, -1, -1, info.hash, info.trackers)
            current = current.copy(videoUrl = file.toMagnetURI())
        }
        return current
    }

    private fun placeholder(ref: AniyomiHosters.Ref, base: MediaStream?, label: String?): MediaStream {
        val url = "$PENDING_SCHEME://$id/" + URLEncoder.encode(ref.encode(), "UTF-8")
        return (base ?: MediaStream(url = url)).copy(
            url = url,
            label = label,
            container = StreamContainer.UNKNOWN,
            pending = PendingRef(id, ref.encode()),
        )
    }

    /**
     * Where to watch: the hoster rows as soon as the hoster list is in, with the videos of the hosters that answered
     * within [HOSTER_GRACE_MS] and nothing resolved yet. Torrent videos are P2P offers.
     */
    override suspend fun offer(episodeUrl: String, options: MediaOptions): StreamOffer = call("getVideoSources") {
        val listing = listing(episodeUrl)
        val lists = synchronized(listing) { listing.lists.toList() }
        val streams = AniyomiHosters.rows(listing.hosters, lists, HOSTER_GRACE_MS).flatMap { row ->
            val name = row.hoster.hosterName
            when (row) {
                is AniyomiHosters.Row.Waiting -> listOf(
                    placeholder(
                        AniyomiHosters.Ref(episodeUrl, row.index, name, null),
                        null,
                        AniyomiMapping.label(name),
                    ),
                )
                is AniyomiHosters.Row.Listed -> row.videos.mapIndexedNotNull { index, video ->
                    if (needsResolving(video)) {
                        val ref = AniyomiHosters.Ref(episodeUrl, row.index, name, index)
                        val base = AniyomiMapping.stream(video.copy(videoUrl = PENDING_SCHEME), http?.headers, name)
                        placeholder(ref, base, AniyomiMapping.label(name, video.videoTitle.ifBlank { null }))
                    } else {
                        AniyomiMapping.stream(video, http?.headers, name)
                    }
                }
            }
        }
        val (torrents, web) = streams.partition { it.torrent != null }
        val listed = torrents.distinctBy { it.url }
        StreamOffer(web.distinctBy { it.url }, hiddenTorrents = listed.size, torrents = listed)
    }

    override suspend fun resolvePending(stream: MediaStream): MediaStream = call("resolveVideo") {
        val ref = stream.pending?.ref?.let(AniyomiHosters.Ref::decode) ?: error("Not a stream of ${source.name}")
        val cached = synchronized(listings) { listings[ref.episodeUrl] }
        val listing = cached?.takeIf { AniyomiHosters.hosterIndex(it.hosters, ref) != null } ?: listing(ref.episodeUrl)
        val index = AniyomiHosters.hosterIndex(listing.hosters, ref) ?: error("${ref.hosterName} is gone")
        val videos = videosOf(listing, index)
        val candidates = ref.video?.let { listOfNotNull(videos.getOrNull(it)) } ?: AniyomiHosters.bestOrder(videos)
        val video = AniyomiHosters.firstResolved(candidates, ::resolve) ?: error("${ref.hosterName}: no video")
        val resolved = AniyomiMapping.stream(video, http?.headers, ref.hosterName) ?: error("No video URL")
        // The row's label (another provider may have renamed it) keeps the remembered source the same.
        resolved.copy(label = stream.label ?: resolved.label)
    }

    /** Every video resolved: for callers that need real URLs (downloads). */
    override suspend fun getVideoSources(episodeUrl: String, options: MediaOptions): List<MediaStream> =
        call("getVideoSources") {
            val listing = listing(episodeUrl)
            coroutineScope {
                listing.hosters.indices.map { index ->
                    async {
                        val videos = try {
                            videosOf(listing, index)
                        } catch (e: CancellationException) {
                            throw e
                        } catch (_: Exception) {
                            emptyList()
                        }
                        videos.map { video ->
                            async {
                                val ready = !needsResolving(video)
                                if (ready) video else AniyomiHosters.firstResolved(listOf(video), ::resolve)
                            }
                        }.awaitAll().mapNotNull { video ->
                            video?.let { AniyomiMapping.stream(it, http?.headers, listing.hosters[index].hosterName) }
                        }
                    }
                }.awaitAll().flatten()
            }
        }

    override suspend fun getSettings(): List<MediaSettingDef> = emptyList()

    override fun settingValues(): Map<String, JsonElement> = emptyMap()

    override suspend fun setSetting(key: String, value: JsonElement?) = Unit

    // Aniyomi sources share the app's cookie jar and send their own User-Agent
    override fun challengePassed(host: String, userAgent: String?) = Unit

    override fun close() = scope.cancel()

    private fun AnimesPage.items(): List<MediaItem> = animes.map(AniyomiMapping::item)

    private suspend fun <T> call(method: String, block: suspend () -> T): T = withContext(Dispatchers.IO) {
        try {
            block()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            throw SourceError(
                "${source.name} $method failed: ${e.message ?: e::class.simpleName}",
                e.stackTraceToString(),
            )
        }
    }

    companion object {
        const val FORMAT = "aniyomi"
        const val ROW_POPULAR = "popular"
        const val ROW_LATEST = "latest"
        private const val NO_HOSTER = "no_hoster_list"
        private const val PENDING_SCHEME = "yorin-pending"
        private const val HOSTER_GRACE_MS = 2_500L
        private const val LISTINGS_MAX = 16

        /** Whether the source resolves its videos in a second call (lib 16 `resolveVideo`). */
        fun overridesResolve(source: AnimeHttpSource): Boolean {
            var current: Class<*> = source.javaClass
            while (current != ParsedAnimeHttpSource::class.java &&
                current != AnimeHttpSource::class.java &&
                current != Any::class.java
            ) {
                if (current.declaredMethods.any { it.name == "resolveVideo" }) return true
                current = current.superclass ?: return false
            }
            return false
        }

        /** Whether the source overrides the lib 16 hoster calls; older ones list videos per episode. */
        fun usesHosters(source: AnimeHttpSource): Boolean {
            var current: Class<*> = source.javaClass
            while (current != ParsedAnimeHttpSource::class.java &&
                current != AnimeHttpSource::class.java &&
                current != Any::class.java
            ) {
                if (current.declaredMethods.any { it.name in HOSTER_METHODS }) return true
                current = current.superclass ?: return false
            }
            return false
        }

        private val HOSTER_METHODS = setOf("getHosterList", "hosterListRequest", "hosterListParse")
    }
}
