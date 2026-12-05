package mihon.feature.trackerimport

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import eu.kanade.domain.manga.interactor.UpdateManga
import eu.kanade.domain.source.interactor.GetEnabledSources
import eu.kanade.domain.track.interactor.AddTracks
import eu.kanade.tachiyomi.data.track.TrackerManager
import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackers
import eu.kanade.tachiyomi.data.track.anime.ExternalIdTracker
import eu.kanade.tachiyomi.data.track.model.TrackSearch
import eu.kanade.tachiyomi.source.CatalogueSource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import logcat.LogPriority
import mihon.domain.manga.model.toDomainManga
import mihon.domain.source.interactor.UpdateMangaFromRemote
import mihon.feature.media.discover.CatalogMatcher
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.runtime.MediaSourceManager
import mihon.feature.media.tracking.MediaTrackingManager
import mihon.feature.media.tracking.importer.MediaListImporter
import mihon.feature.media.ui.MediaPreferences
import mihon.feature.media.ui.library.MediaLibraryGrouping
import mihon.feature.media.ui.library.WatchStatus
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaKind
import shiori.domain.media.repository.MediaRepository
import shiori.domain.media.repository.MediaTrackRepository
import tachiyomi.core.common.util.system.logcat
import tachiyomi.domain.category.interactor.CreateCategoryWithName
import tachiyomi.domain.category.interactor.GetCategories
import tachiyomi.domain.category.interactor.SetMangaCategories
import tachiyomi.domain.chapter.interactor.GetChaptersByMangaId
import tachiyomi.domain.chapter.interactor.SetMangaDefaultChapterFlags
import tachiyomi.domain.chapter.interactor.UpdateChapter
import tachiyomi.domain.chapter.model.ChapterUpdate
import tachiyomi.domain.manga.interactor.GetLibraryManga
import tachiyomi.domain.manga.interactor.NetworkToLocalManga
import tachiyomi.domain.manga.model.Manga
import tachiyomi.domain.source.model.Pin
import tachiyomi.domain.track.interactor.GetTracksPerManga
import tachiyomi.source.local.isLocal

/**
 * Settings › Tracking › Import from trackers: reads the lists of every logged-in tracker, then adds what isn't in
 * the library yet (or links what is) in a background worker. Nothing is removed and no progress moves back.
 */
