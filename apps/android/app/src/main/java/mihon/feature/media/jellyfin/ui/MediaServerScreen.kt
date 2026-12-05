package mihon.feature.media.jellyfin.ui

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.util.Screen
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import mihon.app.di.appGraph
import mihon.feature.media.jellyfin.JellyfinCard
import mihon.feature.media.jellyfin.JellyfinLibrary
import mihon.feature.media.ui.MediaPosterCell
import mihon.feature.media.ui.detail.MediaDetailScreen
import mihon.feature.media.ui.mediaErrorMessage
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.IosSearchField
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import tachiyomi.presentation.core.screens.LoadingScreen
import tachiyomi.presentation.core.theme.GroupedSectionHeader

/**
 * One server: a search field, then Home (Continue watching, Next up, Recently added per library) or one library's
 * poster grid, paged. A poster opens the normal show page.
 */
class MediaServerScreen(private val sourceId: Long) : Screen() {

    private data class Shelf(val title: String, val items: List<JellyfinCard>)

    private data class Home(val libraries: List<JellyfinLibrary>, val rows: List<Shelf>)

    private data class Grid(
        val items: List<JellyfinCard> = emptyList(),
        val total: Int = Int.MAX_VALUE,
        val loading: Boolean = false,
        val error: Throwable? = null,
    ) {
        val end get() = items.size >= total
    }

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val servers = context.appGraph.jellyfinServers
        val record = servers.record(sourceId)
        var query by rememberSaveable { mutableStateOf("") }
        var library by rememberSaveable { mutableStateOf<String?>(null) }
        var home by remember { mutableStateOf<Result<Home>?>(null) }
        var attempt by remember { mutableIntStateOf(0) }

        val continueWatching = stringResource(MR.strings.jellyfin_continue_watching)
        val nextUp = stringResource(MR.strings.jellyfin_next_up)
        val recently = stringResource(MR.strings.jellyfin_recently_added, "%s")
        LaunchedEffect(attempt) {
            home = try {
                val client = servers.client(sourceId)
                val libraries = client.libraries()
                val rows = buildList {
                    add(Shelf(continueWatching, runCatching { client.resume() }.getOrDefault(emptyList())))
                    add(Shelf(nextUp, runCatching { client.nextUp() }.getOrDefault(emptyList())))
                    libraries.forEach { lib ->
                        val latest = runCatching { client.latest(lib.id) }.getOrDefault(emptyList())
                        add(Shelf(recently.format(lib.name), latest))
                    }
                }.filter { it.items.isNotEmpty() }
                Result.success(Home(libraries, rows))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Result.failure(e)
            }
        }

        val open = { card: JellyfinCard ->
            navigator.push(MediaDetailScreen(sourceId, card.url, card.title, card.posterUrl))
        }

