package mihon.feature.media.ui.search

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.Navigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import dev.zacsweers.metrox.viewmodel.assistedMetroViewModel
import dev.zacsweers.metrox.viewmodel.metroViewModel
import eu.kanade.presentation.browse.components.GlobalSearchCardRow
import eu.kanade.presentation.browse.components.GlobalSearchErrorResultItem
import eu.kanade.presentation.browse.components.GlobalSearchLoadingResultItem
import eu.kanade.presentation.browse.components.GlobalSearchResultItem
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.components.tabRootScrollBehavior
import eu.kanade.tachiyomi.source.Source
import eu.kanade.tachiyomi.ui.browse.source.browse.BrowseSourceScreen
import eu.kanade.tachiyomi.ui.browse.source.globalsearch.GlobalSearchViewModel
import eu.kanade.tachiyomi.ui.browse.source.globalsearch.SearchItemResult
import eu.kanade.tachiyomi.ui.manga.MangaScreen
import eu.kanade.tachiyomi.util.system.LocaleHelper
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.anilist.AniListAnimeProvider
import mihon.feature.media.anilist.catalogFacts
import mihon.feature.media.discover.AniListCatalogClient
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.discover.CatalogQuery
import mihon.feature.media.discover.CatalogSort
import mihon.feature.media.discover.DiscoverPreferences
import mihon.feature.media.discover.Loadable
import mihon.feature.media.discover.ui.DiscoverGridScreen
import mihon.feature.media.runtime.MediaItem
import mihon.feature.media.runtime.MediaSourceManager
import mihon.feature.media.stremio.StremioAddonManager
import mihon.feature.media.stremio.StremioMetaPreview
import mihon.feature.media.stremio.StremioProvider
import mihon.feature.media.stremio.StremioSearchSection
import mihon.feature.media.stremio.TvDiscoverRows
import mihon.feature.media.stremio.TvRow
import mihon.feature.media.stremio.ui.StremioCatalogScreen
import mihon.feature.media.stremio.ui.StremioSearchResults
import mihon.feature.media.ui.MediaCarouselPoster
import mihon.feature.media.ui.MediaPreferences
import mihon.feature.media.ui.browse.itemSubtitle
import mihon.feature.media.ui.detail.MediaDetailScreen
import mihon.feature.media.ui.mediaErrorMessage
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Hub
import mihon.icons.materialsymbols.rounded.TravelExplore
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaSources
import shiori.domain.media.repository.MediaRepository
import tachiyomi.domain.library.service.LibraryPreferences
import tachiyomi.domain.manga.interactor.GetFavorites
import tachiyomi.domain.manga.model.Manga
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.IosSearchField
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import tachiyomi.presentation.core.theme.GroupedSectionHeader
import tachiyomi.presentation.core.util.collectAsState
import java.time.LocalDate

