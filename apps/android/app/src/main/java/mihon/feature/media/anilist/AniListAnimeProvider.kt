package mihon.feature.media.anilist

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import mihon.feature.media.core.SharedStep
import mihon.feature.media.core.StreamLane
import mihon.feature.media.core.StreamOffer
import mihon.feature.media.discover.AniListCatalogClient
import mihon.feature.media.discover.CatalogMatch
import mihon.feature.media.discover.CatalogMatcher
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.runtime.MediaDetail
import mihon.feature.media.runtime.MediaEpisode
import mihon.feature.media.runtime.MediaItem
import mihon.feature.media.runtime.MediaOptions
import mihon.feature.media.runtime.MediaProvider
import mihon.feature.media.runtime.MediaSourceInfo
import mihon.feature.media.runtime.MediaSourceManager
import mihon.feature.media.ui.MediaPreferences
import mihon.feature.media.ui.detail.MediaShowInfo
import shiori.domain.media.model.MediaSources
import tachiyomi.domain.library.service.LibraryPreferences

/**
 * An anime opened from AniList's catalog (`MediaSources.ANILIST_ID`, url `anime/<id>`): AniList's metadata, episodes
 * from its episode count or airing schedule (titles and stills from ani.zip), and the streams of every installed anime
 * source that strictly matches the title. The Stremio add-ons on for anime join in through the playback launcher,
 * which knows the AniList id from the stored entry.
 */
