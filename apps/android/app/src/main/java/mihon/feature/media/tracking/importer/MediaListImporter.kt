package mihon.feature.media.tracking.importer

import dev.zacsweers.metro.Inject
import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackerApi
import kotlinx.coroutines.delay
import mihon.feature.media.runtime.MediaSourceHost
import mihon.feature.media.runtime.MediaSourceManager
import mihon.feature.media.tracking.MediaTrackingManager
import mihon.feature.media.tracking.TrackingRules
import mihon.feature.media.tracking.tv.TvTrackers
import mihon.feature.media.ui.detail.MediaSync
import mihon.feature.media.ui.library.WatchStatus
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaSources
import shiori.domain.media.repository.MediaCategoryRepository
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository

/** Adds one tracker list entry to the media library: anime by source search, Movies & TV by IMDb id. */
@Inject
class MediaListImporter(
    private val tracking: MediaTrackingManager,
    private val sources: MediaSourceManager,
    private val sync: MediaSync,
    private val tvTrackers: TvTrackers,
    private val mediaRepository: MediaRepository,
    private val episodeRepository: MediaEpisodeRepository,
    private val categoryRepository: MediaCategoryRepository,
) {

    /** The installed sources that serve anime. */
    suspend fun animeHosts(): List<MediaSourceHost> {
        sources.start()
        return sources.installed.value.orEmpty().values
            .map { it.host }
            .filter { host -> host.info.type.isEmpty() || host.info.type.any { it.equals("anime", true) } }
    }

    /** Finds [entry] on [hosts] by title, adds it to the library and links it; null when nothing matched. */
    suspend fun importAnime(
        api: AnimeTrackerApi,
        entry: AnimeListEntry,
        hosts: List<MediaSourceHost>,
        categories: Map<WatchStatus, Long>,
    ): Media? {
        val candidates = hosts.flatMap { host ->
            runCatching { host.search(entry.title) }.getOrDefault(emptyList())
                .take(8)
                .map { AnimeImportMatcher.Candidate(host.id, it) }
                .also { delay(SOURCE_PACE_MS) }
        }
        val match = AnimeImportMatcher.best(entry, candidates) ?: return null
        val host = hosts.first { it.id == match.sourceId }
        return store(api, entry, host, match.item.url, categories)
    }

    /** Adds the source entry at [url] on [host] for [entry], files it by status, links it and catches up episodes. */
    suspend fun store(
        api: AnimeTrackerApi,
        entry: AnimeListEntry,
        host: MediaSourceHost,
        url: String,
        categories: Map<WatchStatus, Long>,
    ): Media? {
        val detail = host.getDetail(url)
        // A source that says which MAL entry it is must agree.
        if (entry.malId != null && detail.malId != null && entry.malId != detail.malId) return null
        val episodes = detail.episodes.ifEmpty {
            if ("getEpisodes" in host.description.methods) host.getEpisodes(url) else emptyList()
        }
        val media = sync.store(host.id, url, detail, host.info, episodes, favorite = true)
        categories[AnimeImportMatcher.category(entry.status)]?.let {
            categoryRepository.setMediaCategories(media.id, listOf(it))
        }
        tracking.linkFromList(media, api, entry)
        catchUp(media, entry.progress)
        return media
    }

    /** Marks the episodes a list progress covers as watched; never unmarks any. */
    suspend fun catchUp(media: Media, progress: Int) {
        val stored = episodeRepository.getByMediaId(media.id)
        TrackingRules.catchUpEpisodes(stored, progress, null).forEach {
            episodeRepository.updateProgress(it.id, true, it.positionMs, it.durationMs)
        }
    }

    /** Adds a Trakt / Simkl entry as a Stremio entry keyed by its IMDb id; false without one. */
    suspend fun importTv(api: AnimeTrackerApi, entry: AnimeListEntry, categories: Map<WatchStatus, Long>): Boolean {
        val kind = entry.kind ?: return false
        val imdb = entry.externalIds["imdb"]?.takeIf { it.startsWith("tt") }
            ?: entry.externalIds["tmdb"]?.toLongOrNull()?.takeIf { tvTrackers.tmdb.enabled }
                ?.let { tvTrackers.tmdb.imdbId(kind, it) }
            ?: return false
        val url = TvImportMatcher.stremioUrl(kind, imdb) ?: return false
        val existing = mediaRepository.getByUrlAndSourceId(url, MediaSources.STREMIO_ID)
        val media = when {
            existing == null -> {
                val id = mediaRepository.insert(TvImportMatcher.media(entry, url, imdb, System.currentTimeMillis()))
                mediaRepository.getById(id) ?: return false
            }
            !existing.favorite -> existing.copy(favorite = true, dateAdded = System.currentTimeMillis())
                .also { mediaRepository.update(it) }
            else -> existing
        }
        TvImportMatcher.externalIds(entry, imdb).forEach { (provider, value) ->
            mediaRepository.upsertExternalId(MediaExternalId(media.id, provider, value))
        }
        categories[AnimeImportMatcher.category(entry.status)]?.let {
            categoryRepository.setMediaCategories(media.id, listOf(it))
        }
        // List counts aren't episode codes; the pull below fills the real progress from the tracker.
        tracking.linkFromList(media, api, entry.copy(progress = 0, totalEpisodes = 0))
        runCatching { tracking.pull(media, linkExisting = false) }
        return true
    }

    /** The Stremio library entry an IMDb-keyed list entry would become, if it is already there. */
    suspend fun existingTv(entry: AnimeListEntry): Media? {
        val kind = entry.kind ?: return null
        val url = TvImportMatcher.stremioUrl(kind, entry.externalIds["imdb"]) ?: return null
        return mediaRepository.getByUrlAndSourceId(url, MediaSources.STREMIO_ID)?.takeIf { it.favorite }
    }

    fun isTv(entry: AnimeListEntry) = entry.kind == MediaKind.TV || entry.kind == MediaKind.MOVIE

    companion object {
        private const val SOURCE_PACE_MS = 250L
    }
}