@Inject
@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
class MediaSearchViewModel(
    private val manager: MediaSourceManager,
    private val catalog: AniListCatalogClient,
    private val discoverPreferences: DiscoverPreferences,
    private val libraryPreferences: LibraryPreferences,
    private val mediaRepository: MediaRepository,
    private val getFavorites: GetFavorites,
    private val stremio: StremioProvider,
    private val addons: StremioAddonManager,
    mediaPreferences: MediaPreferences,
) : ViewModel() {

    /** A Popular movies or Popular TV shows row: the add-on catalog it shows, for See all. */
    data class PopularCatalog(val addonKey: String, val catalogKey: String, val items: List<StremioMetaPreview>)

    /** The rows shown before typing: Popular movies and TV shows from an add-on catalog, Popular anime from AniList. */
    data class Popular(
        val rows: Map<SearchSection, Loadable<PopularCatalog>> = emptyMap(),
        val anime: Loadable<List<CatalogMedia>>? = null,
        val animeQuery: CatalogQuery = CatalogQuery(CatalogSort.TRENDING_DESC),
        val englishTitles: Boolean = false,
    )

    private val _popular = MutableStateFlow(Popular())
    val popular: StateFlow<Popular> = _popular.asStateFlow()

    /** Loads the popular rows of [sections] not loaded yet: Cinemeta's top movies and shows, AniList's trending. */
    fun loadPopular(sections: List<SearchSection>) {
        val current = _popular.value
        if (SearchSection.ANIME in sections && current.anime == null) {
            val query = CatalogQuery(CatalogSort.TRENDING_DESC, adult = discoverPreferences.adult.get())
            _popular.update {
                it.copy(
                    anime = Loadable.Loading,
                    animeQuery = query,
                    englishTitles = libraryPreferences.englishTitles.get(),
                )
            }
            viewModelScope.launch {
                val result = loadable { catalog.browse(query, 1, POPULAR_SIZE).items }
                _popular.update { it.copy(anime = result) }
            }
        }
        val stremioSections = sections.filter { it != SearchSection.ANIME && it !in current.rows }
        if (stremioSections.isEmpty()) return
        _popular.update { popular ->
            popular.copy(rows = popular.rows + stremioSections.map { it to Loadable.Loading })
        }
        viewModelScope.launch {
            addons.start()
            val rows = TvDiscoverRows.catalogRows(addons.addons.value.orEmpty(), LocalDate.now().year)
            stremioSections.forEach { section ->
                val fixed = if (section == SearchSection.MOVIES) TvRow.POPULAR_MOVIES else TvRow.POPULAR_SERIES
                // Without Cinemeta, the first add-on catalog of the type stands in.
                val row = rows.firstOrNull { it.fixed == fixed }
                    ?: rows.firstOrNull { it.fixed == null && it.catalog.type == fixed.type }
                launch {
                    val result: Loadable<PopularCatalog> = if (row == null) {
                        Loadable.Failed(NoSuchElementException())
                    } else {
                        loadable {
                            PopularCatalog(
                                row.addon.key,
                                row.catalog.key,
                                stremio.catalog(row.addon, row.catalog, row.extra).take(POPULAR_SIZE),
                            )
                        }
                    }
                    _popular.update { it.copy(rows = it.rows + (section to result)) }
                }
            }
        }
    }

    private suspend fun <T> loadable(load: suspend () -> T): Loadable<T> = try {
        Loadable.Ready(load())
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        Loadable.Failed(e)
    }

    /** A library title matching the query: a show, movie or anime ([media]), or a manga ([manga]). */
    data class LibraryHit(val section: SearchSection, val media: Media? = null, val manga: Manga? = null) {
        val key: String get() = media?.let { "media:${it.id}" } ?: "manga:${manga?.id}"
        val title: String get() = media?.title ?: manga?.title.orEmpty()
        val cover: String? get() = media?.thumbnailUrl ?: manga?.thumbnailUrl
    }

    private val historyPreference = mediaPreferences.searchHistory

    /** Recent searches, newest first. */
    val history: StateFlow<List<String>> = historyPreference.changes()
        .map(SearchHistory::decode)
        .stateIn(viewModelScope, SharingStarted.Eagerly, SearchHistory.decode(historyPreference.get()))

    fun record(query: String) = historyPreference.set(SearchHistory.encode(SearchHistory.add(history.value, query)))

    fun forget(query: String) = historyPreference.set(SearchHistory.encode(SearchHistory.remove(history.value, query)))

    fun clearHistory() = historyPreference.set("")

    /** Whether searches also ask the Movies & TV add-ons' catalogs (the All and Movies & TV scopes, TV). */
    var includeMovies: Boolean = false
    private var moviesSearched = false

    /** One source's results; [error] is the message to show instead. */
    data class SourceResult(
        val sourceId: Long,
        val name: String,
        val loading: Boolean = true,
        val items: List<MediaItem> = emptyList(),
        val error: Throwable? = null,
    )

    data class State(
        val query: String = "",
        val results: List<SourceResult> = emptyList(),
        val searched: Boolean = false,
        /** The best title match across sources, shown first when AniList has none. */
        val topMatch: Pair<Long, MediaItem>? = null,
        /** AniList's results for the query: the "Catalog" row above the sources; null while loading. */
        val catalog: List<CatalogMedia>? = null,
        val englishTitles: Boolean = false,
        /** Library titles matching the query, best first. */
        val library: List<LibraryHit> = emptyList(),
        /** The add-on catalogs' results; null while loading or when [includeMovies] is off. */
        val stremio: List<Pair<StremioSearchSection, List<StremioMetaPreview>>>? = null,
    ) {
        /** The add-ons' results merged into Movies and TV shows (and Anime, for anime catalogs). */
        val stremioByType: List<Pair<SearchSection, List<StremioMetaPreview>>>
            get() = SearchSections.group(
                stremio.orEmpty().mapNotNull { (section, items) ->
                    SearchSections.ofStremioType(section.catalog.type)?.let { it to items }
                },
            ) { it.id }
    }

    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state.asStateFlow()
    private var job: Job? = null
    private var typingJob: Job? = null
    private var searchedQuery: String? = null

    /** As-you-type: searches once typing pauses. */
    fun setQuery(query: String) {
        _state.update { it.copy(query = query) }
        typingJob?.cancel()
        if (query.isBlank()) return search("")
        typingJob = viewModelScope.launch {
            delay(MediaSearchRanking.SEARCH_DEBOUNCE_MS)
            search(query)
        }
    }

    fun search(query: String) {
        typingJob?.cancel()
        // The same query again only searches again when the add-ons now take part and didn't before.
        if (query.isNotBlank() && query.trim() == searchedQuery && (!includeMovies || moviesSearched)) return
        moviesSearched = includeMovies
        job?.cancel()
        if (query.isBlank()) {
            searchedQuery = null
            _state.value = State()
            return
        }
        searchedQuery = query.trim()
        job = viewModelScope.launch {
            _state.value = State(query, searched = true, englishTitles = libraryPreferences.englishTitles.get())
            launch {
                val text = query.trim()
                val media = mediaRepository.getFavorites().map {
                    LibraryHit(SearchSections.ofKind(it.kind), media = it)
                }
                val manga = getFavorites.await().map { LibraryHit(SearchSection.MANGA, manga = it) }
                _state.update {
                    it.copy(library = SearchSections.rankLibrary(text, media + manga) { hit -> hit.title })
                }
            }
            if (includeMovies) {
                launch {
                    val found = try {
                        stremio.search(query.trim())
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Exception) {
                        emptyList()
                    }
                    _state.update { it.copy(stremio = found) }
                }
            }
            launch {
                val found = try {
                    catalog.search(query.trim(), discoverPreferences.adult.get())
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    emptyList()
                }
                _state.update { it.copy(catalog = found) }
            }
            manager.start()
            val sources = manager.installed.value.orEmpty().values.sortedBy { it.entry.name.lowercase() }
            _state.update { state -> state.copy(results = sources.map { SourceResult(it.id, it.entry.name) }) }
            sources.map { source ->
                async {
                    val result = try {
                        SourceResult(
                            source.id,
                            source.entry.name,
                            loading = false,
                            items = source.host.search(query.trim()),
                        )
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        SourceResult(source.id, source.entry.name, loading = false, error = e)
                    }
                    _state.update { state ->
                        val results = state.results.map { if (it.sourceId == source.id) result else it }
                        state.copy(
                            results = MediaSearchRanking.order(results),
                            topMatch = MediaSearchRanking.topMatch(query, results.map { it.sourceId to it.items }),
                        )
                    }
                }
            }
        }
    }
}

