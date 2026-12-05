package mihon.feature.media.stremio.ui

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
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import mihon.feature.media.discover.Loadable
import mihon.feature.media.stremio.AnimeDetect
import mihon.feature.media.stremio.AnimeDetector
import mihon.feature.media.stremio.StremioAddonManager
import mihon.feature.media.stremio.StremioMetaPreview
import mihon.feature.media.stremio.StremioPreferences
import mihon.feature.media.stremio.StremioProvider
import mihon.feature.media.stremio.TvCatalogRow
import mihon.feature.media.stremio.TvDiscoverRows
import mihon.feature.media.stremio.TvRow
import mihon.feature.media.ui.detail.MediaSync
import mihon.feature.media.ui.library.MediaLibraryEntry
import mihon.feature.media.ui.library.MediaLibraryGrouping
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaSources
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository
import java.time.LocalDate

/** Browse › Discover in Movies & TV: add-on catalogs as rows (see docs/media-stremio.md). */
@Inject
@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
class TvDiscoverViewModel(
    private val addons: StremioAddonManager,
    private val provider: StremioProvider,
    private val preferences: StremioPreferences,
    private val mediaRepository: MediaRepository,
    private val episodeRepository: MediaEpisodeRepository,
    private val sync: MediaSync,
    private val animeDetector: AnimeDetector,
) : ViewModel() {

    data class State(
        val loaded: Boolean = false,
        val catalogRows: List<TvCatalogRow> = emptyList(),
        val items: Map<String, Loadable<List<StremioMetaPreview>>> = emptyMap(),
        val continueWatching: List<MediaLibraryEntry> = emptyList(),
        val genres: List<String> = emptyList(),
        val order: List<String> = emptyList(),
        val available: List<String> = emptyList(),
        val year: Int = LocalDate.now().year,
    ) {
        /** Top rated movies with a backdrop, for the hero; popular movies when there are none. */
        val featured: Loadable<List<StremioMetaPreview>>
            get() {
                val source = items[TvRow.TOP_MOVIES.id]?.takeIf { it !is Loadable.Failed }
                    ?: items[TvRow.POPULAR_MOVIES.id]
                    ?: return Loadable.Failed(NoSuchElementException())
                return when (source) {
                    is Loadable.Ready -> Loadable.Ready(source.value.filter { it.background != null }.take(6))
                    else -> source
                }
            }

        fun row(id: String): TvCatalogRow? = catalogRows.firstOrNull { it.id == id }
    }

    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state.asStateFlow()

    init {
        viewModelScope.launch {
            addons.start()
            combine(
                addons.addons.filterNotNull(),
                preferences.discoverOrder.changes(),
                preferences.discoverHidden.changes(),
            ) { list, order, hidden -> Triple(list, order, hidden) }
                .collect { (list, order, hidden) ->
                    val year = _state.value.year
                    val rows = TvDiscoverRows.catalogRows(list, year)
                    val genres = TvDiscoverRows.genres(rows)
                    val available = TvDiscoverRows.available(rows, genres.isNotEmpty())
                    val stored = order.split(',').map(String::trim).filter(String::isNotEmpty)
                    val known = _state.value.items.keys
                    _state.update {
                        it.copy(
                            loaded = true,
                            catalogRows = rows,
                            genres = genres,
                            available = TvDiscoverRows.ordered(stored, available),
                            order = TvDiscoverRows.visible(stored, hidden, available),
                            items = it.items.filterKeys { id -> rows.any { row -> row.id == id } },
                        )
                    }
                    rows.filter { it.id !in known }.forEach(::load)
                }
        }
        loadContinueWatching()
    }

    fun retry(id: String) {
        _state.value.row(id)?.let(::load)
    }

    private fun load(row: TvCatalogRow) {
        _state.update { it.copy(items = it.items + (row.id to Loadable.Loading)) }
        viewModelScope.launch {
            val result = try {
                Loadable.Ready(provider.catalog(row.addon, row.catalog, row.extra))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Loadable.Failed(e)
            }
            _state.update { it.copy(items = it.items + (row.id to result)) }
        }
    }

    fun loadContinueWatching() {
        viewModelScope.launch {
            val favorites = mediaRepository.getFavorites().filter {
                it.kind == MediaKind.TV ||
                    it.kind == MediaKind.MOVIE
            }
            val ids = favorites.map { it.id }
            val episodes = episodeRepository.getByMediaIds(ids)
            val history = episodeRepository.getHistoryByMediaIds(ids)
            val entries = favorites.map {
                MediaLibraryGrouping.entry(it, episodes[it.id].orEmpty(), history[it.id].orEmpty(), emptyList())
            }
            _state.update { it.copy(continueWatching = MediaLibraryGrouping.continueWatching(entries)) }
        }
    }

    /** The hero's "+": stores the title in the library. Returns false when it couldn't be loaded. */
    suspend fun addToLibrary(item: StremioMetaPreview): Boolean = try {
        val url = item.ref.url
        val existing = mediaRepository.getByUrlAndSourceId(url, MediaSources.STREMIO_ID)
        if (existing?.favorite == true) {
            true
        } else {
            val detail = provider.getDetail(url)
            // An anime title goes to the Anime library (docs/stremio-anime-detect.md); a slow check moves it after.
            val title = AnimeDetect.title(item)
            var stored: Media? = null
            val detection = animeDetector.detectForAdd(title, viewModelScope) { late ->
                val ids = (late as? AnimeDetect.Detection.Anime)?.ids ?: return@detectForAdd
                val media = stored ?: mediaRepository.getByUrlAndSourceId(url, MediaSources.STREMIO_ID)
                    ?: return@detectForAdd
                if (media.kind == MediaKind.ANIME) return@detectForAdd
                mediaRepository.update(media.copy(kind = MediaKind.ANIME))
                writeAnimeIds(media, ids, title.imdbId)
            }
            val anime = (detection as? AnimeDetect.Detection.Anime)?.ids
            val media = sync.store(
                MediaSources.STREMIO_ID,
                url,
                detail,
                provider.info,
                detail.episodes,
                favorite = true,
                kind = anime?.let { MediaKind.ANIME },
            )
            stored = media
            anime?.let { writeAnimeIds(media, it, title.imdbId) }
            true
        }
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        false
    }

    private suspend fun writeAnimeIds(media: Media, ids: AnimeDetect.Ids, imdbId: String) {
        AnimeDetect.externalIds(ids, imdbId).forEach { (provider, id) ->
            mediaRepository.upsertExternalId(MediaExternalId(media.id, provider, id))
        }
    }
}