        Scaffold(
            topBar = {
                AppBar(
                    title = record?.name ?: stringResource(MR.strings.media_segment_servers),
                    navigateUp = navigator::pop,
                )
            },
        ) { padding ->
            Column(Modifier.padding(padding)) {
                IosSearchField(
                    query = query,
                    onQueryChange = { query = it },
                    placeholder = stringResource(MR.strings.jellyfin_search_placeholder),
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                )
                val loaded = home
                val libraries = loaded?.getOrNull()?.libraries.orEmpty()
                if (query.isBlank() && libraries.isNotEmpty()) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState())
                            .padding(horizontal = 16.dp, vertical = 4.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        FilterChip(
                            selected = library == null,
                            onClick = { library = null },
                            label = { Text(stringResource(MR.strings.jellyfin_home)) },
                        )
                        libraries.forEach { lib ->
                            FilterChip(
                                selected = library == lib.id,
                                onClick = { library = lib.id },
                                label = { Text(lib.name) },
                            )
                        }
                    }
                }
                when {
                    query.isNotBlank() -> SearchResults(query, open)
                    loaded == null -> LoadingScreen()
                    loaded.isFailure -> EmptyScreen(message = mediaErrorMessage(context, loaded.exceptionOrNull()!!))
                    library != null -> LibraryGrid(library!!, open)
                    loaded.getOrThrow().rows.isEmpty() -> EmptyScreen(stringResource(MR.strings.no_results_found))
                    else -> LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
                        loaded.getOrThrow().rows.forEach { row ->
                            item(key = row.title) {
                                Column {
                                    GroupedSectionHeader(row.title)
                                    LazyRow(
                                        contentPadding = PaddingValues(horizontal = 16.dp),
                                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        items(row.items, key = { it.url }) { card ->
                                            MediaPosterCell(
                                                title = card.title,
                                                cover = card.posterUrl,
                                                subtitle = card.caption ?: card.year?.toString(),
                                                onClick = { open(card) },
                                                modifier = Modifier.width(118.dp),
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @Composable
    private fun SearchResults(query: String, open: (JellyfinCard) -> Unit) {
        val context = LocalContext.current
        val servers = context.appGraph.jellyfinServers
        var results by remember { mutableStateOf<Result<List<JellyfinCard>>?>(null) }
        LaunchedEffect(query) {
            delay(400)
            results = null
            results = try {
                Result.success(servers.client(sourceId).search(query))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Result.failure(e)
            }
        }
        val current = results
        when {
            current == null -> LoadingScreen()
            current.isFailure -> EmptyScreen(message = mediaErrorMessage(context, current.exceptionOrNull()!!))
            current.getOrThrow().isEmpty() -> EmptyScreen(stringResource(MR.strings.no_results_found))
            else -> CardGrid(current.getOrThrow(), loading = false, end = true, onMore = {}, onRetry = null, open)
        }
    }

    @Composable
    private fun LibraryGrid(libraryId: String, open: (JellyfinCard) -> Unit) {
        val context = LocalContext.current
        val servers = context.appGraph.jellyfinServers
        var grid by remember(libraryId) { mutableStateOf(Grid()) }
        var requested by remember(libraryId) { mutableIntStateOf(1) }
        LaunchedEffect(libraryId, requested) {
            if (grid.end) return@LaunchedEffect
            grid = grid.copy(loading = true, error = null)
            grid = try {
                val (page, total) = servers.client(sourceId).library(libraryId, grid.items.size)
                val fresh = page.filter { card -> grid.items.none { it.url == card.url } }
                Grid(grid.items + fresh, total = if (fresh.isEmpty()) grid.items.size else total)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                grid.copy(loading = false, error = e)
            }
        }
        when {
            grid.items.isEmpty() && grid.error != null -> EmptyScreen(
                message = mediaErrorMessage(context, grid.error!!),
            )
            grid.items.isEmpty() && grid.end -> EmptyScreen(stringResource(MR.strings.no_results_found))
            grid.items.isEmpty() -> LoadingScreen()
            else -> CardGrid(
                grid.items,
                loading = grid.loading,
                end = grid.end,
                onMore = { if (!grid.loading && grid.error == null) requested++ },
                onRetry = if (grid.error != null) ({ requested++ }) else null,
                open = open,
            )
        }
    }

    @Composable
    private fun CardGrid(
        items: List<JellyfinCard>,
        loading: Boolean,
        end: Boolean,
        onMore: () -> Unit,
        onRetry: (() -> Unit)?,
        open: (JellyfinCard) -> Unit,
    ) {
        LazyVerticalGrid(
            columns = GridCells.Adaptive(112.dp),
            contentPadding = PaddingValues(start = 12.dp, end = 12.dp, top = 4.dp, bottom = 24.dp),
            modifier = Modifier.fillMaxSize(),
        ) {
            itemsIndexed(items, key = { _, card -> card.url }) { index, card ->
                if (index >= items.size - 8 && !end) LaunchedEffect(items.size) { onMore() }
                MediaPosterCell(
                    title = card.title,
                    cover = card.posterUrl,
                    subtitle = card.caption ?: card.year?.toString(),
                    onClick = { open(card) },
                )
            }
            if (loading || onRetry != null) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
                        if (onRetry != null) {
                            TextButton(onClick = onRetry) { Text(stringResource(MR.strings.action_retry)) }
                        } else {
                            CircularProgressIndicator()
                        }
                    }
                }
            }
        }
    }
}