object MediaSearchRanking {

    /** 3 for the exact title, 2 for a prefix, 1 for containing the query, else 0. */
    fun score(query: String, title: String): Int {
        val q = query.trim().lowercase()
        val t = title.trim().lowercase()
        return when {
            q.isEmpty() -> 0
            t == q -> 3
            t.startsWith(q) -> 2
            q in t -> 1
            else -> 0
        }
    }

    /** The best-scoring item (earlier sources and results win ties), or null when nothing contains the query. */
    fun topMatch(query: String, results: List<Pair<Long, List<MediaItem>>>): Pair<Long, MediaItem>? =
        results.flatMap { (sourceId, items) -> items.map { sourceId to it } }
            .maxByOrNull { score(query, it.second.title) }
            ?.takeIf { score(query, it.second.title) > 0 }

    /** Sources with results first, then still loading, then empty or failed; otherwise in name order. */
    fun order(results: List<MediaSearchViewModel.SourceResult>) = results.sortedBy {
        when {
            it.items.isNotEmpty() -> 0
            it.loading -> 1
            else -> 2
        }
    }

    const val SEARCH_DEBOUNCE_MS = 600L
}

/** Posters in a popular row before See all. */
private const val POPULAR_SIZE = 20

/**
 * The Search tab outside the Manga scope, split by type as in Stremio: In your library, Movies, TV shows, Anime and
 * Manga rows (each with See all), then each source's own row. Movies & TV searches the add-ons' catalogs only. With
 * no query it lists the recent searches, then the scope's popular rows (Popular movies, TV shows, anime).
 */
