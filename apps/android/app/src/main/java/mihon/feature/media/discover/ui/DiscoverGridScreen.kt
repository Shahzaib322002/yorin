package mihon.feature.media.discover.ui

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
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
import eu.kanade.presentation.browse.components.iosChipColors
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.components.DropdownMenu
import eu.kanade.presentation.util.Screen
import kotlinx.coroutines.CancellationException
import mihon.app.di.appGraph
import mihon.feature.media.discover.AniListQueries
import mihon.feature.media.discover.CatalogFormat
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.discover.CatalogQuery
import mihon.feature.media.discover.CatalogSeason
import mihon.feature.media.discover.CatalogSort
import mihon.feature.media.ui.MediaPosterCell
import mihon.feature.media.ui.mediaErrorMessage
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.KeyboardArrowDown
import mihon.icons.materialsymbols.rounded.Refresh
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import tachiyomi.presentation.core.screens.EmptyScreenAction
import tachiyomi.presentation.core.screens.LoadingScreen
import java.time.LocalDate

/** See all for an AniList row: a paged poster grid with Sort, Year, Season, Format and Genre filters. */
class DiscoverGridScreen(private val title: String, private val initial: CatalogQuery) : Screen() {

    private data class PageState(
        val items: List<CatalogMedia> = emptyList(),
        val page: Int = 0,
        val loading: Boolean = false,
        val end: Boolean = false,
        val error: Throwable? = null,
    )

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val client = context.appGraph.aniListCatalogClient
        val actions = rememberCatalogActions()
        var query by rememberSaveable { mutableStateOf(initial) }
        var state by remember(query) { mutableStateOf(PageState()) }
        var requested by remember(query) { mutableStateOf(1) }

        LaunchedEffect(query, requested) {
            if (state.loading || state.end || requested <= state.page) return@LaunchedEffect
            state = state.copy(loading = true, error = null)
            state = try {
                val page = client.browse(query, state.page + 1, PER_PAGE)
                val fresh = page.items.filter { item -> state.items.none { it.id == item.id } }
                PageState(state.items + fresh, state.page + 1, loading = false, end = !page.hasNextPage)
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
                    bottomContent = { FilterBar(query, onChange = { query = it }) },
                )
            },
        ) { padding ->
            Box(Modifier.padding(padding)) {
                when {
                    state.items.isEmpty() && state.error != null -> EmptyScreen(
                        message = mediaErrorMessage(context, state.error!!),
                        actions = persistentRetry { requested = state.page + 1 },
                    )
                    state.items.isEmpty() && state.end -> EmptyScreen(stringResource(MR.strings.no_results_found))
                    state.items.isEmpty() -> LoadingScreen()
                    else -> LazyVerticalGrid(
                        columns = GridCells.Adaptive(112.dp),
                        contentPadding = PaddingValues(start = 12.dp, end = 12.dp, top = 4.dp, bottom = 24.dp),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        itemsIndexed(state.items, key = { _, item -> item.id }) { index, item ->
                            if (index >= state.items.size - 8) {
                                LaunchedEffect(state.items.size) { requested = state.page + 1 }
                            }
                            MediaPosterCell(
                                title = item.title,
                                cover = item.cover,
                                subtitle = catalogSubtitle(item),
                                onClick = { actions.open(item) },
                                onLongClick = { navigator.push(CatalogInfoScreen(item)) },
                            )
                        }
                        if (state.loading || state.error != null) {
                            item(span = { GridItemSpan(maxLineSpan) }) {
                                Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
                                    if (state.loading) {
                                        CircularProgressIndicator()
                                    } else {
                                        TextButton(onClick = { requested = state.page + 1 }) {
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

    companion object {
        private const val PER_PAGE = 30
    }
}

private fun persistentRetry(onRetry: () -> Unit) =
    listOf(EmptyScreenAction(MR.strings.action_retry, MaterialSymbols.Rounded.Refresh, onRetry))

/** One capsule per filter; each opens a short menu. "Any" clears it. */
@Composable
private fun FilterBar(query: CatalogQuery, onChange: (CatalogQuery) -> Unit) {
    val any = stringResource(MR.strings.discover_filter_any)
    val currentYear = LocalDate.now().year
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState())
            .padding(horizontal = 16.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        FilterMenu(
            label = sortLabel(query.sort),
            active = false,
            options = SORTS.map { it to sortLabel(it) },
            onPick = { onChange(query.copy(sort = it ?: CatalogSort.POPULARITY_DESC)) },
            anyLabel = null,
        )
        FilterMenu(
            label = query.year?.toString() ?: stringResource(MR.strings.discover_filter_year),
            active = query.year != null,
            options = (currentYear + 1 downTo 1970).map { it to it.toString() },
            onPick = { onChange(query.copy(year = it)) },
            anyLabel = any,
        )
        FilterMenu(
            label = query.season?.label() ?: stringResource(MR.strings.discover_filter_season),
            active = query.season != null,
            options = CatalogSeason.entries.map { it to it.label() },
            onPick = { season ->
                // A season needs a year; pick this one unless the user chose another.
                val year = if (season != null) query.year ?: currentYear else query.year
                onChange(query.copy(season = season, year = year))
            },
            anyLabel = any,
        )
        FilterMenu(
            label = query.format?.let { formatLabel(it.name) } ?: stringResource(MR.strings.discover_filter_format),
            active = query.format != null,
            options = CatalogFormat.entries.map { it to formatLabel(it.name) },
            onPick = { onChange(query.copy(format = it)) },
            anyLabel = any,
        )
        FilterMenu(
            label = query.genre ?: stringResource(MR.strings.discover_filter_genre),
            active = query.genre != null,
            options = AniListQueries.GENRES.map { it to it },
            onPick = { onChange(query.copy(genre = it)) },
            anyLabel = any,
        )
    }
}

@Composable
internal fun <T> FilterMenu(
    label: String,
    active: Boolean,
    options: List<Pair<T, String>>,
    onPick: (T?) -> Unit,
    anyLabel: String?,
) {
    var open by remember { mutableStateOf(false) }
    Box {
        FilterChip(
            selected = active,
            onClick = { open = true },
            label = { Text(label) },
            trailingIcon = {
                Icon(
                    MaterialSymbols.Rounded.KeyboardArrowDown,
                    null,
                    modifier = Modifier.size(FilterChipDefaults.IconSize),
                )
            },
            shape = CircleShape,
            border = null,
            colors = iosChipColors(),
        )
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            if (anyLabel != null) {
                DropdownMenuItem(
                    text = { Text(anyLabel) },
                    onClick = {
                        open = false
                        onPick(null)
                    },
                )
            }
            options.forEach { (value, text) ->
                DropdownMenuItem(
                    text = { Text(text) },
                    onClick = {
                        open = false
                        onPick(value)
                    },
                )
            }
        }
    }
}

private val SORTS = listOf(
    CatalogSort.POPULARITY_DESC,
    CatalogSort.TRENDING_DESC,
    CatalogSort.SCORE_DESC,
    CatalogSort.START_DATE_DESC,
)

@Composable
private fun sortLabel(sort: CatalogSort): String = stringResource(
    when (sort) {
        CatalogSort.TRENDING_DESC -> MR.strings.discover_sort_trending
        CatalogSort.SCORE_DESC -> MR.strings.discover_sort_score
        CatalogSort.START_DATE_DESC -> MR.strings.discover_sort_newest
        else -> MR.strings.discover_sort_popular
    },
)
