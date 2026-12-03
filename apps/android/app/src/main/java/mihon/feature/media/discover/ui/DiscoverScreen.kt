package mihon.feature.media.discover.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.zacsweers.metrox.viewmodel.metroViewModel
import eu.kanade.presentation.browse.components.iosChipColors
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.core.AniListAiring
import mihon.feature.media.discover.AiringEntry
import mihon.feature.media.discover.AniListQueries
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.discover.CatalogQuery
import mihon.feature.media.discover.CatalogSeason
import mihon.feature.media.discover.DiscoverLayout
import mihon.feature.media.discover.DiscoverRow
import mihon.feature.media.discover.DiscoverViewModel
import mihon.feature.media.discover.Loadable
import mihon.feature.media.discover.schedule.ScheduleScreen
import mihon.feature.media.ui.MediaCarouselPoster
import mihon.feature.media.ui.browse.MediaRowScreen
import mihon.feature.media.ui.browse.itemSubtitle
import mihon.feature.media.ui.detail.MediaDetailScreen
import mihon.feature.media.ui.library.ContinueWatchingRow
import mihon.feature.media.ui.library.MediaLibraryEntry
import mihon.feature.titles.aniListTitle
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Tune
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

/** Browse › Discover in Anime mode: the hero, then the rows in the user's order. */
@Composable
fun DiscoverContent(contentPadding: PaddingValues) {
    val navigator = LocalNavigator.currentOrThrow
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val viewModel = metroViewModel<DiscoverViewModel>()
    val state by viewModel.state.collectAsStateWithLifecycle()
    val actions = rememberCatalogActions()
    var editing by rememberSaveable { mutableStateOf(false) }
    val info: (CatalogMedia) -> Unit = { navigator.push(CatalogInfoScreen(it)) }
    val seeAll: (String, CatalogQuery) -> Unit = { title, query -> navigator.push(DiscoverGridScreen(title, query)) }

    val titles = rowTitles(state)
    val seasonText = seasonCaption(state.season)
    val becauseTitles = state.because.associate { (seed, _) ->
        seed.anilistId to stringResource(MR.strings.discover_because_you_watched, seed.title)
    }
    val play: (MediaLibraryEntry) -> Unit = { entry ->
        scope.launch {
            runCatching { context.appGraph.mediaPlaybackLauncher.play(context, entry.media, entry.resume?.id) }
                .onFailure { navigator.push(MediaDetailScreen(entry.media.sourceId, entry.media.url)) }
        }
    }
    LazyColumn(
        contentPadding = PaddingValues(
            top = contentPadding.calculateTopPadding(),
            bottom = contentPadding.calculateBottomPadding() + 24.dp,
        ),
        modifier = Modifier.fillMaxSize(),
    ) {
        state.order.forEach { id ->
            val row = DiscoverRow.of(id)
            when {
                row == DiscoverRow.FEATURED -> item(key = id) {
                    when (val featured = state.featured) {
                        is Loadable.Ready -> DiscoverHero(featured.value, actions.open, actions.addToPlan, info)
                        Loadable.Loading -> DiscoverHeroSkeleton()
                        is Loadable.Failed -> Unit
                    }
                }
                row == DiscoverRow.CONTINUE -> if (state.continueWatching.isNotEmpty()) {
                    item(key = id) {
                        DiscoverHeader(titles.getValue(id))
                        ContinueWatchingRow(
                            entries = state.continueWatching,
                            onPlay = play,
                            onOpen = {
                                navigator.push(MediaDetailScreen(it.media.sourceId, it.media.url, it.media.title))
                            },
                            showHeader = false,
                            horizontalPadding = 16.dp,
                        )
                    }
                }
                row == DiscoverRow.AIRING_TODAY -> item(key = id) {
                    DiscoverHeader(titles.getValue(id), onSeeAll = { navigator.push(ScheduleScreen()) })
                    AiringTodayRow(state.airingToday, titles.getValue(id), actions.open, viewModel::loadAiringToday)
                }
                row == DiscoverRow.BECAUSE -> state.because.forEach { (seed, loadable) ->
                    catalogRow(
                        key = "$id:${seed.anilistId}",
                        title = becauseTitles[seed.anilistId].orEmpty(),
                        caption = null,
                        loadable = loadable,
                        actions = actions,
                        onRetry = { viewModel.loadBecause(seed) },
                    )
                }
                row == DiscoverRow.GENRES -> item(key = id) {
                    DiscoverHeader(titles.getValue(id))
                    GenreChips { genre -> seeAll(genre, viewModel.queryFor(DiscoverRow.POPULAR).copy(genre = genre)) }
                }
                row != null -> {
                    val caption = if (row == DiscoverRow.SEASON) seasonText else null
                    catalogRow(
                        key = id,
                        title = titles.getValue(id),
                        caption = caption,
                        loadable = state.rows[row] ?: Loadable.Loading,
                        actions = actions,
                        onRetry = { viewModel.loadRow(row) },
                        onSeeAll = { seeAll(titles.getValue(id), viewModel.queryFor(row)) },
                    )
                }
                else -> DiscoverLayout.sourceIdOf(id)?.let { sourceId ->
                    sourceRow(id, sourceId, titles[id].orEmpty(), state, viewModel::loadSource)
                }
            }
        }
        item(key = "edit") {
            Box(Modifier.fillMaxWidth().padding(top = 20.dp), contentAlignment = Alignment.Center) {
                TextButton(onClick = { editing = true }) {
                    Icon(MaterialSymbols.Rounded.Tune, null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(stringResource(MR.strings.discover_edit))
                }
            }
        }
    }

    if (editing) EditDiscoverSheet(state.available, titles, onDismissRequest = { editing = false })
}

private fun LazyListScope.catalogRow(
    key: String,
    title: String,
    caption: String?,
    loadable: Loadable<List<CatalogMedia>>,
    actions: CatalogActions,
    onRetry: () -> Unit,
    onSeeAll: (() -> Unit)? = null,
) {
    if (loadable is Loadable.Ready && loadable.value.isEmpty()) return
    item(key = key) {
        when (loadable) {
            is Loadable.Failed -> RowFailedLine(title, onRetry)
            else -> {
                DiscoverHeader(title, caption, onSeeAll.takeIf { loadable is Loadable.Ready })
                if (loadable is Loadable.Ready) {
                    val navigator = LocalNavigator.currentOrThrow
                    CatalogPosterRow(loadable.value, actions.open, onLongClick = {
                        navigator.push(CatalogInfoScreen(it))
                    })
                } else {
                    PosterRowSkeleton()
                }
            }
        }
    }
}

private fun LazyListScope.sourceRow(
    key: String,
    sourceId: Long,
    title: String,
    state: DiscoverViewModel.State,
    onRetry: (Long) -> Unit,
) {
    val loadable = state.sources[sourceId] ?: return
    item(key = key) {
        val navigator = LocalNavigator.currentOrThrow
        when (loadable) {
            is Loadable.Failed -> RowFailedLine(title, { onRetry(sourceId) })
            Loadable.Loading -> {
                DiscoverHeader(title)
                PosterRowSkeleton()
            }
            is Loadable.Ready -> {
                val latest = loadable.value
                DiscoverHeader(
                    title = title,
                    caption = latest.home.title,
                    onSeeAll = latest.rowId?.let { rowId ->
                        { navigator.push(MediaRowScreen(sourceId, rowId, latest.home.title)) }
                    },
                )
                LazyRow(
                    contentPadding = PaddingValues(horizontal = 12.dp),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    items(latest.home.items, key = { it.url }) { item ->
                        MediaCarouselPoster(
                            title = item.title,
                            cover = item.cover,
                            subtitle = itemSubtitle(item),
                            onClick = { navigator.push(MediaDetailScreen(sourceId, item.url, item.title, item.cover)) },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun AiringTodayRow(
    loadable: Loadable<List<AiringEntry>>,
    title: String,
    onOpen: (CatalogMedia) -> Unit,
    onRetry: () -> Unit,
) {
    when (loadable) {
        Loadable.Loading -> PosterRowSkeleton()
        is Loadable.Failed -> RowFailedLine(title, onRetry)
        is Loadable.Ready -> {
            val now = System.currentTimeMillis()
            // What's still to come first; what aired earlier today after it.
            val entries = loadable.value
                .sortedWith(compareBy({ it.airingAtMs < now - LIVE_WINDOW_MS }, { it.airingAtMs }))
            if (entries.isEmpty()) {
                Text(
                    stringResource(MR.strings.schedule_nothing_today),
                    modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp),
                )
                return
            }
            val time = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT)
            LazyRow(
                contentPadding = PaddingValues(horizontal = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                items(entries, key = { it.id }) { entry ->
                    val at = Instant.ofEpochMilli(entry.airingAtMs).atZone(ZoneId.systemDefault()).toLocalTime()
                    val whenText = when {
                        entry.airingAtMs in (now - LIVE_WINDOW_MS)..now -> stringResource(MR.strings.schedule_live)
                        entry.airingAtMs > now -> stringResource(
                            MR.strings.schedule_in,
                            AniListAiring.countdown(entry.airingAtMs - now),
                        )
                        else -> time.format(at)
                    }
                    MediaCarouselPoster(
                        title = aniListTitle(entry.media.title, entry.media.english),
                        cover = entry.media.cover,
                        subtitle = stringResource(MR.strings.schedule_episode_short, entry.episode) + " · " + whenText,
                        onClick = { onOpen(entry.media) },
                    )
                }
            }
        }
    }
}

@Composable
private fun GenreChips(onPick: (String) -> Unit) {
    LazyRow(
        contentPadding = PaddingValues(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        items(AniListQueries.GENRES) { genre ->
            FilterChip(
                selected = false,
                onClick = { onPick(genre) },
                label = { Text(genre) },
                shape = CircleShape,
                border = null,
                colors = iosChipColors(),
            )
        }
    }
}

@Composable
private fun seasonCaption(season: Pair<CatalogSeason, Int>) = seasonLabel(season.first, season.second)

/** Every row's title by id, for the rows and Edit Discover. */
@Composable
fun rowTitles(state: DiscoverViewModel.State): Map<String, String> {
    val fixed = DiscoverRow.entries.associate { row ->
        row.id to stringResource(
            when (row) {
                DiscoverRow.FEATURED -> MR.strings.discover_row_featured
                DiscoverRow.CONTINUE -> MR.strings.media_continue_watching
                DiscoverRow.TRENDING -> MR.strings.discover_row_trending
                DiscoverRow.SEASON -> MR.strings.discover_row_season
                DiscoverRow.AIRING_TODAY -> MR.strings.discover_row_airing_today
                DiscoverRow.BECAUSE -> MR.strings.discover_row_because
                DiscoverRow.POPULAR -> MR.strings.discover_row_popular
                DiscoverRow.TOP_RATED -> MR.strings.discover_row_top_rated
                DiscoverRow.GENRES -> MR.strings.discover_row_genres
            },
        )
    }
    val sources = state.sourceNames.map { (id, name) ->
        DiscoverLayout.sourceRowId(id) to stringResource(MR.strings.discover_row_latest_on, name)
    }
    return fixed + sources
}

private const val LIVE_WINDOW_MS = 30 * 60_000L