@Inject
@SingleIn(AppScope::class)
class TrackerImportManager(
    private val trackerManager: TrackerManager,
    private val tracking: MediaTrackingManager,
    private val mediaImporter: MediaListImporter,
    private val catalogMatcher: CatalogMatcher,
    private val mediaSources: MediaSourceManager,
    private val mediaRepository: MediaRepository,
    private val mediaTracks: MediaTrackRepository,
    private val mediaPreferences: MediaPreferences,
    private val getEnabledSources: GetEnabledSources,
    private val sourceManager: tachiyomi.domain.source.service.SourceManager,
    private val getLibraryManga: GetLibraryManga,
    private val getTracksPerManga: GetTracksPerManga,
    private val networkToLocalManga: NetworkToLocalManga,
    private val setMangaDefaultChapterFlags: SetMangaDefaultChapterFlags,
    private val updateMangaFromRemote: UpdateMangaFromRemote,
    private val updateManga: UpdateManga,
    private val getCategories: GetCategories,
    private val createCategory: CreateCategoryWithName,
    private val setMangaCategories: SetMangaCategories,
    private val getChapters: GetChaptersByMangaId,
    private val updateChapter: UpdateChapter,
    private val addTracks: AddTracks,
) {

    sealed interface Phase {
        data object Idle : Phase
        data object Loading : Phase
        data class Preview(val items: List<ImportItem>, val failed: List<String>) : Phase
        data class Running(val done: Int, val total: Int, val title: String?) : Phase
        data class Done(val results: List<ImportResult>) : Phase
    }

    private val _phase = MutableStateFlow<Phase>(Phase.Idle)
    val phase: StateFlow<Phase> = _phase.asStateFlow()

    /** What the worker imports next; kept in memory, so the worker is a no-op after the app process died. */
    private var plan: List<ImportItem>? = null

    suspend fun load() {
        if (_phase.value is Phase.Running) return
        _phase.value = Phase.Loading
        val failed = mutableListOf<String>()
        suspend fun <T> fetch(name: String, block: suspend () -> List<T>): List<T> = try {
            block()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            logcat(LogPriority.WARN, e) { "Import from trackers: $name list failed" }
            failed += name
            emptyList()
        }

        val manga = buildMap {
            trackerManager.aniList.takeIf { it.isLoggedIn }
                ?.let { put(it.id, fetch(it.name) { it.animeApi.mangaList() }) }
            trackerManager.myAnimeList.takeIf { it.isLoggedIn }
                ?.let { put(it.id, fetch(it.name) { it.mangaList() }) }
        }
        val anime = tracking.loggedIn(MediaKind.ANIME)
            .filter { it.canImport && it !is ExternalIdTracker }
            .associate { api ->
                api.trackerId to fetch(api.name) { api.list() }.filter { it.kind == null || it.kind == MediaKind.ANIME }
            }
        val tv = tracking.loggedIn()
            .filter { it is ExternalIdTracker && it.canImport }
            .associate { api -> api.trackerId to fetch(api.name) { api.list() }.filter(mediaImporter::isTv) }

        val items = TrackerImportRules.dedupe(ImportKind.MANGA, manga) +
            TrackerImportRules.dedupe(ImportKind.ANIME, anime) +
            TrackerImportRules.dedupe(ImportKind.MOVIES_TV, tv)
        _phase.value = Phase.Preview(items, failed)
    }

    /** Hands [items] to the worker; returns false when an import is already running. */
    fun prepare(items: List<ImportItem>): Boolean {
        if (_phase.value is Phase.Running) return false
        plan = items
        _phase.value = Phase.Running(0, items.size, null)
        return true
    }

    fun reset() {
        if (_phase.value !is Phase.Running) _phase.value = Phase.Idle
    }

    /** The worker's job: imports the prepared plan, reporting each title through [onProgress]. */
    suspend fun run(onProgress: (done: Int, total: Int, title: String) -> Unit) {
        val items = plan ?: return reset()
        plan = null
        val results = mutableListOf<ImportResult>()
        try {
            val context = RunCache()
            items.forEachIndexed { index, item ->
                _phase.value = Phase.Running(index, items.size, item.title)
                onProgress(index, items.size, item.title)
                val outcome = try {
                    when (item.kind) {
                        ImportKind.MANGA -> importManga(item, context)
                        ImportKind.ANIME -> importAnime(item, context)
                        ImportKind.MOVIES_TV -> importTv(item, context)
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    logcat(LogPriority.WARN, e) { "Import from trackers: ${item.title} failed" }
                    ImportOutcome.NOT_FOUND
                }
                results += ImportResult(item.kind, item.title, outcome)
            }
        } finally {
            _phase.value = Phase.Done(results)
        }
    }

    /** What one run looks up once. */
    private inner class RunCache {
        var library: List<Manga>? = null
        var mangaTracks: Map<Long, List<tachiyomi.domain.track.model.Track>>? = null
        var sources: List<CatalogueSource>? = null
        val categoryIds = mutableMapOf<String, Long>()
        var mediaLinks: Map<Pair<Long, Long>, Long>? = null
        var watchCategories: Map<WatchStatus, Long>? = null
        var hosts: List<mihon.feature.media.runtime.MediaSourceHost>? = null
    }

    private suspend fun importManga(item: ImportItem, context: RunCache): ImportOutcome {
        val library = context.library ?: getLibraryManga.await().map { it.manga }.also { context.library = it }
        val tracks = context.mangaTracks ?: getTracksPerManga.await().also { context.mangaTracks = it }
        val linked = library.firstOrNull { manga ->
            tracks[manga.id].orEmpty().any { track -> item.entries[track.trackerId]?.remoteId == track.remoteId }
        }
        val inLibrary = linked ?: TrackerImportRules.bestMatch(item.titles, library.map { listOf(it.title) })
            ?.let { library[it] }
        if (inLibrary != null) {
            bindManga(item, inLibrary.id, tracks[inLibrary.id].orEmpty().map { it.trackerId }.toSet())
            return ImportOutcome.LINKED
        }

        val sources = context.sources ?: mangaSources().also { context.sources = it }
        val queries = listOfNotNull(item.title, item.titles.firstOrNull { it != item.title }).distinct()
        for (source in sources) {
            val found = queries.firstNotNullOfOrNull { query ->
                val results = try {
                    source.getSearchManga(1, query, source.getFilterList()).mangas.take(SEARCH_RESULTS)
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    emptyList()
                }
                delay(SOURCE_PACE_MS)
                TrackerImportRules.bestMatch(item.titles, results.map { listOf(it.title) })?.let { results[it] }
            } ?: continue
            val manga = networkToLocalManga(found.toDomainManga(source.id))
            if (manga.favorite) {
                bindManga(item, manga.id, emptySet())
                return ImportOutcome.LINKED
            }
            setMangaDefaultChapterFlags.await(manga)
            updateMangaFromRemote(source, manga, fetchDetails = true, fetchChapters = true)
            updateManga.awaitUpdateFavorite(manga.id, true)
            setMangaCategories.await(manga.id, listOf(categoryId(item.status, context)))
            // Bound before the chapters are marked, so the tracker doesn't read them as new local progress.
            bindManga(item, manga.id, emptySet())
            val chapters = getChapters.await(manga.id).map { Triple(it.id, it.chapterNumber, it.read) }
            TrackerImportRules.chaptersToMarkRead(chapters, item.progress)
                .takeIf { it.isNotEmpty() }
                ?.let { ids -> updateChapter.awaitAll(ids.map { id -> ChapterUpdate(id) { read = true } }) }
            return ImportOutcome.ADDED
        }
        return ImportOutcome.NOT_FOUND
    }

    private suspend fun bindManga(item: ImportItem, mangaId: Long, alreadyBound: Set<Long>) {
        item.entries.filterKeys { it !in alreadyBound }.forEach { (trackerId, entry) ->
            val tracker = trackerManager.get(trackerId) ?: return@forEach
            val search = TrackSearch.create(trackerId).apply {
                remote_id = entry.remoteId
                title = entry.title
                tracking_url = entry.remoteUrl
                total_chapters = entry.totalEpisodes.toLong()
                cover_url = entry.cover.orEmpty()
                manga_id = mangaId
            }
            try {
                addTracks.bind(tracker, search, mangaId)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                logcat(LogPriority.WARN, e) { "Import from trackers: bind to ${tracker.name} failed" }
            }
        }
    }

    /** The installed catalogue sources, pinned ones first, each in the Browse order. */
    private suspend fun mangaSources(): List<CatalogueSource> = getEnabledSources.subscribe().first()
        .filterNot { it.isUsedLast || it.isLocal() }
        .sortedBy { if (Pin.Pinned in it.pin) 0 else 1 }
        .mapNotNull { sourceManager.get(it.id) as? CatalogueSource }

    private suspend fun categoryId(status: ImportStatus, context: RunCache): Long {
        val name = TrackerImportRules.mangaCategory(status)
        context.categoryIds[name]?.let { return it }
        val existing = getCategories.await().firstOrNull { it.name.equals(name, ignoreCase = true) }
            ?: run {
                createCategory.await(name)
                getCategories.await().first { it.name.equals(name, ignoreCase = true) }
            }
        return existing.id.also { context.categoryIds[name] = it }
    }

    private suspend fun mediaLinks(context: RunCache): Map<Pair<Long, Long>, Long> = context.mediaLinks ?: run {
        val favorites = mediaRepository.getFavorites()
        mediaTracks.getByMediaIds(favorites.map { it.id }).flatMap { (mediaId, list) ->
            list.map { (it.trackerId to it.remoteId) to mediaId }
        }.toMap().also { context.mediaLinks = it }
    }

    private fun watchCategories(context: RunCache): Map<WatchStatus, Long> = context.watchCategories
        ?: MediaLibraryGrouping.parseStatusCategories(mediaPreferences.statusCategories.get())
            .also { context.watchCategories = it }

    /** Links the trackers of [item] that [media] isn't linked to yet; [linked] was linked just now. */
    private suspend fun linkRest(item: ImportItem, media: Media, context: RunCache, linked: Long? = null) {
        val links = mediaLinks(context)
        item.entries.forEach { (trackerId, entry) ->
            if (trackerId == linked || links[trackerId to entry.remoteId] == media.id) return@forEach
            val api = tracking.api(trackerId) ?: return@forEach
            val listed = if (item.kind == ImportKind.MOVIES_TV) entry.copy(progress = 0, totalEpisodes = 0) else entry
            tracking.linkFromList(media, api, listed)
        }
    }

    private suspend fun importAnime(item: ImportItem, context: RunCache): ImportOutcome {
        val links = mediaLinks(context)
        val linkedId = item.entries.firstNotNullOfOrNull { (trackerId, entry) -> links[trackerId to entry.remoteId] }
        linkedId?.let { mediaRepository.getById(it) }?.let { media ->
            linkRest(item, media, context)
            mediaImporter.catchUp(media, item.progress)
            return ImportOutcome.LINKED
        }

        val categories = watchCategories(context)
        val anilist = item.anilistId?.let { id -> item.entries[AnimeTrackers.ANILIST]?.let { id to it } }
        val viaCatalog = anilist?.let { (id, entry) ->
            val match = catalogMatcher.match(catalogMedia(id, entry)) ?: return@let null
            val api = tracking.api(AnimeTrackers.ANILIST) ?: return@let null
            mediaSources.start()
            val host = mediaSources.source(match.sourceId) ?: return@let null
            mediaImporter.store(api, entry, host, match.url, categories)?.also {
                mediaRepository.upsertExternalId(MediaExternalId(it.id, CatalogMatcher.PROVIDER, id.toString()))
            }
        }
        if (viaCatalog != null) {
            linkRest(item, viaCatalog, context, linked = AnimeTrackers.ANILIST)
            return ImportOutcome.ADDED
        }
        val (trackerId, entry) = item.entries.entries.first().toPair()
        val api = tracking.api(trackerId) ?: return ImportOutcome.NOT_FOUND
        val hosts = context.hosts ?: mediaImporter.animeHosts().also { context.hosts = it }
        val media = mediaImporter.importAnime(api, entry, hosts, categories) ?: return ImportOutcome.NOT_FOUND
        linkRest(item, media, context, linked = trackerId)
        return ImportOutcome.ADDED
    }

    private suspend fun importTv(item: ImportItem, context: RunCache): ImportOutcome {
        val links = mediaLinks(context)
        val existing = item.entries.firstNotNullOfOrNull { (trackerId, entry) -> links[trackerId to entry.remoteId] }
            ?.let { mediaRepository.getById(it) }
            ?: item.entries.values.firstNotNullOfOrNull { mediaImporter.existingTv(it) }
        if (existing != null) {
            linkRest(item, existing, context)
            return ImportOutcome.LINKED
        }
        val (trackerId, entry) = item.entries.entries.first().toPair()
        val api = tracking.api(trackerId) ?: return ImportOutcome.NOT_FOUND
        if (!mediaImporter.importTv(api, entry, watchCategories(context))) return ImportOutcome.NOT_FOUND
        item.entries.values.firstNotNullOfOrNull { mediaImporter.existingTv(it) }?.let {
            linkRest(item, it, context, linked = trackerId)
        }
        return ImportOutcome.ADDED
    }

    private fun catalogMedia(id: Long, entry: AnimeListEntry) = CatalogMedia(
        id = id.toInt(),
        idMal = entry.malId,
        userPreferred = entry.title,
        synonyms = entry.altTitles,
        episodes = entry.totalEpisodes.takeIf { it > 0 },
        year = entry.year,
        seasonYear = entry.year,
        cover = entry.cover,
    )

    companion object {
        private const val SEARCH_RESULTS = 10
        private const val SOURCE_PACE_MS = 300L
    }
}
