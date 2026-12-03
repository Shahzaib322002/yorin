package mihon.feature.media.ui.library

import android.content.Context
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import mihon.feature.media.seasons.AnimeSeasonGrouping
import mihon.feature.media.seasons.AnimeSeasonsStore
import mihon.feature.media.tracking.MediaTrackingManager
import mihon.feature.media.ui.MediaPreferences
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaCategory
import shiori.domain.media.model.MediaKind
import shiori.domain.media.repository.MediaCategoryRepository
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR

@Inject
@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
class MediaLibraryViewModel(
    private val context: Context,
    private val mediaRepository: MediaRepository,
    private val episodeRepository: MediaEpisodeRepository,
    private val categoryRepository: MediaCategoryRepository,
    private val preferences: MediaPreferences,
    private val tracking: MediaTrackingManager,
    private val seasons: AnimeSeasonsStore,
) : ViewModel() {

    data class State(
        val loading: Boolean = true,
        /** The library's cards: one per anime franchise while "Group anime seasons" is on. */
        val entries: List<MediaLibraryEntry> = emptyList(),
        /** Every entry on its own, for Continue watching. */
        val ungrouped: List<MediaLibraryEntry> = emptyList(),
        val categories: List<MediaCategory> = emptyList(),
        val statusCategories: Map<WatchStatus, Long> = emptyMap(),
    )

    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state.asStateFlow()

    private val refreshes = MutableStateFlow(0)
    private val seedLock = Mutex()

    init {
        viewModelScope.launch {
            seedCategories()
            combine(
                mediaRepository.getFavoritesAsFlow(),
                refreshes,
                tracking.revision,
                preferences.libraryGroupSeasons.changes(),
            ) { favorites, _, _, group -> favorites to group }
                .collect { (favorites, group) -> load(favorites, group) }
        }
    }

    /** Re-reads progress, which the player writes without touching the favourites query. */
    fun refresh() = refreshes.update { it + 1 }

    private suspend fun load(favorites: List<Media>, groupSeasons: Boolean) {
        val ids = favorites.map { it.id }
        val episodes = episodeRepository.getByMediaIds(ids)
        val history = episodeRepository.getHistoryByMediaIds(ids)
        val categories = categoryRepository.getAll()
        val assigned = categoryRepository.getByMediaIds(ids)
        val badges = tracking.badges(favorites)
        val entries = favorites.map { media ->
            MediaLibraryGrouping.entry(
                media = media,
                episodes = episodes[media.id].orEmpty(),
                history = history[media.id].orEmpty(),
                categoryIds = assigned[media.id].orEmpty().map { it.id },
            ).copy(trackBadge = badges[media.id])
        }
        _state.value = State(
            loading = false,
            entries = if (groupSeasons) groupSeasons(entries) else entries,
            ungrouped = entries,
            categories = categories,
            statusCategories = MediaLibraryGrouping.parseStatusCategories(preferences.statusCategories.get()),
        )
    }

    /**
     * One card per anime franchise from the cached season rows; franchises not cached yet are looked up slowly in
     * the background and the library reloads once any arrive.
     */
    private suspend fun groupSeasons(entries: List<MediaLibraryEntry>): List<MediaLibraryEntry> {
        val anime = entries.filter { it.media.kind == MediaKind.ANIME }.map { it.media.id }
        val anilistIds = mediaRepository.getExternalIdsByMediaIds(anime).mapNotNull { (mediaId, ids) ->
            ids.firstOrNull { it.provider == "anilist" }?.externalId?.toLongOrNull()?.let { mediaId to it }
        }.toMap()
        if (fillJob?.isActive != true) {
            fillJob = viewModelScope.launch { if (seasons.fill(anilistIds.values)) refresh() }
        }
        return AnimeSeasonGrouping.group(entries, AnimeSeasonGrouping.memberships(anilistIds, seasons::cached))
    }

    private var fillJob: Job? = null

    /** The five status categories, once; the user may rename or reorder them later like any other. */
    private suspend fun seedCategories() = seedLock.withLock {
        if (preferences.statusCategories.get().isNotEmpty()) return@withLock
        val existing = categoryRepository.getAll()
        val names = mapOf(
            WatchStatus.WATCHING to MR.strings.media_status_watching,
            WatchStatus.PLAN_TO_WATCH to MR.strings.media_status_plan_to_watch,
            WatchStatus.COMPLETED to MR.strings.media_status_completed,
            WatchStatus.ON_HOLD to MR.strings.media_status_on_hold,
            WatchStatus.DROPPED to MR.strings.media_status_dropped,
        )
        val ids = names.mapValues { (_, res) ->
            val name = context.stringResource(res)
            existing.firstOrNull { it.name == name }?.id ?: categoryRepository.insert(name, 0)
        }
        preferences.statusCategories.set(MediaLibraryGrouping.formatStatusCategories(ids))
    }

    private val editor = MediaCategoryEditor(categoryRepository)

    /** The multi-select categories sheet: [checked] added to every title, [unchecked] removed. */
    fun setCategories(mediaIds: List<Long>, checked: Set<Long>, unchecked: Set<Long>) {
        viewModelScope.launch {
            editor.apply(mediaIds, checked, unchecked)
            refresh()
        }
    }

    fun addCategory(name: String) {
        viewModelScope.launch {
            editor.create(name)
            refresh()
        }
    }

    fun removeFromLibrary(mediaIds: Collection<Long>) {
        val byId = _state.value.entries.associateBy { it.media.id }
        viewModelScope.launch {
            mediaIds.mapNotNull { byId[it]?.media }.forEach { mediaRepository.update(it.copy(favorite = false)) }
        }
    }

    fun markWatched(mediaIds: Collection<Long>, seen: Boolean) {
        viewModelScope.launch {
            episodeRepository.getByMediaIds(mediaIds.toList()).values.flatten().filter { it.seen != seen }.forEach {
                episodeRepository.updateProgress(it.id, seen, if (seen) it.positionMs else 0, it.durationMs)
            }
            refresh()
        }
    }
}
