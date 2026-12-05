package mihon.feature.media.ui.browse

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Assisted
import dev.zacsweers.metro.AssistedFactory
import dev.zacsweers.metro.AssistedInject
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metrox.viewmodel.ManualViewModelAssistedFactory
import dev.zacsweers.metrox.viewmodel.ManualViewModelAssistedFactoryKey
import eu.kanade.tachiyomi.animesource.model.AnimeFilterList
import eu.kanade.tachiyomi.source.model.FilterList
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import mihon.feature.media.aniyomi.AniyomiFilters
import mihon.feature.media.aniyomi.AniyomiSourceHost
import mihon.feature.media.runtime.MediaHomeRow
import mihon.feature.media.runtime.MediaItem
import mihon.feature.media.runtime.MediaSourceHost
import mihon.feature.media.runtime.MediaSourceManager

/** A list that loads page by page; [fetch] gets 1-based pages and an empty page ends it. */
class MediaPager(private val fetch: suspend (page: Int) -> List<MediaItem>) {
    data class State(
        val items: List<MediaItem> = emptyList(),
        val page: Int = 0,
        val loading: Boolean = false,
        val end: Boolean = false,
        val error: Throwable? = null,
    )

    val state = MutableStateFlow(State())

    suspend fun loadNext() {
        val current = state.value
        if (current.loading || current.end) return
        state.value = current.copy(loading = true, error = null)
        try {
            val page = current.page + 1
            val items = fetch(page)
            // Some sources repeat the last page instead of returning an empty one.
            val fresh = items.filter { item -> current.items.none { it.url == item.url } }
            state.value = State(current.items + fresh, page, loading = false, end = fresh.isEmpty())
        } catch (e: CancellationException) {
            state.update { it.copy(loading = false) }
            throw e
        } catch (e: Exception) {
            state.value = current.copy(loading = false, error = e)
        }
    }
}

@AssistedInject
class MediaSourceViewModel(
    @Assisted private val sourceId: Long,
    @Assisted private val rowId: String?,
    private val manager: MediaSourceManager,
) : ViewModel() {

    @AssistedFactory
    @ManualViewModelAssistedFactoryKey
    @ContributesIntoMap(AppScope::class)
    interface Factory : ManualViewModelAssistedFactory {
        fun create(sourceId: Long, rowId: String?): MediaSourceViewModel
    }

    data class State(
        val loading: Boolean = true,
        val rows: List<MediaHomeRow> = emptyList(),
        val error: Throwable? = null,
        val query: String? = null,
    )

    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state.asStateFlow()

    val host: MediaSourceHost? get() = manager.source(sourceId)

    /** Search results, or the row's pages when this model belongs to a "See all" screen. */
    private val _pager = MutableStateFlow<MediaPager?>(null)
    val pager: StateFlow<MediaPager?> = _pager.asStateFlow()

    private var searchJob: Job? = null
    private var typingJob: Job? = null

    private var animeFilters: AnimeFilterList? = null

    /** The filter sheet's copy of an Aniyomi source's filters; null for sources without filters. */
    private val _filters = MutableStateFlow<FilterList?>(null)
    val filters: StateFlow<FilterList?> = _filters.asStateFlow()

    /** Searches go through the filters, even with an empty query, once they were applied with a change. */
    private var filtersActive = false

    init {
        if (rowId != null) {
            openPager { page -> requireHost().getHomePage(rowId, page) }
        } else {
            loadHome()
        }
    }

    private suspend fun requireHost(): MediaSourceHost {
        manager.start()
        return manager.source(sourceId) ?: throw IllegalStateException("Source not installed")
    }

    fun loadHome() {
        viewModelScope.launch {
            _state.update { it.copy(loading = true, error = null) }
            try {
                val rows = requireHost().getHome().filter { it.items.isNotEmpty() }
                _state.update { it.copy(loading = false, rows = rows) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _state.update { it.copy(loading = false, error = e) }
            }
        }
    }

    /** As-you-type: searches once typing pauses, like manga browse. */
    fun onQueryChange(query: String) {
        typingJob?.cancel()
        if (query.isBlank()) return search(null)
        typingJob = viewModelScope.launch {
            delay(SEARCH_DEBOUNCE_MS)
            search(query)
        }
    }

    fun search(query: String?) {
        typingJob?.cancel()
        val trimmed = query?.trim()
        // The keyboard's search key right after the debounce fired: same query, keep its results.
        if (!trimmed.isNullOrEmpty() && trimmed == _state.value.query && _pager.value != null) return
        _state.update { it.copy(query = trimmed) }
        searchJob?.cancel()
        if (filtersActive) return openFilteredPager(trimmed.orEmpty())
        if (trimmed.isNullOrEmpty()) {
            if (rowId == null) _pager.value = null
            return
        }
        openPager { page -> requireHost().search(trimmed, page) }
    }

    fun loadFilters(host: AniyomiSourceHost) {
        if (animeFilters != null) return
        val list = host.source.getFilterList().takeIf { it.isNotEmpty() } ?: return
        animeFilters = list
        _filters.value = AniyomiFilters.toManga(list)
    }

    fun updateFilters(filters: FilterList) {
        AniyomiFilters.writeBack(filters)
        // FilterList never equals itself, so a new instance makes the sheet recompose.
        _filters.value = FilterList(filters.list)
    }

    fun resetFilters() {
        val host = host as? AniyomiSourceHost ?: return
        val list = host.source.getFilterList()
        animeFilters = list
        _filters.value = AniyomiFilters.toManga(list)
    }

    fun applyFilters(query: String) {
        val host = host as? AniyomiSourceHost ?: return
        val current = animeFilters ?: return
        typingJob?.cancel()
        searchJob?.cancel()
        filtersActive = current.list != host.source.getFilterList().list
        val trimmed = query.trim()
        _state.update { it.copy(query = trimmed.ifEmpty { null }) }
        if (filtersActive || trimmed.isNotEmpty()) {
            openFilteredPager(trimmed)
        } else {
            _pager.value = null
        }
    }

    private fun openFilteredPager(query: String) {
        val filters = animeFilters ?: return
        openPager { page -> (requireHost() as AniyomiSourceHost).search(query, page, filters) }
    }

    fun loadMore() {
        val pager = _pager.value ?: return
        searchJob = viewModelScope.launch { pager.loadNext() }
    }

    fun retry() {
        val pager = _pager.value
        if (pager == null) loadHome() else loadMore()
    }

    private fun openPager(fetch: suspend (Int) -> List<MediaItem>) {
        val pager = MediaPager(fetch)
        _pager.value = pager
        searchJob = viewModelScope.launch { pager.loadNext() }
    }

    companion object {
        const val SEARCH_DEBOUNCE_MS = 600L
    }
}
