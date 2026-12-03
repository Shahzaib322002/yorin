package mihon.feature.media.discover

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import mihon.feature.media.runtime.MediaHomeRow
import mihon.feature.media.runtime.MediaSourceManager
import mihon.feature.media.ui.library.MediaLibraryEntry
import mihon.feature.media.ui.library.MediaLibraryGrouping
import shiori.domain.media.model.MediaKind
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository
import java.time.LocalDate
import java.time.ZoneId

/** A row's content while it loads, once it has, or why it couldn't. */
sealed interface Loadable<out T> {
    data object Loading : Loadable<Nothing>
    data class Ready<T>(val value: T) : Loadable<T>
    data class Failed(val error: Throwable) : Loadable<Nothing>
}

/** A source's "Latest" row: [rowId] opens its See all. */
data class SourceLatest(val sourceId: Long, val sourceName: String, val rowId: String?, val home: MediaHomeRow)

@Inject
@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
class DiscoverViewModel(
    private val client: AniListCatalogClient,
    private val library: CatalogLibrary,
    private val manager: MediaSourceManager,
    private val mediaRepository: MediaRepository,
    private val episodeRepository: MediaEpisodeRepository,
    private val preferences: DiscoverPreferences,
) : ViewModel() {

    data class State(
        val rows: Map<DiscoverRow, Loadable<List<CatalogMedia>>> = emptyMap(),
        val airingToday: Loadable<List<AiringEntry>> = Loadable.Loading,
        val because: List<Pair<DiscoverSeed, Loadable<List<CatalogMedia>>>> = emptyList(),
        val sources: Map<Long, Loadable<SourceLatest>> = emptyMap(),
        val sourceNames: Map<Long, String> = emptyMap(),
        val continueWatching: List<MediaLibraryEntry> = emptyList(),
        val links: LibraryLinks = LibraryLinks(),
        val season: Pair<CatalogSeason, Int> = AniListQueries.seasonOf(LocalDate.now()),
        /** Visible row ids, top to bottom. */
        val order: List<String> = DiscoverLayout.defaultOrder,
        /** Every row id there is, for Edit Discover. */
        val available: List<String> = DiscoverLayout.defaultOrder,
    ) {
        /** Trending titles with a banner, for the hero carousel. */
        val featured: Loadable<List<CatalogMedia>>
            get() = when (val trending = rows[DiscoverRow.TRENDING] ?: Loadable.Loading) {
                is Loadable.Ready -> Loadable.Ready(trending.value.filter { it.banner != null }.take(FEATURED_COUNT))
                else -> trending
            }
    }

    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state.asStateFlow()

    init {
        viewModelScope.launch {
            combine(preferences.order.changes(), preferences.hidden.changes()) { order, hidden -> order to hidden }
                .collect { (order, hidden) -> applyLayout(DiscoverLayout.decode(order), hidden) }
        }
        refresh()
    }

    private fun refresh() {
        DiscoverRow.entries.filter { it in CATALOG_ROWS }.forEach(::loadRow)
        loadAiringToday()
        loadLibrary()
        loadSources()
    }

    fun queryFor(row: DiscoverRow): CatalogQuery {
        val adult = preferences.adult.get()
        val (season, year) = _state.value.season
        return when (row) {
            DiscoverRow.SEASON -> CatalogQuery(CatalogSort.POPULARITY_DESC, season = season, year = year, adult = adult)
            DiscoverRow.POPULAR -> CatalogQuery(CatalogSort.POPULARITY_DESC, adult = adult)
            DiscoverRow.TOP_RATED -> CatalogQuery(CatalogSort.SCORE_DESC, adult = adult)
            else -> CatalogQuery(CatalogSort.TRENDING_DESC, adult = adult)
        }
    }

    fun loadRow(row: DiscoverRow) {
        _state.update { it.copy(rows = it.rows + (row to Loadable.Loading)) }
        viewModelScope.launch {
            val result = load { client.browse(queryFor(row)).items }
            _state.update { it.copy(rows = it.rows + (row to result)) }
        }
    }

    fun loadAiringToday() {
        _state.update { it.copy(airingToday = Loadable.Loading) }
        viewModelScope.launch {
            val zone = ZoneId.systemDefault()
            val today = LocalDate.now(zone)
            val from = today.atStartOfDay(zone).toInstant().toEpochMilli()
            val to = today.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()
            val adult = preferences.adult.get()
            val result = load { client.schedule(from, to).filter { adult || !it.media.isAdult } }
            _state.update { it.copy(airingToday = result) }
        }
    }

    fun loadBecause(seed: DiscoverSeed) {
        setBecause(seed, Loadable.Loading)
        viewModelScope.launch {
            val links = _state.value.links
            val adult = preferences.adult.get()
            val result = load {
                client.recommendations(seed.anilistId)
                    .filter { it.id !in links.inLibrary && (adult || !it.isAdult) }
            }
            setBecause(seed, result)
        }
    }

    fun loadSource(sourceId: Long) {
        _state.update { it.copy(sources = it.sources + (sourceId to Loadable.Loading)) }
        viewModelScope.launch {
            val result = load {
                val host = manager.source(sourceId) ?: throw IllegalStateException("Source not installed")
                val rows = host.getHome().filter { it.items.isNotEmpty() }
                val latest = rows.firstOrNull { row -> LATEST.containsMatchIn("${row.id} ${row.title}") }
                    ?: rows.firstOrNull()
                    ?: throw NoSuchElementException("No home rows")
                SourceLatest(sourceId, host.name, latest.id, latest)
            }
            _state.update { it.copy(sources = it.sources + (sourceId to result)) }
        }
    }

    private fun loadLibrary() {
        viewModelScope.launch {
            val links = library.links()
            _state.update { it.copy(links = links) }
            val favorites = mediaRepository.getFavorites().filter { it.kind == MediaKind.ANIME }
            val ids = favorites.map { it.id }
            val episodes = episodeRepository.getByMediaIds(ids)
            val history = episodeRepository.getHistoryByMediaIds(ids)
            val entries = favorites.map {
                MediaLibraryGrouping.entry(it, episodes[it.id].orEmpty(), history[it.id].orEmpty(), emptyList())
            }
            _state.update { it.copy(continueWatching = MediaLibraryGrouping.continueWatching(entries)) }
            val seeds = library.seeds()
            _state.update { state -> state.copy(because = seeds.map { it to Loadable.Loading }) }
            seeds.forEach(::loadBecause)
        }
    }

    /** One "Latest" row per installed anime source, following installs and removals. */
    private fun loadSources() {
        viewModelScope.launch {
            manager.start()
            manager.installed.collect { installed ->
                val sources = CatalogMatcher.animeOnly(installed.orEmpty().values)
                val known = _state.value.sourceNames.keys
                _state.update { state ->
                    state.copy(
                        sourceNames = sources.associate { it.id to it.entry.name },
                        sources = state.sources.filterKeys { id -> sources.any { it.id == id } },
                    )
                }
                applyLayout(DiscoverLayout.decode(preferences.order.get()), preferences.hidden.get())
                sources.filter { it.id !in known }.forEach { loadSource(it.id) }
            }
        }
    }

    private fun applyLayout(stored: List<String>, hidden: Set<String>) {
        _state.update { state ->
            val available = DiscoverLayout.defaultOrder + state.sourceNames.keys.map(DiscoverLayout::sourceRowId)
            state.copy(
                available = DiscoverLayout.ordered(stored, available),
                order = DiscoverLayout.visible(stored, hidden, available),
            )
        }
    }

    private fun setBecause(seed: DiscoverSeed, value: Loadable<List<CatalogMedia>>) {
        _state.update { state ->
            state.copy(because = state.because.map { if (it.first == seed) seed to value else it })
        }
    }

    private suspend fun <T> load(block: suspend () -> T): Loadable<T> = try {
        Loadable.Ready(block())
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        Loadable.Failed(e)
    }

    companion object {
        private const val FEATURED_COUNT = 6
        private val CATALOG_ROWS =
            setOf(DiscoverRow.TRENDING, DiscoverRow.SEASON, DiscoverRow.POPULAR, DiscoverRow.TOP_RATED)
        private val LATEST = Regex("(?i)latest|recent|new|update")
    }
}
