package mihon.feature.media.switcher

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import mihon.feature.media.anilist.AniListAnimeProvider
import mihon.feature.media.discover.AniListCatalogClient
import mihon.feature.media.discover.AnimeLookup
import mihon.feature.media.discover.CatalogMatch
import mihon.feature.media.discover.CatalogMatcher
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.runtime.MediaOptions
import mihon.feature.media.stremio.AnimeStremio
import mihon.feature.media.stremio.AnimeStremioBridge
import mihon.feature.media.stremio.KitsuMappingClient
import mihon.feature.media.ui.MediaPreferences
import mihon.feature.media.ui.detail.MediaProviders
import mihon.feature.media.ui.detail.MediaShowInfo
import mihon.feature.media.ui.detail.MediaSync
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaSources
import shiori.domain.media.repository.MediaRepository
import java.util.concurrent.ConcurrentHashMap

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

/** A switch's result: the moved entry and, when it was matched now, the source's entry AniList's title matched. */
data class Switched(val media: Media, val match: CatalogMatch? = null)

/** "Matched: <title> · <source>" with what "Not right? Choose another" searches. */
data class MatchNote(val match: CatalogMatch, val identity: CatalogMedia) {
    fun choice() = EntryChoice(match.sourceId, match.sourceName, identity.romaji ?: identity.title, identity, null)
}

/** Why the user picks a source's entry from its search instead of an automatic match (`docs/anime-match.md`). */
enum class Fallback { ANILIST_UNAVAILABLE, ANILIST_UNKNOWN, NO_MATCH }

/** The source's entry has to be chosen from its search for [query]; [identity] is AniList's title when it knew it. */
class WatchNeedsChoice(
    val sourceId: Long,
    val sourceName: String,
    val query: String,
    val identity: CatalogMedia?,
    val reason: Fallback,
) : Exception("Choose $query on $sourceName ($reason)")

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
    private val kitsu: KitsuMappingClient,
    private val showInfo: MediaShowInfo,
) {

    private val notes = ConcurrentHashMap<String, MatchNote>()

    /** The automatic match that brought the title to this entry in this session, for "Matched: … · Not right?". */
    fun note(sourceId: Long, url: String): MatchNote? = notes[key(sourceId, url)]

    fun forgetNote(sourceId: Long, url: String) {
        notes.remove(key(sourceId, url))
    }

    fun supports(media: Media) = media.kind == MediaKind.ANIME && media.sourceId != MediaSources.STREMIO_ID

    /** The Stremio add-ons (when one is on for anime), then the installed anime sources. */
    suspend fun choices(addonsName: String): List<WatchChoice> {
        val addons = providers.stremio.streamAddons().any { AnimeStremio.useForAnime(it.manifest) }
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
     * Moves [media] to [key]'s source. A source's entry is the one matching the title AniList identifies
     * (`docs/anime-match.md`); without AniList, or without a confident match, nothing moves and the user chooses.
     * @throws WatchSourceNotFound when that source (or the add-ons) doesn't have the title.
     * @throws WatchNeedsChoice when the user has to pick the source's entry from its search.
     */
    suspend fun switch(media: Media, key: String, choiceName: String): Switched {
        if (key == current(media)) return Switched(media)
        val ids = externalIds(media)
        val anilist = ids["anilist"]?.toLongOrNull()
        val mal = ids["mal"]?.toLongOrNull()
        if (key == WatchChoice.ADDONS) {
            val id = anilist ?: throw WatchSourceNotFound(choiceName)
            // Add-ons take Kitsu ids: without one they would find nothing.
            val kitsuId = kitsu.entry(id, mal)?.id
                ?: showInfo.aniZipJson(id, mal)?.let(AnimeStremioBridge::parse)?.kitsu
            if (kitsuId == null) throw WatchSourceNotFound(choiceName)
            return Switched(
                moveTo(media, MediaSources.ANILIST_ID, AniListAnimeProvider.url(id), choiceName, addonsOnly = true),
            )
        }
        val target = WatchChoice.sourceId(key) ?: throw WatchSourceNotFound(choiceName)
        anilist?.let { matcher.storedOn(it.toInt(), target) }?.let { stored ->
            return Switched(moveTo(media, target, stored.url, choiceName))
        }
        val lookup = AnimeLookup.resolve(
            anilistId = anilist,
            titles = listOf(media.title),
            byId = catalog::media,
            search = { catalog.search(it, adult = false) },
        )
        val identity = (lookup as? AnimeLookup.Found)?.media
            ?: throw WatchNeedsChoice(target, choiceName, media.title, null, lookup.reason())
        val match = matcher.matchOn(identity, target)
            ?: throw WatchNeedsChoice(target, choiceName, identity.romaji ?: media.title, identity, Fallback.NO_MATCH)
        matcher.remember(identity, target, match.url)
        notes[key(target, match.url)] = MatchNote(match, identity)
        return Switched(moveTo(media, target, match.url, choiceName), match)
    }

    /** "Not right? Choose another" or a fallback pick: moves [media] to the entry the user chose on [sourceId]. */
    suspend fun switchToChosen(
        media: Media,
        sourceId: Long,
        name: String,
        url: String,
        identity: CatalogMedia?,
    ): Media {
        identity?.let { matcher.choose(it, sourceId, url) }
        return moveTo(media, sourceId, url, name)
    }

    private suspend fun externalIds(media: Media) =
        mediaRepository.getExternalIdsByMediaIds(listOf(media.id))[media.id].orEmpty()
            .associate { it.provider to it.externalId }

    private fun AnimeLookup.reason() =
        if (this == AnimeLookup.Unavailable) Fallback.ANILIST_UNAVAILABLE else Fallback.ANILIST_UNKNOWN

    private suspend fun moveTo(
        media: Media,
        sourceId: Long,
        url: String,
        name: String,
        addonsOnly: Boolean = false,
    ): Media {
        val oldKey = key(media.sourceId, media.url)
        val newKey = key(sourceId, url)
        preferences.addonsOnly(newKey).set(addonsOnly)
        if (sourceId == media.sourceId && url == media.url) return media
        val category = preferences.preferredCategory(oldKey).get()
        val provider = providers.require(sourceId)
        val options = MediaOptions(category = category.ifBlank { null })
        val detail = provider.getDetail(url, options)
        val episodes = detail.episodes.ifEmpty { provider.episodesOf(url, options) }
        if (episodes.isEmpty()) throw WatchSourceNotFound(name)
        val moved = sync.moveTo(media, sourceId, url, detail, episodes)
        if (category.isNotBlank()) preferences.preferredCategory(newKey).set(category)
        return moved
    }

    companion object {
        fun key(sourceId: Long, url: String) = "$sourceId|$url"
    }
}