@Composable
fun MediaSearchScreen(scope: SearchScopeState) {
    val navigator = LocalNavigator.currentOrThrow
    val viewModel = metroViewModel<MediaSearchViewModel>()
    val state by viewModel.state.collectAsStateWithLifecycle()
    val history by viewModel.history.collectAsStateWithLifecycle()
    val withManga = SearchScopes.includesManga(scope.scope)
    val movies = scope.scope == SearchScope.MOVIES_TV
    viewModel.includeMovies = scope.scope == SearchScope.ALL || movies
    val manga = if (withManga) {
        assistedMetroViewModel<GlobalSearchViewModel, GlobalSearchViewModel.Factory> {
            create(initialQuery = "", initialExtensionFilter = null)
        }
    } else {
        null
    }
    val mangaState = manga?.state?.collectAsStateWithLifecycle()?.value
    val query = scope.query
    var expanded by rememberSaveable(scope.scope) { mutableStateOf<SearchSection?>(null) }
    LaunchedEffect(scope.scope, scope.submitted) {
        // Coming from another scope with a query: search it here too.
        if (query.isNotBlank()) {
            viewModel.setQuery(query)
            viewModel.search(query)
            manga?.updateSearchQuery(query)
            manga?.search()
        }
    }
    if (manga != null) {
        // Manga sources search as you type here too, once typing pauses.
        LaunchedEffect(query) {
            if (query.isBlank()) return@LaunchedEffect
            delay(MediaSearchRanking.SEARCH_DEBOUNCE_MS)
            manga.search()
        }
    }
    // A search the user looked at goes to the recent searches when they leave for a result (or another tab).
    val latestQuery by rememberUpdatedState(state.query.takeIf { state.searched })
    DisposableEffect(viewModel) { onDispose { latestQuery?.let(viewModel::record) } }
    val onQueryChange: (String) -> Unit = {
        scope.query = it
        expanded = null
        viewModel.setQuery(it)
        manga?.updateSearchQuery(it)
    }
    val onSearch: (String) -> Unit = {
        viewModel.record(it)
        viewModel.search(it)
        manga?.search()
    }
    val runRecent: (String) -> Unit = {
        onQueryChange(it)
        onSearch(it)
    }
    val sections = searchCards(state, scope.scope, mangaState?.filteredItems, navigator)
    val popular by viewModel.popular.collectAsStateWithLifecycle()
    val hidden by LocalContext.current.appGraph.mediaPreferences.hiddenModes.collectAsState()
    val popularSections = SearchScopes.popular(scope.scope, hidden)
    LaunchedEffect(popularSections) { viewModel.loadPopular(popularSections) }
    val popularRows = popularCards(popular, popularSections, navigator)

    Scaffold(
        topBarScrollBehavior = tabRootScrollBehavior(),
        topBar = { scrollBehavior ->
            AppBar(
                title = stringResource(MR.strings.action_search),
                largeTitle = true,
                scrollBehavior = scrollBehavior,
                bottomContent = {
                    Column(Modifier.padding(bottom = 6.dp)) {
                        IosSearchField(
                            query = query,
                            onQueryChange = onQueryChange,
                            placeholder = stringResource(
                                when {
                                    movies -> MR.strings.stremio_search_placeholder
                                    withManga -> MR.strings.search_all_sources_hint
                                    else -> MR.strings.media_search_anime
                                },
                            ),
                            onSearch = onSearch,
                        )
                        SearchScopeChips(scope)
                    }
                },
            )
        },
    ) { padding ->
        val listPadding = PaddingValues(
            top = padding.calculateTopPadding(),
            bottom = padding.calculateBottomPadding() + 16.dp,
        )
        val open = expanded?.let { section -> sections.firstOrNull { it.first == section } }
        when {
            query.isBlank() && (history.isNotEmpty() || popularRows.isNotEmpty()) -> LazyColumn(
                contentPadding = listPadding,
            ) {
                searchHistory(
                    history,
                    onPick = runRecent,
                    onRemove = viewModel::forget,
                    onClear = viewModel::clearHistory,
                )
                popularRows.forEach { row -> popularRow(row.section, row.cards, row.onSeeAll) }
            }
            !state.searched -> EmptyScreen(
                message = stringResource(
                    when {
                        movies -> MR.strings.stremio_search_hint
                        withManga -> MR.strings.search_scope_all_hint
                        else -> MR.strings.media_search_hint
                    },
                ),
                icon = MaterialSymbols.Rounded.TravelExplore,
                modifier = Modifier.padding(padding),
            )
            open != null -> SearchSectionGrid(open.first, open.second, listPadding) { expanded = null }
            movies -> StremioSearchResults(state, sections, listPadding) { expanded = it }
            else -> LazyColumn(contentPadding = listPadding) {
                val catalog = state.catalog
                sections.forEach { (section, cards) ->
                    if (section != SearchSection.ANIME) searchSection(section, cards) { expanded = it }
                }
                if (catalog == null || catalog.isNotEmpty()) {
                    item(key = "catalog") { CatalogRow(catalog, state.englishTitles, withManga) { expanded = it } }
                } else {
                    state.topMatch?.let { (sourceId, item) ->
                        item(key = "top") {
                            SourceTopMatch(sourceId, item, state.results.firstOrNull { it.sourceId == sourceId }?.name)
                        }
                    }
                }
                items(state.results, key = { it.sourceId }) { result ->
                    SourceResults(result, title = if (withManga) "${result.name} · ${animeLabel()}" else result.name)
                }
                mangaState?.filteredItems?.forEach { (source, result) ->
                    item(key = "manga-${source.id}") {
                        GlobalSearchResultItem(
                            title = source.name,
                            subtitle = LocaleHelper.getLocalizedDisplayName(source.lang),
                            onClick = { navigator.push(BrowseSourceScreen(source.id, query)) },
                        ) {
                            when (result) {
                                SearchItemResult.Loading -> GlobalSearchLoadingResultItem()
                                is SearchItemResult.Success -> GlobalSearchCardRow(
                                    titles = result.result,
                                    getManga = { manga!!.getManga(it) },
                                    onClick = { navigator.push(MangaScreen(it.id, true)) },
                                    onLongClick = { navigator.push(MangaScreen(it.id, true)) },
                                )
                                is SearchItemResult.Error -> GlobalSearchErrorResultItem(result.throwable.message)
                            }
                        }
                    }
                }
            }
        }
    }
}

