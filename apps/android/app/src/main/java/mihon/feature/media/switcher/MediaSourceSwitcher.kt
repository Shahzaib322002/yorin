package mihon.feature.media.switcher

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import mihon.feature.media.anilist.AniListAnimeProvider
import mihon.feature.media.discover.AniListCatalogClient
import mihon.feature.media.discover.CatalogMatcher
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.runtime.MediaOptions
import mihon.feature.media.stremio.AnimeStremioBridge
import mihon.feature.media.stremio.KitsuMappingClient
import mihon.feature.media.stremio.StremioPreferences
import mihon.feature.media.ui.MediaPreferences
import mihon.feature.media.ui.detail.MediaProviders
import mihon.feature.media.ui.detail.MediaShowInfo
import mihon.feature.media.ui.detail.MediaSync
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaSources
import shiori.domain.media.repository.MediaRepository

/** One "Watching from" choice: an installed anime source, or [ADDONS]. */
data class WatchChoice(val key: String, val name: String) {
    companion object {
        const val ADDONS = "addons"

        fun source(id: Long) = "source:$id"

        fun sourceId(key: String): Long? = key.removePrefix("source:").takeIf {
            key.startsWith("source:")
        }?.toLongOrNull()
    }
}

/** The chosen source doesn't have the title (or the add-ons can't map it); the entry stays where it was. */
class WatchSourceNotFound(val sourceName: String) : Exception("$sourceName doesn't have this title")

/**
 * "Watching from": an anime title's source, switchable on its page and in the player. Switching re-maps the stored
 * entry to the new source (the strict title match over AniList's titles; the Stremio add-ons through the Kitsu id),
 * keeps progress per episode number and is remembered with the entry itself.
 */
@Inject
@SingleIn(AppScope::class)
class MediaSourceSwitcher(
    private val mediaRepository: MediaRepository,
    private val providers: MediaProviders,
    private val matcher: CatalogMatcher,
    private val catalog: AniListCatalogClient,
    private val sync: MediaSync,
    private val preferences: MediaPreferences,
    private val stremioPreferences: StremioPreferences,
    private val kitsu: KitsuMappingClient,
    private val showInfo: MediaShowInfo,
) {

    fun supports(media: Media) = media.kind == MediaKind.ANIME && media.sourceId != MediaSources.STREMIO_ID

    /** The Stremio add-ons (when one is on for anime), then the installed anime sources. */
    suspend fun choices(addonsName: String): List<WatchChoice> {
        val addons = providers.stremio.streamAddons().any { stremioPreferences.usesForAnime(it.manifest) }
        return listOfNotNull(WatchChoice(WatchChoice.ADDONS, addonsName).takeIf { addons }) +
            matcher.animeSources().map { WatchChoice(WatchChoice.source(it.id), it.entry.name) }
    }

    /** The current choice; null for an AniList-backed title that lists every source and add-on. */
    fun current(media: Media): String? = when (media.sourceId) {
        MediaSources.ANILIST_ID ->
            WatchChoice.ADDONS.takeIf { preferences.addonsOnly(key(media.sourceId, media.url)).get() }
        else -> WatchChoice.source(media.sourceId)
    }

    /**
     * Moves [media] to [key]'s source and returns the moved entry.
     * @throws WatchSourceNotFound when that source doesn't have the title.
     */
    suspend fun switch(media: Media, key: String, choiceName: String): Media {
        if (key == current(media)) return media
        val ids = mediaRepository.getExternalIdsByMediaIds(listOf(media.id))[media.id].orEmpty()
            .associate { it.provider to it.externalId }
        val anilist = ids["anilist"]?.toLongOrNull()
        val mal = ids["mal"]?.toLongOrNull()
        val (sourceId, url) = if (key == WatchChoice.ADDONS) {
            val id = anilist ?: throw WatchSourceNotFound(choiceName)
            // Add-ons take Kitsu ids: without one they would find nothing.
            val kitsuId = kitsu.entry(id, mal)?.id
                ?: showInfo.aniZipJson(id, mal)?.let(AnimeStremioBridge::parse)?.kitsu
            if (kitsuId == null) throw WatchSourceNotFound(choiceName)
            MediaSources.ANILIST_ID to AniListAnimeProvider.url(id)
        } else {
            val target = WatchChoice.sourceId(key) ?: throw WatchSourceNotFound(choiceName)
            val catalogMedia = anilist?.let { runCatching { catalog.media(it.toInt()) }.getOrNull() }
                ?: CatalogMedia(id = 0, idMal = mal, romaji = media.title)
            val match = matcher.matchOn(catalogMedia, target) ?: throw WatchSourceNotFound(choiceName)
            target to match.url
        }
        val oldKey = key(media.sourceId, media.url)
        val newKey = key(sourceId, url)
        preferences.addonsOnly(newKey).set(key == WatchChoice.ADDONS)
        if (sourceId == media.sourceId && url == media.url) return media
        val category = preferences.preferredCategory(oldKey).get()
        val provider = providers.require(sourceId)
        val options = MediaOptions(category = category.ifBlank { null })
        val detail = provider.getDetail(url, options)
        val episodes = detail.episodes.ifEmpty { provider.episodesOf(url, options) }
        if (episodes.isEmpty()) throw WatchSourceNotFound(choiceName)
        val moved = sync.moveTo(media, sourceId, url, detail, episodes)
        if (category.isNotBlank()) preferences.preferredCategory(newKey).set(category)
        return moved
    }

    companion object {
        fun key(sourceId: Long, url: String) = "$sourceId|$url"
    }
}
