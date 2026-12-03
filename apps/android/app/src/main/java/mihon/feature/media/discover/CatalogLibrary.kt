package mihon.feature.media.discover

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackers
import mihon.feature.media.runtime.MediaSourceManager
import mihon.feature.media.tracking.MediaTrackingManager
import mihon.feature.media.ui.MediaPreferences
import mihon.feature.media.ui.detail.MediaSync
import mihon.feature.media.ui.library.MediaLibraryEntry
import mihon.feature.media.ui.library.MediaLibraryGrouping
import mihon.feature.media.ui.library.WatchStatus
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaTrack
import shiori.domain.media.repository.MediaCategoryRepository
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository
import shiori.domain.media.repository.MediaTrackRepository

/** How the library relates to AniList ids: which titles it has, and which are bound to a tracker. */
data class LibraryLinks(
    /** AniList id → library entry id. */
    val inLibrary: Map<Int, Long> = emptyMap(),
    /** AniList ids with an AniList track, or a MAL track on the same entry. */
    val tracked: Set<Int> = emptySet(),
)

/** A "Because you watched" seed. */
data class DiscoverSeed(val anilistId: Int, val title: String)

enum class PlanResult { ADDED, ADDED_ON_ANILIST, ALREADY, NOT_FOUND }

object DiscoverSeeds {

    /** Up to [limit] library anime, most recent first, that were finished or scored 8+ (on a tracker or personally). */
    fun pick(
        entries: List<MediaLibraryEntry>,
        anilistIds: Map<Long, Int>,
        scores: Map<Long, Double>,
        limit: Int = 3,
    ): List<DiscoverSeed> = entries
        .filter { it.media.id in anilistIds }
        .filter { (it.total > 0 && it.seen >= it.total) || (scores[it.media.id] ?: 0.0) >= HIGH_SCORE }
        .sortedByDescending { maxOf(it.lastWatched, it.media.dateAdded) }
        .take(limit)
        .map { DiscoverSeed(anilistIds.getValue(it.media.id), it.media.title) }

    private const val HIGH_SCORE = 8.0
}

/** Library-side work for catalog titles: links, Because-you-watched seeds and "Add to Plan to watch". */
@Inject
@SingleIn(AppScope::class)
class CatalogLibrary(
    private val mediaRepository: MediaRepository,
    private val episodeRepository: MediaEpisodeRepository,
    private val trackRepository: MediaTrackRepository,
    private val categoryRepository: MediaCategoryRepository,
    private val preferences: MediaPreferences,
    private val sync: MediaSync,
    private val matcher: CatalogMatcher,
    private val manager: MediaSourceManager,
    private val tracking: MediaTrackingManager,
) {

    suspend fun links(): LibraryLinks {
        val favorites = mediaRepository.getFavorites().filter { it.kind == MediaKind.ANIME }
        val ids = favorites.map { it.id }
        val tracks = trackRepository.getByMediaIds(ids)
        val anilist = anilistIds(ids, tracks)
        val tracked = tracks.flatMap { (mediaId, list) ->
            list.mapNotNull { track ->
                when (track.trackerId) {
                    AnimeTrackers.ANILIST -> track.remoteId.toInt()
                    else -> anilist[mediaId]
                }
            }
        }.toSet()
        return LibraryLinks(anilist.entries.associate { (mediaId, anilistId) -> anilistId to mediaId }, tracked)
    }

    suspend fun seeds(limit: Int = 3): List<DiscoverSeed> {
        val favorites = mediaRepository.getFavorites().filter { it.kind == MediaKind.ANIME }
        val ids = favorites.map { it.id }
        val episodes = episodeRepository.getByMediaIds(ids)
        val history = episodeRepository.getHistoryByMediaIds(ids)
        val entries = favorites.map {
            MediaLibraryGrouping.entry(it, episodes[it.id].orEmpty(), history[it.id].orEmpty(), emptyList())
        }
        val tracks = trackRepository.getByMediaIds(ids)
        val scores = tracks.mapValues { (_, list) -> list.maxOfOrNull { it.score } ?: 0.0 }.toMutableMap()
        favorites.forEach { media ->
            tracking.personalScore(media)?.let { scores[media.id] = maxOf(scores[media.id] ?: 0.0, it.toDouble()) }
        }
        return DiscoverSeeds.pick(entries, anilistIds(ids, tracks), scores, limit)
    }

    /** In the library from its matched source (Plan to watch), else on the user's AniList list, else not found. */
    suspend fun addToPlanToWatch(media: CatalogMedia): PlanResult {
        if (media.id in links().inLibrary) return PlanResult.ALREADY
        val match = matcher.match(media)
        if (match != null) {
            val host = manager.source(match.sourceId) ?: return PlanResult.NOT_FOUND
            val detail = host.getDetail(match.url)
            val episodes = detail.episodes.ifEmpty {
                if ("getEpisodes" in host.description.methods) host.getEpisodes(match.url) else emptyList()
            }
            val stored = sync.store(match.sourceId, match.url, detail, host.info, episodes, favorite = true)
            mediaRepository.upsertExternalId(MediaExternalId(stored.id, CatalogMatcher.PROVIDER, media.id.toString()))
            media.idMal?.let { mediaRepository.upsertExternalId(MediaExternalId(stored.id, "mal", it.toString())) }
            MediaLibraryGrouping.parseStatusCategories(preferences.statusCategories.get())[WatchStatus.PLAN_TO_WATCH]
                ?.let { categoryRepository.setMediaCategories(stored.id, listOf(it)) }
            return PlanResult.ADDED
        }
        val anilist = tracking.loggedIn().firstOrNull { it.trackerId == AnimeTrackers.ANILIST }
            ?: return PlanResult.NOT_FOUND
        anilist.save(
            MediaTrack(
                id = 0,
                mediaId = 0,
                trackerId = AnimeTrackers.ANILIST,
                remoteId = media.id.toLong(),
                libraryId = null,
                title = media.title,
                lastEpisodeSeen = 0.0,
                totalEpisodes = (media.episodes ?: 0).toLong(),
                status = AnimeStatus.PLAN_TO_WATCH.value,
                score = 0.0,
                remoteUrl = "https://anilist.co/anime/${media.id}",
                startDate = 0,
                finishDate = 0,
                private = false,
            ),
        )
        return PlanResult.ADDED_ON_ANILIST
    }

    /** Library entry id → AniList id, from the stored external ids or else an AniList track. */
    private suspend fun anilistIds(mediaIds: List<Long>, tracks: Map<Long, List<MediaTrack>>): Map<Long, Int> {
        val external = mediaRepository.getExternalIdsByMediaIds(mediaIds).mapNotNull { (mediaId, list) ->
            list.firstOrNull { it.provider == CatalogMatcher.PROVIDER }?.externalId?.toIntOrNull()
                ?.let { mediaId to it }
        }.toMap()
        val tracked = tracks.mapNotNull { (mediaId, list) ->
            list.firstOrNull { it.trackerId == AnimeTrackers.ANILIST }?.let { mediaId to it.remoteId.toInt() }
        }.toMap()
        return tracked + external
    }
}