private class PopularRowCards(val section: SearchSection, val cards: List<SearchCard>?, val onSeeAll: () -> Unit)

/** The popular rows of [sections] that are loading or have titles, in order; rows that failed are left out. */
@Composable
private fun popularCards(
    popular: MediaSearchViewModel.Popular,
    sections: List<SearchSection>,
    navigator: Navigator,
): List<PopularRowCards> = sections.mapNotNull { section ->
    val title = popularLabel(section)
    if (section == SearchSection.ANIME) {
        val cards = when (val anime = popular.anime) {
            null, Loadable.Loading -> null
            is Loadable.Ready -> anime.value.map { media ->
                val name = AniListAnimeProvider.displayTitle(media, popular.englishTitles)
                SearchCard("popular-anilist-${media.id}", name, media.cover, catalogFacts(media)) {
                    navigator.push(
                        MediaDetailScreen(
                            MediaSources.ANILIST_ID,
                            AniListAnimeProvider.url(media.id.toLong()),
                            name,
                            media.cover,
                        ),
                    )
                }
            }.ifEmpty { return@mapNotNull null }
            is Loadable.Failed -> return@mapNotNull null
        }
        PopularRowCards(section, cards) { navigator.push(DiscoverGridScreen(title, popular.animeQuery)) }
    } else {
        when (val row = popular.rows[section]) {
            null, Loadable.Loading -> PopularRowCards(section, null) {}
            is Loadable.Failed -> null
            is Loadable.Ready -> {
                val catalog = row.value
                val cards = catalog.items.map { item ->
                    SearchCard("popular-stremio-${item.type}-${item.id}", item.name, item.poster, item.releaseInfo) {
                        navigator.push(MediaDetailScreen(MediaSources.STREMIO_ID, item.ref.url, item.name, item.poster))
                    }
                }
                if (cards.isEmpty()) {
                    null
                } else {
                    PopularRowCards(section, cards) {
                        navigator.push(StremioCatalogScreen(catalog.addonKey, catalog.catalogKey, title))
                    }
                }
            }
        }
    }
}

