package mihon.feature.media.tracking.importer

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackerApi
import eu.kanade.tachiyomi.data.track.anime.ExternalIdTracker
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import mihon.feature.media.tracking.MediaTrackingManager
import mihon.feature.media.tracking.tv.TvRec
import mihon.feature.media.tracking.tv.TvTrackers
import mihon.feature.media.ui.MediaPreferences
import mihon.feature.media.ui.library.MediaLibraryGrouping
import mihon.feature.media.ui.library.WatchStatus
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaSources
import shiori.domain.media.repository.MediaCategoryRepository
import shiori.domain.media.repository.MediaRepository
import shiori.domain.media.repository.MediaTrackRepository

/** How a Trakt / Simkl list entry becomes a Stremio (Cinemeta) library entry, keyed by its IMDb id. */
object TvImportMatcher {

    /** `series/tt…` or `movie/tt…`, the Stremio item url; null without an IMDb id. */
    fun stremioUrl(kind: MediaKind, imdbId: String?): String? {
        val id = imdbId?.trim()?.takeIf { it.matches(IMDB) } ?: return null
        return when (kind) {
            MediaKind.MOVIE -> "movie/$id"
            MediaKind.TV -> "series/$id"
            else -> null
        }
    }

    /** The ids stored with the entry: everything the list gave, plus the Stremio meta id. */
    fun externalIds(entry: AnimeListEntry, imdbId: String): Map<String, String> = buildMap {
        putAll(entry.externalIds.filterValues { it.isNotBlank() })
        put("imdb", imdbId)
        val type = if (entry.kind == MediaKind.MOVIE) "movie" else "series"
        put(MediaExternalId.STREMIO_PREFIX + type, imdbId)
    }

    /** The library entry made for a list entry; its episodes come from Cinemeta when it is opened. */
    fun media(entry: AnimeListEntry, url: String, imdbId: String, now: Long): Media =
        Media.create(MediaSources.STREMIO_ID, url, entry.title.ifBlank { imdbId }).copy(
            kind = entry.kind ?: MediaKind.TV,
            year = entry.year,
            thumbnailUrl = entry.cover ?: TvRec.posterFor(imdbId),
            favorite = true,
            dateAdded = now,
        )

    private val IMDB = Regex("tt\\d{5,}")
}

/** "Track your library" → Movies & TV: imports the Trakt / Simkl watchlist and what's being watched. */
@Inject
@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
class TvImportViewModel(
    private val tracking: MediaTrackingManager,
    private val tvTrackers: TvTrackers,
    private val mediaRepository: MediaRepository,
    private val categoryRepository: MediaCategoryRepository,
    private val trackRepository: MediaTrackRepository,
    private val preferences: MediaPreferences,
) : ViewModel() {

    private val _state = MutableStateFlow(
        AnimeImportViewModel.State(
            trackers = tracking.loggedIn().filter {
                it is ExternalIdTracker && it.canImport && (MediaKind.TV in it.kinds)
            },
        ),
    )
    val state: StateFlow<AnimeImportViewModel.State> = _state.asStateFlow()

    private var job: Job? = null

    fun start(api: AnimeTrackerApi) {
        if (job?.isActive == true) return
        job = viewModelScope.launch {
            _state.update { it.copy(running = true, finished = false, done = 0, added = 0, unmatched = emptyList()) }
            try {
                run(api)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _state.update { it.copy(error = e.message ?: e::class.simpleName) }
            } finally {
                _state.update { it.copy(running = false, finished = true) }
            }
        }
    }

    fun stop() {
        job?.cancel()
    }

    private suspend fun run(api: AnimeTrackerApi) {
        val list = api.list().filter { it.kind == MediaKind.TV || it.kind == MediaKind.MOVIE }
        val favorites = mediaRepository.getFavorites()
        val linked = trackRepository.getByMediaIds(favorites.map { it.id }).values.flatten()
            .filter { it.trackerId == api.trackerId }
            .map { it.remoteId }
            .toSet()
        val todo = list.filter { it.remoteId !in linked }
        val categories = MediaLibraryGrouping.parseStatusCategories(preferences.statusCategories.get())
        _state.update { it.copy(total = todo.size) }
        todo.forEach { entry ->
            val ok = try {
                importOne(api, entry, categories)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                false
            }
            _state.update {
                it.copy(
                    done = it.done + 1,
                    added = it.added + if (ok) 1 else 0,
                    unmatched = if (ok) it.unmatched else it.unmatched + entry.title,
                )
            }
        }
    }

    private suspend fun importOne(
        api: AnimeTrackerApi,
        entry: AnimeListEntry,
        categories: Map<WatchStatus, Long>,
    ): Boolean {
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
}
