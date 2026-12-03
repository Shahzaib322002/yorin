package mihon.feature.tv

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.FilterChip
import androidx.tv.material3.FilterChipDefaults
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import mihon.app.di.appGraph
import mihon.feature.media.ui.MediaLibrarySort
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.library.MediaLibraryGrouping
import tachiyomi.domain.manga.model.Manga
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.collectAsState

/**
 * The library, as on desktop: one tab per mode (Anime, Movies & TV, Manga), the mode's categories beside it, and
 * the chosen category's titles as a poster grid, with Continue watching on top.
 */
@Composable
fun TvLibraryPage() {
    val context = LocalContext.current
    val items = rememberTvItems()
    val library = libraryState()
    val hidden by context.appGraph.mediaPreferences.hiddenModes.collectAsState()
    val modes = listOf(MediaMode.ANIME, MediaMode.MOVIES_TV, MediaMode.MANGA).filter { it.name !in hidden }
    var modeName by rememberSaveable { mutableStateOf<String?>(null) }
    // Until a tab is picked: the first mode that has titles, so the page never opens on an empty tab.
    val mode = modes.firstOrNull { it.name == modeName }
        ?: modes.firstOrNull { it.isMedia && library.ofMode(it).isNotEmpty() }
        ?: modes.firstOrNull()
    var categoryId by rememberSaveable(mode) { mutableStateOf<Long?>(null) }
    var manga by remember { mutableStateOf<List<Manga>?>(null) }
    LaunchedEffect(mode) {
        if (mode == MediaMode.MANGA && manga == null) {
            manga = context.appGraph.getFavorites.await().sortedBy { it.title.lowercase() }
        }
    }

    val allLabel = stringResource(MR.strings.label_library)
    val continueLabel = stringResource(MR.strings.media_continue_watching)
    val categories: List<Pair<Long?, String>>
    val titles: List<TvItem>
    val continuing: List<TvItem>
    if (mode == null || mode == MediaMode.MANGA) {
        categories = emptyList()
        titles = manga.orEmpty().map(items::manga)
        continuing = emptyList()
    } else {
        val entries = library.ofMode(mode)
        val tabs = MediaLibraryGrouping.tabs(
            entries = entries,
            categories = library.categories,
            statusCategories = library.statusCategories,
            allLabel = allLabel,
            sort = MediaLibrarySort.LAST_WATCHED,
        ).filter { it.entries.isNotEmpty() }
        categories = listOf<Pair<Long?, String>>(null to "$allLabel  ${entries.size}") +
            tabs.takeIf { it.size > 1 }.orEmpty().map { it.category.id to "${it.category.name}  ${it.entries.size}" }
        val shown = tabs.firstOrNull { it.category.id == categoryId }?.entries
            ?: MediaLibraryGrouping.tabs(entries, emptyList(), emptyMap(), allLabel, MediaLibrarySort.LAST_WATCHED)
                .first().entries
        titles = shown.map { items.library(it) }
        continuing = library.continuing(mode).map(items::continuing)
    }

    var focused by remember { mutableStateOf<TvItem?>(null) }
    val start = LocalTvContentStart.current
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val gap = TvDimens.CardGap
        val columns = ((maxWidth - start - TvDimens.SafeHorizontal + gap) / (TvDimens.PosterWidth + gap))
            .toInt().coerceAtLeast(1)
        TvBackdrop(focused)
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(top = TvDimens.SafeVertical, bottom = TvDimens.SafeVertical),
        ) {
            item(key = "title") {
                Text(
                    allLabel,
                    style = MaterialTheme.typography.headlineSmall,
                    modifier = Modifier.padding(start = start, bottom = 6.dp),
                )
            }
            item(key = "modes") {
                TvChips(
                    options = modes.map { it.name to stringResource(it.label) },
                    selected = mode?.name,
                    onSelect = {
                        modeName = it
                        focused = null
                    },
                )
            }
            if (categories.size > 1) {
                item(key = "categories:${mode?.name}") {
                    TvChips(options = categories, selected = categoryId, onSelect = { categoryId = it })
                }
            }
            if (continuing.isNotEmpty() && categoryId == null) {
                item(key = "continue") {
                    TvRow(TvRowData("continue", continueLabel, continuing, wide = true), onFocus = { focused = it })
                }
            }
            if (titles.isEmpty() && (mode != MediaMode.MANGA || manga != null)) {
                item(key = "empty") {
                    Text(
                        stringResource(MR.strings.tvui_library_empty),
                        style = MaterialTheme.typography.titleMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(start = start, top = 48.dp, end = TvDimens.SafeHorizontal),
                    )
                }
            }
            titles.chunked(columns).forEachIndexed { index, row ->
                item(key = "row:${mode?.name}:$categoryId:$index") {
                    Row(
                        Modifier.padding(start = start, top = if (index == 0) 24.dp else 20.dp),
                        horizontalArrangement = Arrangement.spacedBy(gap),
                    ) {
                        row.forEach { item ->
                            TvCard(item, width = TvDimens.PosterWidth, wide = false, onFocus = { focused = item })
                        }
                    }
                }
            }
        }
    }
}

private val MediaMode.label
    get() = when (this) {
        MediaMode.ANIME -> MR.strings.media_mode_anime
        MediaMode.MOVIES_TV -> MR.strings.media_mode_movies_tv
        MediaMode.MANGA -> MR.strings.media_mode_manga
    }

/** A row of tabs as chips: the selected one tinted, the focused one white. */
@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
private fun <T> TvChips(options: List<Pair<T, String>>, selected: T, onSelect: (T) -> Unit) {
    LazyRow(
        modifier = Modifier.focusRestorer(),
        contentPadding = PaddingValues(
            start = LocalTvContentStart.current,
            end = TvDimens.SafeHorizontal,
            top = 10.dp,
            bottom = 4.dp,
        ),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        items(options, key = { it.first.toString() }) { (value, label) ->
            FilterChip(
                selected = value == selected,
                onClick = { onSelect(value) },
                colors = FilterChipDefaults.colors(
                    selectedContainerColor = MaterialTheme.colorScheme.primary.copy(alpha = 0.35f),
                    selectedContentColor = MaterialTheme.colorScheme.onSurface,
                    focusedContainerColor = MaterialTheme.colorScheme.onSurface,
                    focusedContentColor = MaterialTheme.colorScheme.inverseOnSurface,
                    focusedSelectedContainerColor = MaterialTheme.colorScheme.onSurface,
                    focusedSelectedContentColor = MaterialTheme.colorScheme.inverseOnSurface,
                ),
            ) {
                Text(label, style = MaterialTheme.typography.labelLarge)
            }
        }
    }
}