@Inject
@SingleIn(AppScope::class)
class AniListAnimeProvider(
    private val catalog: AniListCatalogClient,
    private val matcher: CatalogMatcher,
    private val manager: MediaSourceManager,
    private val showInfo: MediaShowInfo,
    private val libraryPreferences: LibraryPreferences,
    private val mediaPreferences: MediaPreferences,
) : MediaProvider {

    override val name: String get() = NAME
    override val info: MediaSourceInfo get() = sourceInfo

    private val matches = object : LinkedHashMap<Int, List<CatalogMatch>>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Int, List<CatalogMatch>>?) = size > 20
    }
    private val sourceEpisodes = object : LinkedHashMap<String, List<MediaEpisode>>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, List<MediaEpisode>>?) = size > 40
    }

    override suspend fun getDetail(url: String, options: MediaOptions): MediaDetail {
        val id = idOf(url) ?: throw IllegalArgumentException("Not an AniList url: $url")
        val media = catalog.media(id) ?: throw IllegalStateException("AniList has no anime $id")
        val aniZip = showInfo.aniZipJson(id.toLong(), media.idMal)
        return detail(media, aniZip, libraryPreferences.englishTitles.get())
    }

    fun englishTitles(): Boolean = libraryPreferences.englishTitles.get()

    override suspend fun episodesOf(url: String, options: MediaOptions): List<MediaEpisode> = emptyList()

    override suspend fun getVideoSources(episodeUrl: String, options: MediaOptions) = offer(episodeUrl, options).streams

    /** Every matched source's streams for the episode, each labelled with its source. */
    override suspend fun offer(episodeUrl: String, options: MediaOptions): StreamOffer {
        val (id, number) = episodeOf(episodeUrl) ?: return StreamOffer.EMPTY
        // "Watching from: Stremio add-ons": the launcher adds those; no source is asked.
        if (mediaPreferences.addonsOnly(mediaKey(id)).get()) return StreamOffer.EMPTY
        val found = sourceMatches(id)
        if (found.isEmpty()) return StreamOffer.EMPTY
        return coroutineScope {
            found.map { match ->
                async {
                    withTimeoutOrNull(SOURCE_TIMEOUT_MS) {
                        try {
                            sourceOffer(match, number, options)
                        } catch (e: CancellationException) {
                            throw e
                        } catch (_: Exception) {
                            null
                        }
                    } ?: StreamOffer.EMPTY
                }
            }.awaitAll().fold(StreamOffer.EMPTY) { all, next -> all + next }
        }
    }

    /**
     * One lane per installed anime source: each answers once the title is matched (once, for all of them); a source
     * without the title answers nothing.
     */
    suspend fun lanes(episodeUrl: String, options: MediaOptions): List<StreamLane> {
        val (id, number) = episodeOf(episodeUrl) ?: return emptyList()
        if (mediaPreferences.addonsOnly(mediaKey(id)).get()) return emptyList()
        val found = SharedStep { sourceMatches(id) }
        return matcher.animeSources().map { source ->
            StreamLane(
                key = "anilist:$id:$number:${source.id}:${options.category}",
                name = source.entry.name,
                timeoutMs = SOURCE_TIMEOUT_MS,
            ) {
                found.get().firstOrNull { it.sourceId == source.id }?.let { sourceOffer(it, number, options) }
                    ?: StreamOffer.EMPTY
            }
        }
    }

    /** The anime sources that have the title (strict title match, MAL id checked when the source gives one). */
    suspend fun sourceMatches(id: Int): List<CatalogMatch> {
        synchronized(matches) { matches[id] }?.let { return it }
        val media = catalog.media(id) ?: return emptyList()
        return matcher.matchAll(media).also { found -> synchronized(matches) { matches[id] = found } }
    }

    private suspend fun sourceOffer(match: CatalogMatch, number: Int, options: MediaOptions): StreamOffer {
        manager.start()
        val host = manager.source(match.sourceId) ?: return StreamOffer.EMPTY
        val key = "${match.sourceId}|${match.url}|${options.category}"
        val episodes = synchronized(sourceEpisodes) { sourceEpisodes[key] } ?: run {
            host.getDetail(match.url, options).episodes.ifEmpty { host.episodesOf(match.url, options) }
                .also { synchronized(sourceEpisodes) { sourceEpisodes[key] = it } }
        }
        val episode = sourceEpisode(episodes, number) ?: return StreamOffer.EMPTY
        val offer = host.offer(episode.url, options)
        return offer.copy(streams = offer.streams.map { it.copy(label = streamLabel(match.sourceName, it.label)) })
    }

    companion object {
        const val NAME = "AniList"
        private const val SOURCE_TIMEOUT_MS = 20_000L

        val sourceInfo = MediaSourceInfo(
            name = NAME,
            lang = "",
            baseUrl = "https://anilist.co",
            logo = null,
            type = listOf("anime"),
            version = null,
            raw = JsonObject(emptyMap()),
        )

        /** `anime/<id>`: also the path of the title on anilist.co, so sharing gives the AniList page. */
        fun url(id: Long): String = "anime/$id"

        fun mediaKey(id: Int): String = "${MediaSources.ANILIST_ID}|${url(id.toLong())}"

        fun episodeUrl(id: Int, number: Int): String = "anime/$id/$number"

        fun idOf(url: String): Int? =
            url.removePrefix("/").split('/').takeIf { it.size >= 2 && it[0] == "anime" }?.get(1)?.toIntOrNull()

        fun episodeOf(url: String): Pair<Int, Int>? {
            val parts = url.removePrefix("/").split('/')
            if (parts.size != 3 || parts[0] != "anime") return null
            val id = parts[1].toIntOrNull() ?: return null
            val number = parts[2].toIntOrNull() ?: return null
            return id to number
        }

        /** The title the user reads: AniList's English one when the English titles setting is on. */
        fun displayTitle(media: CatalogMedia, english: Boolean): String =
            media.english?.takeIf { english && it.isNotBlank() } ?: media.title

        /** Aired episodes: up to the next one airing, else AniList's count, else ani.zip's; at least 1 for a movie. */
        fun episodeCount(media: CatalogMedia, aniZipCount: Int?): Int {
            val count = when {
                media.status == "NOT_YET_RELEASED" -> 0
                media.nextEpisode != null -> media.nextEpisode - 1
                media.episodes != null -> media.episodes
                else -> aniZipCount ?: 0
            }
            return if (count == 0 && media.format == "MOVIE" && media.status == "FINISHED") 1 else count
        }

        /** Per entry episode from ani.zip: English (else romaji) title and still. */
        fun aniZipEpisodes(json: String?): Pair<Map<Int, Pair<String?, String?>>, Int?> {
            val root = json?.let { runCatching { Json.parseToJsonElement(it).jsonObject }.getOrNull() }
                ?: return emptyMap<Int, Pair<String?, String?>>() to null
            val episodes = root["episodes"] as? JsonObject
            val count = (root["episodeCount"] as? JsonPrimitive)?.contentOrNull?.toIntOrNull()
            val map = episodes.orEmpty().mapNotNull { (key, value) ->
                val number = key.toIntOrNull() ?: return@mapNotNull null
                val item = value as? JsonObject ?: return@mapNotNull null
                val titles = item["title"] as? JsonObject
                fun text(obj: JsonObject?, name: String) =
                    (obj?.get(name) as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }
                number to ((text(titles, "en") ?: text(titles, "x-jat")) to text(item, "image"))
            }.toMap()
            return map to count
        }

        fun detail(media: CatalogMedia, aniZipJson: String?, english: Boolean): MediaDetail {
            val (extras, aniZipCount) = aniZipEpisodes(aniZipJson)
            val raw = JsonObject(
                listOfNotNull(
                    media.banner?.let { "banner" to JsonPrimitive(it) },
                ).toMap(),
            )
            val url = url(media.id.toLong())
            val item = MediaItem(
                id = media.id.toString(),
                title = displayTitle(media, english),
                url = url,
                cover = media.cover,
                englishTitle = media.english,
                type = if (media.format == "MOVIE") "movie" else media.format?.lowercase(),
                year = media.startYear,
                genres = media.genres,
                subCount = null,
                dubCount = null,
                raw = raw,
            )
            val episodes = (1..episodeCount(media, aniZipCount)).map { number ->
                val episodeUrl = episodeUrl(media.id, number)
                MediaEpisode(
                    id = episodeUrl,
                    number = number.toDouble(),
                    title = extras[number]?.first,
                    url = episodeUrl,
                    thumbnail = extras[number]?.second,
                    raw = JsonObject(emptyMap()),
                )
            }
            return MediaDetail(
                item = item,
                description = media.description,
                status = media.status,
                genres = media.genres,
                studios = emptyList(),
                episodes = episodes,
                malId = media.idMal,
                anilistId = media.id.toLong(),
                tmdbId = null,
                tmdbIsTv = null,
                raw = raw,
            )
        }

        /**
         * The source's episode for the entry's [number]: the same number, else (a source that counts on from the
         * previous seasons) the [number]th of its episodes when its list starts past 1.
         */
        fun sourceEpisode(episodes: List<MediaEpisode>, number: Int): MediaEpisode? {
            episodes.firstOrNull { it.number == number.toDouble() }?.let { return it }
            val ordered = episodes.filter { it.number >= 1 && it.number == Math.floor(it.number) }
                .sortedBy { it.number }
            val first = ordered.firstOrNull()?.number ?: return null
            return if (first > 1) ordered.getOrNull(number - 1) else null
        }

        fun streamLabel(sourceName: String, label: String?): String =
            label?.takeIf { it.isNotBlank() && !it.equals(sourceName, ignoreCase = true) }
                ?.let { "$sourceName · $it" } ?: sourceName
    }
}
