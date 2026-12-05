package mihon.feature.media.stremio.ui

import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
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
import mihon.feature.media.discover.Loadable
import mihon.feature.media.discover.ui.DiscoverHeader
import mihon.feature.media.discover.ui.DiscoverHeroSkeleton
import mihon.feature.media.discover.ui.DiscoverLayoutPreferences
import mihon.feature.media.discover.ui.EditDiscoverSheet
import mihon.feature.media.discover.ui.HeroCarousel
import mihon.feature.media.discover.ui.HeroItem
import mihon.feature.media.discover.ui.PosterRowSkeleton
import mihon.feature.media.discover.ui.RowFailedLine
import mihon.feature.media.stremio.StremioMetaPreview
import mihon.feature.media.stremio.TvCatalogRow
import mihon.feature.media.stremio.TvDiscoverRows
import mihon.feature.media.stremio.TvRow
import mihon.feature.media.tracking.tv.ui.TvRecommendedForYou
import mihon.feature.media.ui.MediaCarouselPoster
import mihon.feature.media.ui.detail.MediaDetailScreen
import mihon.feature.media.ui.library.ContinueWatchingRow
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Tune
import shiori.domain.media.model.MediaSources
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/** Browse › Discover in Movies & TV. */
@Composable
fun TvDiscoverContent(contentPadding: PaddingValues) {
    val navigator = LocalNavigator.currentOrThrow
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val viewModel = metroViewModel<TvDiscoverViewModel>()
    val state by viewModel.state.collectAsStateWithLifecycle()
    var editing by rememberSaveable { mutableStateOf(false) }
    val titles = tvRowTitles(state)
    val open: (StremioMetaPreview) -> Unit = {
        navigator.push(MediaDetailScreen(MediaSources.STREMIO_ID, it.ref.url, it.name, it.poster))
    }
    val addedText = stringResource(MR.strings.stremio_added_to_library)
    val failedText = stringResource(MR.strings.stremio_add_failed)

    LazyColumn(
        contentPadding = PaddingValues(
            top = contentPadding.calculateTopPadding(),
            bottom = contentPadding.calculateBottomPadding() + 24.dp,
        ),
        modifier = Modifier.fillMaxSize(),
    ) {
        state.order.forEach { id ->
            when (id) {
                TvDiscoverRows.FEATURED -> item(key = id) {
                    when (val featured = state.featured) {
                        Loadable.Loading -> DiscoverHeroSkeleton()
                        is Loadable.Ready -> {
                            val items = featured.value
                            HeroCarousel(
                                items = items.map { HeroItem(it.background, it.name, posterFacts(it, genres = true)) },
                                onWatch = { open(items[it]) },
                                onOpen = { open(items[it]) },
                                onAdd = { index ->
                                    scope.launch {
                                        val added = viewModel.addToLibrary(items[index])
                                        Toast.makeText(
                                            context,
                                            if (added) addedText else failedText,
                                            Toast.LENGTH_SHORT,
                                        )
                                            .show()
                                        if (added) viewModel.loadContinueWatching()
                                    }
                                },
                            )
                        }
                        is Loadable.Failed -> Unit
                    }
                }
                TvDiscoverRows.CONTINUE -> if (state.continueWatching.isNotEmpty()) {
                    item(key = id) {
                        ContinueWatchingRow(
                            entries = state.continueWatching,
                            onPlay = { entry ->
                                scope.launch {
                                    runCatching {
                                        context.appGraph.mediaPlaybackLauncher.pressPlay(
                                            context,
                                            entry.media,
                                            entry.resume?.id,
                                        )
                                    }.onFailure {
                                        navigator.push(MediaDetailScreen(entry.media.sourceId, entry.media.url))
                                    }
                                }
                            },
                            onOpen = {
                                navigator.push(MediaDetailScreen(it.media.sourceId, it.media.url, it.media.title))
                            },
                            header = { DiscoverHeader(titles.getValue(id)) },
                            horizontalPadding = 16.dp,
                        )
                    }
                }
                TvDiscoverRows.RECOMMENDED -> item(key = id) { TvRecommendedForYou() }
                TvDiscoverRows.GENRES -> item(key = id) {
                    DiscoverHeader(titles.getValue(id))
                    GenreCapsules(state.genres) { genre ->
                        val row = state.row(TvRow.POPULAR_MOVIES.id) ?: state.catalogRows.firstOrNull {
                            it.catalog.genres.contains(genre)
                        } ?: return@GenreCapsules
                        navigator.push(StremioCatalogScreen(row.addon.key, row.catalog.key, genre, genre))
                    }
                }
                else -> state.row(id)?.let { row ->
                    val loadable = state.items[id] ?: Loadable.Loading
                    if (loadable is Loadable.Ready && loadable.value.isEmpty()) return@let
                    item(key = id) {
                        CatalogRow(
                            row = row,
                            title = titles[id].orEmpty(),
                            caption = rowCaption(row, state.year),
                            loadable = loadable,
                            onOpen = open,
                            onRetry = { viewModel.retry(id) },
                            onSeeAll = {
                                navigator.push(
                                    StremioCatalogScreen(
                                        addonKey = row.addon.key,
                                        catalogKey = row.catalog.key,
                                        title = titles[id].orEmpty(),
                                        genre = row.extra.firstOrNull { it.first == "genre" }?.second,
                                    ),
                                )
                            },
                        )
                    }
                }
            }
        }
        if (state.loaded) {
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
    }

    if (editing) {
        val preferences = context.appGraph.stremioPreferences
        val fullTitles = titles + state.catalogRows.filter { it.fixed == null }.associate { row ->
            row.id to listOf(row.catalog.name, typeLabel(row.catalog.type), row.addon.name).joinToString(" · ")
        }
        EditDiscoverSheet(
            available = state.available,
            titles = fullTitles,
            onDismissRequest = { editing = false },
            layout = DiscoverLayoutPreferences(
                preferences.discoverOrder,
                preferences.discoverHidden,
                preferences::resetDiscover,
            ),
        )
    }
}

@Composable
private fun CatalogRow(
    row: TvCatalogRow,
    title: String,
    caption: String?,
    loadable: Loadable<List<StremioMetaPreview>>,
    onOpen: (StremioMetaPreview) -> Unit,
    onRetry: () -> Unit,
    onSeeAll: () -> Unit,
) {
    when (loadable) {
        is Loadable.Failed -> RowFailedLine(title, onRetry)
        Loadable.Loading -> {
            DiscoverHeader(title, caption)
            PosterRowSkeleton()
        }
        is Loadable.Ready -> {
            DiscoverHeader(
                title,
                caption,
                onSeeAll.takeIf {
                    row.catalog.supports("skip") || loadable.value.size >= 10
                },
            )
            StremioPosterRow(loadable.value, onOpen)
        }
    }
}

/** A carousel of add-on posters. */
@Composable
fun StremioPosterRow(items: List<StremioMetaPreview>, onOpen: (StremioMetaPreview) -> Unit) {
    LazyRow(
        contentPadding = PaddingValues(horizontal = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        items(items, key = { it.type + it.id }) { item ->
            MediaCarouselPoster(
                title = item.name,
                cover = item.poster,
                subtitle = posterFacts(item, anime = stremioAnimeLabel(item)),
                onClick = { onOpen(item) },
            )
        }
    }
}

@Composable
private fun GenreCapsules(genres: List<String>, onPick: (String) -> Unit) {
    LazyRow(
        contentPadding = PaddingValues(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        items(genres) { genre ->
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

/** At most two facts: "2010 · ★ 8.8"; the hero shows genres before the year. */
fun posterFacts(item: StremioMetaPreview, genres: Boolean = false, anime: String? = null): String = listOfNotNull(
    anime,
    item.genres.take(2).joinToString(" · ").ifBlank { null }.takeIf { genres },
    item.year?.toString(),
    item.imdbRating?.let { "★ %.1f".format(it) }.takeIf { !genres },
).joinToString(" · ")

@Composable
private fun rowCaption(row: TvCatalogRow, year: Int): String? = when {
    row.fixed?.thisYear == true -> year.toString()
    row.fixed != null -> null
    else -> listOf(typeLabel(row.catalog.type), row.addon.name).joinToString(" · ")
}

/** "Movies", "Shows", or the add-on's own type name. */
@Composable
fun typeLabel(type: String): String = when (type) {
    "movie" -> stringResource(MR.strings.stremio_type_movies)
    "series" -> stringResource(MR.strings.stremio_type_series)
    else -> type.replaceFirstChar { it.titlecase() }
}

/** Every row's title, for the rows and Edit Discover. */
@Composable
fun tvRowTitles(state: TvDiscoverViewModel.State): Map<String, String> {
    val fixed = mapOf(
        TvDiscoverRows.FEATURED to stringResource(MR.strings.discover_row_featured),
        TvDiscoverRows.CONTINUE to stringResource(MR.strings.media_continue_watching),
        TvDiscoverRows.RECOMMENDED to stringResource(MR.strings.tv_recommended_for_you),
        TvDiscoverRows.GENRES to stringResource(MR.strings.discover_row_genres),
        TvRow.POPULAR_MOVIES.id to stringResource(MR.strings.tv_row_popular_movies),
        TvRow.POPULAR_SERIES.id to stringResource(MR.strings.tv_row_popular_series),
        TvRow.TOP_MOVIES.id to stringResource(MR.strings.tv_row_top_movies),
        TvRow.TOP_SERIES.id to stringResource(MR.strings.tv_row_top_series),
        TvRow.NEW_MOVIES.id to stringResource(MR.strings.tv_row_new_movies),
        TvRow.NEW_SERIES.id to stringResource(MR.strings.tv_row_new_series),
    )
    val catalogs = state.catalogRows.filter { it.fixed == null }.associate { row ->
        row.id to row.catalog.name
    }
    return fixed + catalogs
}
