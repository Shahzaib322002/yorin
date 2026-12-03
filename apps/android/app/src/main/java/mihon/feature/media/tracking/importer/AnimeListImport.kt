package mihon.feature.media.tracking.importer

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackerApi
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import mihon.feature.media.runtime.MediaItem
import mihon.feature.media.runtime.MediaSourceHost
import mihon.feature.media.runtime.MediaSourceManager
import mihon.feature.media.tracking.MediaTrackingManager
import mihon.feature.media.tracking.TrackingRules
import mihon.feature.media.ui.MediaPreferences
import mihon.feature.media.ui.detail.MediaSync
import mihon.feature.media.ui.library.MediaLibraryGrouping
import mihon.feature.media.ui.library.WatchStatus
import mihon.feature.tracklibrary.TitleMatcher
import shiori.domain.media.repository.MediaCategoryRepository
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository
import shiori.domain.media.repository.MediaTrackRepository
import kotlin.math.abs

/** Picks the source entry for a list entry: the best strong title match, with the year as a tie-breaker guard. */
object AnimeImportMatcher {

    data class Candidate(val sourceId: Long, val item: MediaItem)

    fun best(entry: AnimeListEntry, candidates: List<Candidate>): Candidate? {
        val ours = listOf(entry.title) + entry.altTitles
        return candidates
            .filter { candidate ->
                val year = candidate.item.year
                entry.year == null || year == null || abs(year - entry.year) <= 1
            }
            .map { it to TitleMatcher.score(ours, listOfNotNull(it.item.title, it.item.englishTitle)) }
            .filter { (_, score) -> TitleMatcher.isStrong(score) }
            .maxByOrNull { (_, score) -> score }
            ?.first
    }

    /** The seeded library category for a list status; rewatching is still watching. */
    fun category(status: AnimeStatus): WatchStatus = when (status) {
        AnimeStatus.WATCHING, AnimeStatus.REWATCHING -> WatchStatus.WATCHING
        AnimeStatus.COMPLETED -> WatchStatus.COMPLETED
        AnimeStatus.ON_HOLD -> WatchStatus.ON_HOLD
        AnimeStatus.DROPPED -> WatchStatus.DROPPED
        AnimeStatus.PLAN_TO_WATCH -> WatchStatus.PLAN_TO_WATCH
    }
}

/** "Track your library" → Anime: imports an AniList / MAL anime list into the media library, best effort. */
@Inject
@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
class AnimeImportViewModel(
    private val tracking: MediaTrackingManager,
    private val sources: MediaSourceManager,
    private val sync: MediaSync,
    private val mediaRepository: MediaRepository,
    private val episodeRepository: MediaEpisodeRepository,
    private val categoryRepository: MediaCategoryRepository,
    private val trackRepository: MediaTrackRepository,
    private val preferences: MediaPreferences,
) : ViewModel() {

    data class State(
        val trackers: List<AnimeTrackerApi> = emptyList(),
        val running: Boolean = false,
        val done: Int = 0,
        val total: Int = 0,
        val added: Int = 0,
        val finished: Boolean = false,
        val unmatched: List<String> = emptyList(),
        val noSources: Boolean = false,
        val error: String? = null,
    )

    private val _state = MutableStateFlow(State(trackers = tracking.loggedIn().filter { it.canImport }))
    val state: StateFlow<State> = _state.asStateFlow()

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
        sources.start()
        val hosts = sources.installed.value.orEmpty().values
            .map { it.host }
            .filter { host -> host.info.type.isEmpty() || host.info.type.any { it.equals("anime", true) } }
        if (hosts.isEmpty()) {
            _state.update { it.copy(noSources = true) }
            return
        }
        val list = api.list()
        val favorites = mediaRepository.getFavorites()
        val linked = trackRepository.getByMediaIds(favorites.map { it.id }).values.flatten()
            .filter { it.trackerId == api.trackerId }
            .map { it.remoteId }
            .toSet()
        val todo = list.filter { it.remoteId !in linked && it.status != AnimeStatus.DROPPED }
        val categories = MediaLibraryGrouping.parseStatusCategories(preferences.statusCategories.get())
        _state.update { it.copy(total = todo.size) }
        todo.forEach { entry ->
            val ok = try {
                importOne(api, entry, hosts, categories)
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
        hosts: List<MediaSourceHost>,
        categories: Map<WatchStatus, Long>,
    ): Boolean {
        val candidates = hosts.flatMap { host ->
            runCatching { host.search(entry.title) }.getOrDefault(emptyList())
                .take(8)
                .map { AnimeImportMatcher.Candidate(host.id, it) }
                .also { delay(SOURCE_PACE_MS) }
        }
        val match = AnimeImportMatcher.best(entry, candidates) ?: return false
        val host = hosts.first { it.id == match.sourceId }
        val detail = host.getDetail(match.item.url)
        // A source that says which MAL entry it is must agree.
        if (entry.malId != null && detail.malId != null && entry.malId != detail.malId) return false
        val episodes = detail.episodes.ifEmpty {
            if ("getEpisodes" in host.description.methods) host.getEpisodes(match.item.url) else emptyList()
        }
        val media = sync.store(match.sourceId, match.item.url, detail, host.info, episodes, favorite = true)
        categories[AnimeImportMatcher.category(entry.status)]?.let {
            categoryRepository.setMediaCategories(media.id, listOf(it))
        }
        tracking.linkFromList(media, api, entry)
        val stored = episodeRepository.getByMediaId(media.id)
        TrackingRules.catchUpEpisodes(stored, entry.progress, null).forEach {
            episodeRepository.updateProgress(it.id, true, it.positionMs, it.durationMs)
        }
        return true
    }

    companion object {
        private const val SOURCE_PACE_MS = 250L
    }
}
