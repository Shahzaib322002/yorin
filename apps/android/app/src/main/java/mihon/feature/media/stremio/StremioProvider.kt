package mihon.feature.media.stremio

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withTimeoutOrNull
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.SharedStep
import mihon.feature.media.core.StreamLane
import mihon.feature.media.core.StreamOffer
import mihon.feature.media.core.SubtitleRef
import mihon.feature.media.core.VideoFileHints
import mihon.feature.media.runtime.MediaDetail
import mihon.feature.media.runtime.MediaEpisode
import mihon.feature.media.runtime.MediaOptions
import mihon.feature.media.runtime.MediaProvider
import mihon.feature.media.runtime.MediaSourceInfo
import java.io.IOException

/** No installed add-on serves show info for this kind of id. */
class StremioNoMetaException(val type: String, val id: String) : IOException("No add-on has info for $type/$id")

/**
 * Stremio add-ons as one media source (`MediaSources.STREMIO_ID`): show info from the first meta add-on that answers
 * (Cinemeta by default), streams from every enabled stream add-on that answers, asked in parallel and listed in the
 * user's add-on order, and subtitles from every subtitle add-on.
 */
class StremioProvider(
    private val addons: StremioAddonManager,
    private val client: StremioClient,
    private val streamTimeoutMs: Long = 15_000,
    private val subtitleTimeoutMs: Long = 12_000,
) : MediaProvider {

    override val name: String get() = StremioLibrary.sourceInfo.name
    override val info: MediaSourceInfo get() = StremioLibrary.sourceInfo

    private val metas = object : LinkedHashMap<String, StremioMeta>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, StremioMeta>?) = size > 30
    }

    /** The meta behind a library url `type/id`, trying meta add-ons in order. */
    suspend fun meta(url: String): StremioMeta {
        synchronized(metas) { metas[url] }?.let { return it }
        val ref = StremioRef.parse(url) ?: throw StremioNoMetaException("", url)
        val candidates = StremioSelection.answering(addons.enabled(), "meta", ref.type, ref.id)
        var failure: Exception? = null
        for (addon in candidates) {
            try {
                val meta = client.meta(addon.url, ref.type, ref.id)
                addons.record(addon, null)
                if (meta != null) return meta.also { synchronized(metas) { metas[url] = it } }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                addons.record(addon, e)
                failure = e
            }
        }
        throw failure ?: StremioNoMetaException(ref.type, ref.id)
    }

    override suspend fun getDetail(url: String, options: MediaOptions): MediaDetail = StremioLibrary.detail(meta(url))

    override suspend fun episodesOf(url: String, options: MediaOptions): List<MediaEpisode> = emptyList()

    override suspend fun getVideoSources(episodeUrl: String, options: MediaOptions): List<MediaStream> =
        offer(episodeUrl, options).streams

    override suspend fun offer(episodeUrl: String, options: MediaOptions): StreamOffer {
        val ref = StremioRef.parse(episodeUrl) ?: return StreamOffer.EMPTY
        return offer(listOf(ref))
    }

    /**
     * Streams for the first of [refs] each add-on answers (one request per add-on), in add-on order; [only] narrows
     * the add-ons asked (anime: those on for anime). A slow or failing add-on adds nothing.
     */
    suspend fun offer(
        refs: List<StremioRef>,
        only: ((InstalledAddon) -> Boolean)? = null,
    ): StreamOffer = coroutineScope {
        val asked = addons.enabled().filter { it.manifest.has("stream") && only?.invoke(it) != false }
        val requests = asked.mapNotNull { addon ->
            refs.firstOrNull { addon.manifest.answers("stream", it.type, it.id) }?.let { addon to it }
        }
        requests.map { (addon, ref) ->
            async {
                try {
                    val streams = withTimeoutOrNull(streamTimeoutMs) { client.streams(addon.url, ref.type, ref.id) }
                        ?: throw IOException("${addon.name} took too long")
                    addons.record(addon, null)
                    StremioStreams.offer(addon.name, streams)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    addons.record(addon, e)
                    StreamOffer.EMPTY
                }
            }
        }.awaitAll().fold(StreamOffer.EMPTY, StreamOffer::plus)
    }

    /**
     * One lane per add-on that answers one of [refs] (asked for the first it answers), in add-on order; [only] narrows
     * the add-ons asked and [could] drops those that answer none of the ids [refs] can hold. [refs] may be worked out
     * later: the lanes show at once and wait for them.
     */
    suspend fun lanes(
        refs: SharedStep<List<StremioRef>>,
        keyPrefix: String,
        only: ((InstalledAddon) -> Boolean)? = null,
        could: (InstalledAddon) -> Boolean = { true },
    ): List<StreamLane> = addons.enabled()
        .filter { it.manifest.has("stream") && only?.invoke(it) != false && could(it) }
        .map { addon ->
            StreamLane(key = "addon:${addon.url}|$keyPrefix", name = addon.name, timeoutMs = streamTimeoutMs) {
                val ref = refs.get().firstOrNull { addon.manifest.answers("stream", it.type, it.id) }
                    ?: return@StreamLane StreamOffer.EMPTY
                try {
                    val streams = client.streams(addon.url, ref.type, ref.id)
                    addons.record(addon, null)
                    StremioStreams.offer(addon.name, streams)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    addons.record(addon, e)
                    throw e
                }
            }
        }

    /** Lanes for a library url (`type/id`). */
    suspend fun lanes(episodeUrl: String): List<StreamLane> {
        val ref = StremioRef.parse(episodeUrl) ?: return emptyList()
        return lanes(
            SharedStep {
                listOf(ref)
            },
            ref.url,
        ) { addon -> addon.manifest.answers("stream", ref.type, ref.id) }
    }

    /** Enabled stream add-ons, in the user's order. */
    suspend fun streamAddons(): List<InstalledAddon> = addons.enabled().filter { it.manifest.has("stream") }

    /** Whether any enabled add-on would answer stream requests for one of [refs]. */
    suspend fun hasStreams(refs: List<StremioRef>): Boolean = addons.enabled().any { addon ->
        refs.any { addon.manifest.answers("stream", it.type, it.id) }
    }

    /** Subtitles from every subtitle add-on that answers, merged; [file] helps them match the release. */
    suspend fun subtitles(type: String, videoId: String, file: VideoFileHints?): List<SubtitleRef> = coroutineScope {
        val sources = StremioSelection.answering(addons.enabled(), "subtitles", type, videoId)
        val lists = sources.map { addon ->
            async {
                try {
                    withTimeoutOrNull(subtitleTimeoutMs) { client.subtitles(addon.url, type, videoId, file) }
                        .orEmpty().also { addons.record(addon, null) }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    addons.record(addon, e)
                    emptyList()
                }
            }
        }.awaitAll()
        StremioStreams.subtitleRefs(lists.flatten())
    }

    /** OpenSubtitles-style lookup by IMDb id, as the player asks for it. */
    suspend fun subtitles(imdbId: String, season: Int?, episode: Int?, file: VideoFileHints?): List<SubtitleRef> =
        if (season != null && episode != null) {
            subtitles("series", "$imdbId:$season:$episode", file)
        } else {
            subtitles("movie", imdbId, file)
        }

    suspend fun catalog(
        addon: InstalledAddon,
        catalog: StremioCatalog,
        extra: List<Pair<String, String>> = emptyList(),
    ): List<StremioMetaPreview> = try {
        client.catalog(addon.url, catalog, extra).also { addons.record(addon, null) }
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        addons.record(addon, e)
        throw e
    }

    /** Every searchable catalog's results for [query], in add-on order; failing catalogs are left out. */
    suspend fun search(query: String): List<Pair<StremioSearchSection, List<StremioMetaPreview>>> = coroutineScope {
        StremioSelection.searchCatalogs(addons.enabled()).map { (addon, catalog) ->
            async {
                val items = runCatching { catalog(addon, catalog, listOf("search" to query)) }.getOrNull().orEmpty()
                StremioSearchSection(addon, catalog) to items
            }
        }.awaitAll().filter { it.second.isNotEmpty() }
    }
}

/** One catalog's results in Search. */
data class StremioSearchSection(val addon: InstalledAddon, val catalog: StremioCatalog)