/**
 * The type sections for [scope]: library matches of its kinds, the add-ons' Movies and TV shows, AniList's anime
 * (shown by [CatalogRow], here for See all) and the first results of the manga sources.
 */
@Composable
private fun searchCards(
    state: MediaSearchViewModel.State,
    scope: SearchScope,
    manga: Map<Source, SearchItemResult>?,
    navigator: Navigator,
): List<Pair<SearchSection, List<SearchCard>>> {
    val kinds = SearchScopes.sections(scope)
    val library = state.library.filter { it.section in kinds }.map { hit ->
        SearchCard("lib-${hit.key}", hit.title, hit.cover, hit.section.label()) {
            val media = hit.media
            if (media != null) {
                navigator.push(MediaDetailScreen(media.sourceId, media.url, media.title, media.thumbnailUrl))
            } else {
                hit.manga?.let { navigator.push(MangaScreen(it.id, true)) }
            }
        }
    }
    val stremio = state.stremioByType.filter { it.first in kinds }.map { (section, items) ->
        section to items.map { item ->
            SearchCard("stremio-${item.type}-${item.id}", item.name, item.poster, item.releaseInfo) {
                navigator.push(MediaDetailScreen(MediaSources.STREMIO_ID, item.ref.url, item.name, item.poster))
            }
        }
    }
    val anime = state.catalog.orEmpty().takeIf { SearchSection.ANIME in kinds }.orEmpty().map { media ->
        val title = AniListAnimeProvider.displayTitle(media, state.englishTitles)
        SearchCard("anilist-${media.id}", title, media.cover, catalogFacts(media)) {
            navigator.push(
                MediaDetailScreen(
                    MediaSources.ANILIST_ID,
                    AniListAnimeProvider.url(media.id.toLong()),
                    title,
                    media.cover,
                ),
            )
        }
    }
    val mangaCards = manga.orEmpty().values.filterIsInstance<SearchItemResult.Success>()
        .takeIf { SearchSection.MANGA in kinds }.orEmpty()
        .flatMap { it.result.take(MANGA_PER_SOURCE) }
        .map { item ->
            SearchCard("manga-${item.id}", item.title, item.thumbnailUrl) { navigator.push(MangaScreen(item.id, true)) }
        }
    return SearchSections.group(
        listOf(SearchSection.LIBRARY to library) + stremio +
            listOf(SearchSection.ANIME to anime, SearchSection.MANGA to mangaCards),
    ) { it.key }
}

