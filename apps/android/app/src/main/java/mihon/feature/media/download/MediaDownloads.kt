package mihon.feature.media.download

import android.content.Context
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.StreamKey
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.cache.Cache
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.NoOpCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.hls.playlist.HlsMultivariantPlaylist
import androidx.media3.exoplayer.hls.playlist.HlsPlaylistParser
import androidx.media3.exoplayer.offline.DefaultDownloadIndex
import androidx.media3.exoplayer.offline.DefaultDownloaderFactory
import androidx.media3.exoplayer.offline.Download
import androidx.media3.exoplayer.offline.DownloadManager
import androidx.media3.exoplayer.offline.DownloadRequest
import androidx.media3.exoplayer.offline.DownloadService
import androidx.media3.exoplayer.offline.DownloaderFactory
import androidx.media3.exoplayer.scheduler.Requirements
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.ui.player.HttpSubtitleFetcher
import eu.kanade.tachiyomi.ui.player.OfflineMedia
import eu.kanade.tachiyomi.ui.player.StreamHeaders
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.launchIn
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import logcat.LogPriority
import mihon.core.metro.AppCoroutineScope
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.MirrorHealth
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.StreamPreferences
import mihon.feature.media.core.SubtitleRef
import mihon.feature.media.runtime.MediaOptions
import mihon.feature.media.ui.MediaPreferences
import mihon.feature.media.ui.detail.MediaProviders
import okhttp3.Headers.Companion.toHeaders
import okhttp3.Request
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository
import tachiyomi.core.common.util.system.logcat
import java.io.File
import java.util.concurrent.Executors

/**
 * Episode downloads on Media3's download manager (see docs/media-offline.md). HLS and single-file streams are saved
 * into one cache with each stream's own headers; Media3's download index is the queue's storage, with our
 * [DownloadInfo] in each request's data. The player opens a finished download through [OfflineMedia].
 */
