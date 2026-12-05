package mihon.feature.media.stremio.ui

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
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
import mihon.app.di.appGraph
import mihon.feature.media.discover.ui.FilterMenu
import mihon.feature.media.stremio.StremioMetaPreview
import mihon.feature.media.stremio.TvDiscoverRows
import mihon.feature.media.ui.MediaPosterCell
import mihon.feature.media.ui.detail.MediaDetailScreen
import mihon.feature.media.ui.mediaErrorMessage
import shiori.domain.media.model.MediaSources
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import tachiyomi.presentation.core.screens.LoadingScreen

/**
 * See all for an add-on catalog: a poster grid paged with the catalog's `skip` extra, with capsules for the type
 * (when the add-on has the same catalog for movies and shows) and the genre (when the catalog takes one).
 */
class StremioCatalogScreen(
    private val addonKey: String,
    private val catalogKey: String,
    private val title: String,
    private val genre: String? = null,
) : Screen() {

    private data class PageState(
        val items: List<StremioMetaPreview> = emptyList(),
        val loading: Boolean = false,
        val end: Boolean = false,
        val error: Throwable? = null,
    )

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val graph = context.appGraph
        val addons by graph.stremioAddonManager.addons.collectAsState()
        val addon = addons?.firstOrNull { it.key == addonKey }
        var key by rememberSaveable { mutableStateOf(catalogKey) }
        var genreFilter by rememberSaveable { mutableStateOf(genre) }
        val catalog = addon?.manifest?.catalogs?.firstOrNull { it.key == key }
        var state by remember(key, genreFilter) { mutableStateOf(PageState()) }
        var requested by remember(key, genreFilter) { mutableIntStateOf(1) }

        LaunchedEffect(Unit) { graph.stremioAddonManager.start() }
        LaunchedEffect(catalog, genreFilter, requested) {
            if (addon == null || catalog == null || state.end) return@LaunchedEffect
            state = state.copy(loading = true, error = null)
            state = try {
                val extra = listOfNotNull(
                    genreFilter?.let { "genre" to it },
                    state.items.size.takeIf { it > 0 }?.let { "skip" to it.toString() },
                )
                val page = graph.stremioProvider.catalog(addon, catalog, extra)
                val fresh = page.filter { item -> state.items.none { it.id == item.id } }
                PageState(state.items + fresh, end = fresh.isEmpty() || !catalog.supports("skip"))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                state.copy(loading = false, error = e)
            }
        }

        Scaffold(
            topBar = {
                AppBar(
                    title = title,
                    navigateUp = navigator::pop,
                    bottomContent = if (addon != null && catalog != null) {
                        {
                            val sibling = TvDiscoverRows.sibling(addon, catalog)
                            val genres = catalog.genres
                            if (sibling != null || genres.isNotEmpty()) {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .horizontalScroll(rememberScrollState())
                                        .padding(horizontal = 16.dp, vertical = 6.dp),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    if (sibling != null) {
                                        FilterMenu(
                                            label = typeLabel(catalog.type),
                                            active = false,
                                            options = listOf(catalog, sibling).map { it.key to typeLabel(it.type) },
                                            onPick = { picked -> picked?.let { key = it } },
                                            anyLabel = null,
                                        )
                                    }
                                    if (genres.isNotEmpty()) {
                                        FilterMenu(
                                            label = genreFilter ?: stringResource(MR.strings.discover_filter_genre),
                                            active = genreFilter != null,
                                            options = genres.map { it to it },
                                            onPick = { genreFilter = it },
                                            anyLabel = stringResource(MR.strings.discover_filter_any)
                                                .takeIf { catalog.required().none { it.name == "genre" } },
                                        )
                                    }
                                }
                            }
                        }
                    } else {
                        null
                    },
                )
            },
        ) { padding ->
            Box(Modifier.padding(padding)) {
                when {
                    state.items.isEmpty() && state.error != null -> EmptyScreen(
                        message = mediaErrorMessage(context, state.error!!),
                    )
                    state.items.isEmpty() && state.end -> EmptyScreen(stringResource(MR.strings.no_results_found))
                    state.items.isEmpty() -> LoadingScreen()
                    else -> LazyVerticalGrid(
                        columns = GridCells.Adaptive(112.dp),
                        contentPadding = PaddingValues(start = 12.dp, end = 12.dp, top = 4.dp, bottom = 24.dp),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        itemsIndexed(state.items, key = { _, item -> item.type + item.id }) { index, item ->
                            if (index >= state.items.size - 8 && !state.end) {
                                LaunchedEffect(state.items.size) { if (!state.loading) requested++ }
                            }
                            MediaPosterCell(
                                title = item.name,
                                cover = item.poster,
                                subtitle = posterFacts(item, anime = stremioAnimeLabel(item)),
                                onClick = {
                                    navigator.push(
                                        MediaDetailScreen(
                                            MediaSources.STREMIO_ID,
                                            item.ref.url,
                                            item.name,
                                            item.poster,
                                        ),
                                    )
                                },
                            )
                        }
                        if (state.loading || state.error != null) {
                            item(span = { GridItemSpan(maxLineSpan) }) {
                                Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
                                    if (state.loading) {
                                        CircularProgressIndicator()
                                    } else {
                                        TextButton(onClick = { requested++ }) {
                                            Text(stringResource(MR.strings.action_retry))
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
}