/** The manga row takes the first few of every source, so one source doesn't fill it. */
private const val MANGA_PER_SOURCE = 4

@Composable
private fun animeLabel() = stringResource(MR.strings.media_mode_anime)

/**
 * AniList's results: opening one gives its AniList-backed page, whose streams come from the Stremio add-ons on for
 * anime and every anime source that has the title.
 */
@Composable
private fun CatalogRow(
    items: List<CatalogMedia>?,
    english: Boolean,
    asAnimeSection: Boolean,
    onSeeAll: (SearchSection) -> Unit,
) {
    val navigator = LocalNavigator.currentOrThrow
    Column(Modifier.padding(top = 8.dp)) {
        // With other types around (All) it is the Anime section; alone it is AniList's catalog above the sources.
        GroupedSectionHeader(
            if (asAnimeSection) SearchSection.ANIME.label() else stringResource(MR.strings.media_search_catalog),
            trailing = if (!items.isNullOrEmpty()) {
                {
                    TextButton(onClick = {
                        onSeeAll(SearchSection.ANIME)
                    }) { Text(stringResource(MR.strings.media_see_all)) }
                }
            } else {
                null
            },
        )
        if (items == null) {
            Box(Modifier.fillMaxWidth().height(80.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator()
            }
            return@Column
        }
        LazyRow(
            contentPadding = PaddingValues(horizontal = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            items(items, key = { it.id }) { media ->
                val title = AniListAnimeProvider.displayTitle(media, english)
                MediaCarouselPoster(
                    title = title,
                    cover = media.cover,
                    subtitle = catalogFacts(media),
                    onClick = {
                        navigator.push(
                            MediaDetailScreen(
                                MediaSources.ANILIST_ID,
                                AniListAnimeProvider.url(media.id.toLong()),
                                title,
                                media.cover,
                            ),
                        )
                    },
                )
            }
        }
    }
}

@Composable
private fun SourceTopMatch(sourceId: Long, item: MediaItem, sourceName: String?) {
    val navigator = LocalNavigator.currentOrThrow
    val open = { navigator.push(MediaDetailScreen(sourceId, item.url, item.title, item.cover)) }
    Column(Modifier.padding(top = 8.dp)) {
        GroupedSectionHeader(stringResource(MR.strings.media_top_match))
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = open)
                .padding(horizontal = 16.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            MediaCarouselPoster(title = "", cover = item.cover, subtitle = null, onClick = open)
            Column(Modifier.padding(start = 12.dp).weight(1f)) {
                Text(item.title, style = MaterialTheme.typography.titleMedium)
                Text(
                    listOfNotNull(sourceName, itemSubtitle(item)).joinToString(" · "),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

@Composable
private fun SourceResults(result: MediaSearchViewModel.SourceResult, title: String) {
    val navigator = LocalNavigator.currentOrThrow
    val context = LocalContext.current
    Column(Modifier.padding(top = 8.dp)) {
        GroupedSectionHeader(title)
        when {
            result.loading -> Box(Modifier.fillMaxWidth().height(80.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator()
            }
            result.error != null -> Text(
                mediaErrorMessage(context, result.error),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.error,
                modifier = Modifier.padding(horizontal = 16.dp),
            )
            result.items.isEmpty() -> Text(
                stringResource(MR.strings.no_results_found),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 16.dp),
            )
            else -> LazyRow(
                contentPadding = PaddingValues(horizontal = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                items(result.items, key = { it.url }) { item ->
                    MediaCarouselPoster(
                        title = item.title,
                        cover = item.cover,
                        subtitle = itemSubtitle(item),
                        onClick = {
                            navigator.push(MediaDetailScreen(result.sourceId, item.url, item.title, item.cover))
                        },
                    )
                }
            }
        }
    }
}