@OptIn(UnstableApi::class)
@Inject
@SingleIn(AppScope::class)
class MediaDownloads(
    private val context: Context,
    private val network: NetworkHelper,
    private val preferences: MediaDownloadPreferences,
    private val mediaPreferences: MediaPreferences,
    private val providers: MediaProviders,
    private val mediaRepository: MediaRepository,
    private val episodeRepository: MediaEpisodeRepository,
    private val json: Json,
    @AppCoroutineScope private val scope: CoroutineScope,
) : OfflineMedia {

    private val root: File by lazy { File(context.getExternalFilesDir(null) ?: context.filesDir, "media-downloads") }
    private val subtitleRoot: File get() = File(root, "subtitles")
    private val database by lazy { StandaloneDatabaseProvider(context) }

    override val cache: Cache by lazy { SimpleCache(File(root, "cache"), NoOpCacheEvictor(), database) }

    /** Created on first use; Media3 calls its listeners on the main thread. */
    val manager: DownloadManager by lazy {
        DownloadManager(context, DefaultDownloadIndex(database), HeaderDownloaderFactory()).apply {
            maxParallelDownloads = preferences.concurrent.get().coerceIn(1, 3)
            minRetryCount = RETRIES
            requirements = requirements(preferences.wifiOnly.get())
            addListener(object : DownloadManager.Listener {
                override fun onDownloadChanged(
                    manager: DownloadManager,
                    download: Download,
                    finalException: Exception?,
                ) {
                    if (finalException != null) {
                        failures[download.request.id] = finalException.message ?: finalException::class.simpleName
                    }
                    refreshSoon()
                }

                override fun onDownloadRemoved(manager: DownloadManager, download: Download) = refreshSoon()

                override fun onDownloadsPausedChanged(manager: DownloadManager, downloadsPaused: Boolean) {
                    refreshSoon()
                }

                override fun onRequirementsStateChanged(
                    manager: DownloadManager,
                    requirements: Requirements,
                    notMetRequirements: Int,
                ) = refreshSoon()

                override fun onInitialized(manager: DownloadManager) = refreshSoon()
            })
        }
    }

    private val executor by lazy { Executors.newFixedThreadPool(3) }
    private val failures = mutableMapOf<String, String?>()

    /** The stream each episode's download was chosen from, for its retries; this session only. */
    private val choices = java.util.concurrent.ConcurrentHashMap<Long, ChosenDownload>()

    /** An episode being prepared; [sentId] once its request went to Media3 and until it shows up in [stored]. */
    private class Pending(
        val media: Media,
        val episode: MediaEpisode,
        val error: String? = null,
        val sentId: String? = null,
    )

    private val pending = MutableStateFlow<Map<Long, Pending>>(emptyMap())
    private val stored = MutableStateFlow<List<MediaDownloadItem>>(emptyList())
    private val _items = MutableStateFlow<List<MediaDownloadItem>>(emptyList())

    /** Every download: preparing, queued, running, paused, failed and finished, oldest first. */
    val items: StateFlow<List<MediaDownloadItem>> = _items.asStateFlow()

    private val _allPaused = MutableStateFlow(false)
    val allPaused: StateFlow<Boolean> = _allPaused.asStateFlow()

    /** Episodes watched while "delete after watching" is on; removed when the player closes. */
    private val watched = mutableSetOf<Long>()

    private var started = false
    private var ticker: Job? = null

    /** Loads the queue and follows the settings; safe to call more than once. */
    fun start() {
        if (started) return
        started = true
        combine(stored, pending) { stored, pending -> merge(stored, pending) }
            .onEach { _items.value = it }
            .launchIn(scope)
        scope.launch(Dispatchers.Main) {
            manager
            preferences.wifiOnly.changes().onEach { manager.requirements = requirements(it) }.launchIn(scope)
            preferences.concurrent.changes()
                .onEach { manager.maxParallelDownloads = it.coerceIn(1, 3) }
                .launchIn(scope)
            refresh()
        }
    }

    private fun merge(stored: List<MediaDownloadItem>, pending: Map<Long, Pending>): List<MediaDownloadItem> {
        // Until its new request shows up, a pending episode hides what is stored for it (a failed attempt)
        val shown = stored.filter { it.info.episodeId !in pending }
        val storedIds = stored.mapTo(mutableSetOf()) { it.id }
        val preparing = pending.values
            .filter { it.sentId == null || it.sentId !in storedIds }
            .map { item ->
                MediaDownloadItem(
                    id = DownloadStorage.id(item.episode.id, 0),
                    info = info(item.media, item.episode),
                    phase = if (item.error != null) DownloadPhase.FAILED else DownloadPhase.PREPARING,
                    error = item.error,
                )
            }
        return shown + stored.filter { item -> pending[item.info.episodeId]?.sentId == item.id } + preparing
    }

    private fun refreshSoon() {
        scope.launch(Dispatchers.Main) { refresh() }
    }

    private suspend fun refresh() {
        val index = withContext(Dispatchers.IO) {
            runCatching {
                manager.downloadIndex.getDownloads().use { cursor ->
                    buildList { while (cursor.moveToNext()) add(cursor.download) }
                }
            }.getOrDefault(emptyList())
        }
        val live = manager.currentDownloads.associateBy { it.request.id }
        val notMet = manager.notMetRequirements
        val paused = manager.downloadsPaused
        _allPaused.value = paused
        val downloads = index.map { live[it.request.id] ?: it } +
            live.values.filter { download -> index.none { it.request.id == download.request.id } }
        stored.value = downloads.mapNotNull { download ->
            val info = decode(download.request.data) ?: return@mapNotNull null
            val phase = DownloadQueue.phase(download.state, download.stopReason, notMet, paused)
                ?: return@mapNotNull null
            MediaDownloadItem(
                id = download.request.id,
                info = info,
                phase = phase,
                progress = if (phase == DownloadPhase.DONE) 1f else DownloadQueue.progress(download.percentDownloaded),
                bytes = download.bytesDownloaded + subtitleBytes(info),
                error = failures[download.request.id].takeIf { phase == DownloadPhase.FAILED },
            )
        }.sortedBy { it.info.addedAt }
        val storedIds = stored.value.mapTo(mutableSetOf()) { it.id }
        pending.update { map -> map.filterValues { it.sentId == null || it.sentId !in storedIds } }
        if (stored.value.any { it.phase == DownloadPhase.DOWNLOADING }) tick() else ticker?.cancel()
    }

    /** Progress isn't pushed by Media3, so it is read once a second while something downloads. */
    private fun tick() {
        if (ticker?.isActive == true) return
        ticker = scope.launch(Dispatchers.Main) {
            delay(TICK_MS)
            ticker = null
            refresh()
        }
    }

    fun item(episodeId: Long): MediaDownloadItem? = _items.value.lastOrNull { it.info.episodeId == episodeId }

    /**
     * Saves [chosen]'s stream (or, without one, finds a stream the way Play would) with its subtitles and queues
     * it. A retry takes the same choice again.
     */
    fun enqueue(media: Media, episode: MediaEpisode, chosen: ChosenDownload? = null) {
        if (!hold(media, episode, chosen)) return
        scope.launch(Dispatchers.IO) { prepareAndSend(media, episode) }
    }

    /**
     * Queues several episodes of [media] in the given order. They show as preparing at once but are prepared one
     * after another, so the sources aren't asked for every episode together and Media3 gets them in order; Media3's
     * parallel-download limit applies from there. Episodes already downloaded or on their way are skipped.
     */
    fun enqueueAll(media: Media, episodes: List<Pair<MediaEpisode, ChosenDownload?>>) {
        val held = episodes.filter { (episode, chosen) -> hold(media, episode, chosen) }.map { it.first }
        if (held.isEmpty()) return
        scope.launch(Dispatchers.IO) {
            held.forEach { episode ->
                // Cancelled while it waited
                if (episode.id in pending.value) prepareAndSend(media, episode)
            }
        }
    }

    /** Marks [episode] as preparing; false when it is already downloaded or on its way. */
    private fun hold(media: Media, episode: MediaEpisode, chosen: ChosenDownload?): Boolean {
        start()
        if (item(episode.id)?.phase?.let { it != DownloadPhase.FAILED } == true) return false
        if (chosen != null) choices[episode.id] = chosen
        pending.update { it + (episode.id to Pending(media, episode)) }
        return true
    }

    private suspend fun prepareAndSend(media: Media, episode: MediaEpisode) {
        try {
            val request = prepare(media, episode, choices[episode.id])
            pending.update { map ->
                if (episode.id in map) map + (episode.id to Pending(media, episode, sentId = request.id)) else map
            }
            // Cancelled while it was being prepared
            if (episode.id !in pending.value) return
            withContext(Dispatchers.Main) { send(request) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            logcat(LogPriority.WARN, e) { "Media downloads: preparing ${episode.id} failed" }
            val message = e.message ?: e::class.simpleName.orEmpty()
            pending.update { map ->
                if (episode.id in map) map + (episode.id to Pending(media, episode, message)) else map
            }
        }
    }

    private suspend fun prepare(media: Media, episode: MediaEpisode, chosen: ChosenDownload?): DownloadRequest {
        val key = "${media.sourceId}|${media.url}"
        val category = mediaPreferences.preferredCategory(key).get().ifBlank { null }
        val quality = preferences.quality.get().takeIf { it > 0 }
        val candidates = if (chosen != null) {
            listOf(chosen.resolve()).filter { it.url.startsWith("http://") || it.url.startsWith("https://") }
        } else {
            val streams =
                providers.require(media.sourceId).getVideoSources(episode.url, MediaOptions(category = category))
            DownloadStreamPicker.candidates(
                streams,
                StreamPreferences(
                    kind = StreamKind.from(category).takeIf { it != StreamKind.UNKNOWN },
                    rememberedLabel = mediaPreferences.rememberedLabel(key).get().ifBlank { null },
                    quality = quality,
                    supportsMkv = true,
                ),
            ) { MirrorHealth.shared.isDead(it.url) }
        }
        if (candidates.isEmpty()) throw IllegalStateException(NO_STREAM)
        // A dead mirror fails here, on its playlist or first byte, so the next stream gets the download instead.
        var lastError: Exception? = null
        val (stream, variant) = candidates.firstNotNullOfOrNull { candidate ->
            try {
                val headers = StreamHeaders.build(candidate)
                candidate to if (candidate.container == StreamContainer.HLS) {
                    hlsVariant(candidate.url, headers, quality)
                } else {
                    probe(candidate.url, headers)
                    null
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                MirrorHealth.shared.failed(candidate.url)
                lastError = e
                null
            }
        } ?: throw lastError ?: IllegalStateException(NO_STREAM)
        val headers = StreamHeaders.build(stream)
        val subtitles = if (preferences.subtitles.get()) {
            saveSubtitles(
                episode.id,
                stream.subtitles,
                headers,
            )
        } else {
            emptyList()
        }
        val info = info(media, episode).copy(
            label = stream.label,
            quality = variant?.height?.let { "${it}p" } ?: stream.quality,
            streamKind = stream.kind.raw,
            audioLang = stream.audioLang,
            container = stream.container.raw,
            headers = headers,
            subtitles = subtitles,
            height = variant?.height,
        )
        // A new id per attempt: Media3 would merge a request into an old one with the same id, keeping its URL's
        // stream keys (every HLS variant) and data.
        return DownloadRequest.Builder(DownloadStorage.id(episode.id, info.addedAt), Uri.parse(stream.url))
            .setMimeType(
                when (stream.container) {
                    StreamContainer.HLS -> MimeTypes.APPLICATION_M3U8
                    StreamContainer.MKV -> MimeTypes.VIDEO_MATROSKA
                    StreamContainer.MP4 -> MimeTypes.VIDEO_MP4
                    StreamContainer.UNKNOWN -> null
                },
            )
            .setStreamKeys(variant?.keys.orEmpty())
            .setData(json.encodeToString(DownloadInfo.serializer(), info).encodeToByteArray())
            .build()
    }

    private class Variant(val keys: List<StreamKey>, val height: Int?)

    /** For a master playlist: one video variant (by the quality setting) with every audio and subtitle rendition. */
    private fun hlsVariant(url: String, headers: Map<String, String>, quality: Int?): Variant? {
        val request = Request.Builder().url(url).headers(headers.toHeaders()).build()
        val playlist = network.client.newCall(request).execute().use { response ->
            if (!response.isSuccessful) throw IllegalStateException("HTTP ${response.code}")
            HlsPlaylistParser().parse(Uri.parse(url), response.body.byteStream())
        }
        if (playlist !is HlsMultivariantPlaylist || playlist.variants.isEmpty()) return null
        val heights = playlist.variants.map { it.format.height.takeIf { height -> height > 0 } }
        val index = DownloadStreamPicker.variantIndex(heights, quality)
        val keys = listOf(StreamKey(HlsMultivariantPlaylist.GROUP_INDEX_VARIANT, index)) +
            playlist.audios.indices.map { StreamKey(HlsMultivariantPlaylist.GROUP_INDEX_AUDIO, it) } +
            playlist.subtitles.indices.map { StreamKey(HlsMultivariantPlaylist.GROUP_INDEX_SUBTITLE, it) }
        return Variant(keys, heights[index])
    }

    /** Asks a single-file stream for its first byte, so a dead mirror is found before it is queued. */
    private fun probe(url: String, headers: Map<String, String>) {
        val request = Request.Builder().url(url).headers(headers.toHeaders()).header("Range", "bytes=0-0").build()
        network.client.newCall(request).execute().use { response ->
            if (!response.isSuccessful) throw IllegalStateException("HTTP ${response.code}")
        }
    }

    private suspend fun saveSubtitles(
        episodeId: Long,
        refs: List<SubtitleRef>,
        headers: Map<String, String>,
    ): List<SavedSubtitle> {
        val fetcher = HttpSubtitleFetcher(context, network.client)
        val dir = File(subtitleRoot, episodeId.toString()).apply {
            deleteRecursively()
            mkdirs()
        }
        return refs.filter { it.url.startsWith("http") }.take(MAX_SUBTITLES).mapIndexedNotNull { index, ref ->
            // One missing subtitle file must not cost the episode.
            val bytes = runCatching { fetcher.fetch(ref, headers) }.getOrNull() ?: return@mapIndexedNotNull null
            val extension = ref.url.substringBefore('?').substringAfterLast('.', "").lowercase()
                .takeIf { it in SUBTITLE_EXTENSIONS } ?: "vtt"
            val file = File(dir, "$index.$extension").apply { writeBytes(bytes) }
            SavedSubtitle(file.absolutePath, ref.label, ref.lang)
        }
    }

    private fun send(request: DownloadRequest) {
        failures.remove(request.id)
        // The service keeps downloads going in the background; if Android refuses to start it, the manager still runs.
        try {
            DownloadService.sendAddDownload(context, MediaDownloadService::class.java, request, false)
        } catch (e: Exception) {
            logcat(LogPriority.WARN, e) { "Media downloads: service not started" }
            manager.addDownload(request)
        }
        refreshSoon()
    }

    /** Runs [action] on the item for [episodeId] when its phase offers it. */
    fun act(episodeId: Long, action: DownloadAction) {
        val item = item(episodeId) ?: return
        val command = DownloadQueue.command(item.phase, action) ?: return
        val id = item.id
        when (command) {
            is DownloadCommand.SetStopped -> {
                val reason = if (command.stopped) DownloadQueue.STOP_REASON_PAUSED else Download.STOP_REASON_NONE
                DownloadService.sendSetStopReason(context, MediaDownloadService::class.java, id, reason, false)
                if (!command.stopped && manager.downloadsPaused) resumeAll()
            }
            DownloadCommand.Restart -> retry(item)
            DownloadCommand.Remove -> remove(episodeId)
        }
    }

    private fun retry(item: MediaDownloadItem) {
        val waiting = pending.value[item.info.episodeId]
        scope.launch {
            val media = waiting?.media ?: mediaRepository.getById(item.info.mediaId) ?: return@launch
            val episode = waiting?.episode
                ?: episodeRepository.getByMediaId(media.id).firstOrNull { it.id == item.info.episodeId }
                ?: return@launch
            pending.update { it - episode.id }
            withContext(Dispatchers.Main) { manager.removeDownload(item.id) }
            enqueue(media, episode)
        }
    }

    fun remove(episodeId: Long) {
        pending.update { it - episodeId }
        choices.remove(episodeId)
        stored.value.filter { it.info.episodeId == episodeId }.forEach {
            DownloadService.sendRemoveDownload(context, MediaDownloadService::class.java, it.id, false)
        }
        scope.launch(Dispatchers.IO) { File(subtitleRoot, episodeId.toString()).deleteRecursively() }
    }

    fun removeMedia(mediaId: Long) {
        _items.value.filter { it.info.mediaId == mediaId }.forEach { remove(it.info.episodeId) }
    }

    fun removeAll() {
        pending.value = emptyMap()
        DownloadService.sendRemoveAllDownloads(context, MediaDownloadService::class.java, false)
        scope.launch(Dispatchers.IO) { subtitleRoot.deleteRecursively() }
    }

    fun pauseAll() = DownloadService.sendPauseDownloads(context, MediaDownloadService::class.java, false)

    fun resumeAll() = DownloadService.sendResumeDownloads(context, MediaDownloadService::class.java, false)

    /** The finished copy of [episodeId] as a stream the player opens from the cache, or null. */
    suspend fun downloadedStream(episodeId: Long): MediaStream? = withContext(Dispatchers.IO) {
        val (download, info) = runCatching {
            manager.downloadIndex.getDownloads(Download.STATE_COMPLETED).use { cursor ->
                generateSequence { if (cursor.moveToNext()) cursor.download else null }
                    .mapNotNull { download -> decode(download.request.data)?.let { download to it } }
                    .lastOrNull { (_, info) -> info.episodeId == episodeId }
            }
        }.getOrNull() ?: return@withContext null
        MediaStream(
            url = download.request.uri.toString(),
            quality = info.quality,
            label = info.label,
            container = StreamContainer.entries.firstOrNull { it.raw == info.container } ?: StreamContainer.UNKNOWN,
            headers = info.headers,
            kind = StreamKind.from(info.streamKind),
            audioLang = info.audioLang,
            subtitles = info.subtitles.filter { File(it.path).exists() }
                .map { SubtitleRef(Uri.fromFile(File(it.path)).toString(), it.label, it.lang) },
            downloadId = download.request.id,
        )
    }

    override fun mediaItem(downloadId: String): MediaItem? =
        runCatching { manager.downloadIndex.getDownload(downloadId) }.getOrNull()
            ?.takeIf { it.state == Download.STATE_COMPLETED }
            ?.request?.toMediaItem()

    /** The player marked [episodeId] watched; with "delete after watching" on, its download goes once it closes. */
    fun onWatched(episodeId: Long) {
        if (!preferences.deleteAfterWatching.get()) return
        if (item(episodeId)?.phase != DownloadPhase.DONE) return
        synchronized(watched) { watched += episodeId }
    }

    /** The player closed or moved on: removes the watched downloads other than [playing]. */
    fun flushWatched(playing: Long? = null) {
        val due = synchronized(watched) {
            watched.filter { it != playing }.also { watched.removeAll(it.toSet()) }
        }
        due.forEach(::remove)
    }

    private fun info(media: Media, episode: MediaEpisode) = DownloadInfo(
        mediaId = media.id,
        episodeId = episode.id,
        title = media.title,
        kind = media.kind.value,
        episodeNumber = episode.episodeNumber,
        season = episode.seasonNumber,
        episodeName = episode.name.ifBlank { null },
        cover = media.thumbnailUrl,
        still = episode.previewUrl,
        addedAt = System.currentTimeMillis(),
    )

    private fun decode(data: ByteArray?): DownloadInfo? =
        data?.let { runCatching { json.decodeFromString(DownloadInfo.serializer(), it.decodeToString()) }.getOrNull() }

    private fun subtitleBytes(info: DownloadInfo): Long = info.subtitles.sumOf { File(it.path).length() }

    private fun requirements(wifiOnly: Boolean) =
        Requirements(if (wifiOnly) Requirements.NETWORK_UNMETERED else Requirements.NETWORK)

    /** One cache data source per download, so each request carries its own stream's headers. */
    private inner class HeaderDownloaderFactory : DownloaderFactory {
        override fun createDownloader(request: DownloadRequest) = DefaultDownloaderFactory(
            CacheDataSource.Factory()
                .setCache(cache)
                .setCacheKeyFactory(OfflineMedia.cacheKeys(request.id))
                .setUpstreamDataSourceFactory(
                    OkHttpDataSource.Factory(network.client)
                        .setDefaultRequestProperties(StreamHeaders.build(decode(request.data)?.headers.orEmpty())),
                ),
            executor,
        ).createDownloader(request)
    }

    companion object {
        const val NO_STREAM = "No stream that can be downloaded"
        private const val RETRIES = 3
        private const val TICK_MS = 1_000L
        private const val MAX_SUBTITLES = 12
        private val SUBTITLE_EXTENSIONS = setOf("vtt", "srt", "ass", "ssa")
    }
}
