package mihon.feature.tv

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.FilterChip
import androidx.tv.material3.FilterChipDefaults
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.zacsweers.metrox.viewmodel.metroViewModel
import kotlinx.coroutines.delay
import mihon.app.di.appGraph
import mihon.feature.media.discover.Loadable
import mihon.feature.media.ui.detail.MediaDetailScreen
import mihon.feature.media.ui.search.MediaSearchRanking
import mihon.feature.media.ui.search.MediaSearchViewModel
import mihon.feature.media.ui.search.SearchScope
import mihon.feature.media.ui.search.SearchScopes
import mihon.feature.media.ui.search.SearchSection
import mihon.feature.media.ui.search.label
import mihon.feature.media.ui.search.popularLabel
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.History
import mihon.icons.materialsymbols.rounded.Search
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.collectAsState

/**
 * Search on TV: one field (the system keyboard, with its voice input, opens on OK), scope chips (Everything and the
 * sections that are on), the recent searches and the scope's popular rows, then the results split by type (In your
 * library, Movies, TV shows, Anime) and each anime source's row. Manga on TV searches the library only.
 *
 * Like the desktop app it opens on the section you came from ([initialScope], Anime, Movies & TV or Manga); from a
 * place without one ([SearchScope.ALL]: Home, Library, Settings) it opens on the scope last searched in. Everything
 * stays the first chip.
 */
@Composable
fun TvSearchPage(initialScope: SearchScope = SearchScope.ALL) {
    val context = LocalContext.current
    val navigator = LocalNavigator.currentOrThrow
    val items = rememberTvItems()
    val viewModel = metroViewModel<MediaSearchViewModel>()
    val state by viewModel.state.collectAsStateWithLifecycle()
    val history by viewModel.history.collectAsStateWithLifecycle()
    val popular by viewModel.popular.collectAsStateWithLifecycle()
    val prefs = context.appGraph.mediaPreferences
    val hidden by prefs.hiddenModes.collectAsState()
    val scopes = SearchScopes.available(hidden)
    var chosen by rememberSaveable {
        val from = SearchScopes.mode(initialScope)
        mutableStateOf(SearchScopes.initial(from, prefs.searchScope.get(), prefs.hiddenModes.get()))
    }
    val scope = chosen.takeIf { it in scopes } ?: SearchScope.ALL
    LaunchedEffect(scope) { prefs.searchScope.set(scope) }
    val shown = SearchScopes.sections(scope, hidden)
    viewModel.includeMovies = SearchSection.MOVIES in shown
    var query by rememberSaveable { mutableStateOf(state.query) }
    val latestQuery by rememberUpdatedState(state.query.takeIf { state.searched })
    DisposableEffect(viewModel) { onDispose { latestQuery?.let(viewModel::record) } }
    val search: (String) -> Unit = {
        query = it
        viewModel.setQuery(it)
    }
    val searching = query.isNotBlank()
    val popularSections = SearchScopes.popular(scope, hidden)
    LaunchedEffect(popularSections) { viewModel.loadPopular(popularSections) }
    val popularTitles = popularSections.associateWith { popularLabel(it) }
    val rows = buildList {
        if (!searching) {
            popularSections.forEach { section ->
                val title = popularTitles.getValue(section)
                val key = "popular:${section.name}"
                if (section == SearchSection.ANIME) {
                    when (val anime = popular.anime) {
                        null, Loadable.Loading -> add(TvRowData(key, title, emptyList(), loading = true))
                        is Loadable.Ready -> add(TvRowData(key, title, anime.value.map { items.catalog(it) }))
                        is Loadable.Failed -> Unit
                    }
                } else {
                    when (val row = popular.rows[section]) {
                        null, Loadable.Loading -> add(TvRowData(key, title, emptyList(), loading = true))
                        is Loadable.Ready -> add(TvRowData(key, title, row.value.items.map { items.stremio(it) }))
                        is Loadable.Failed -> Unit
                    }
                }
            }
            return@buildList
        }
        val library = state.library.filter { it.section in shown }.mapNotNull { hit ->
            val media = hit.media ?: return@mapNotNull hit.manga?.let(items::manga)
            TvItem(
                key = "lib:${media.id}",
                title = media.title,
                image = media.thumbnailUrl,
                backdrop = media.backgroundUrl,
                meta = hit.section.label(),
                onClick = {
                    navigator.push(MediaDetailScreen(media.sourceId, media.url, media.title, media.thumbnailUrl))
                },
            )
        }
        if (library.isNotEmpty()) add(TvRowData("library", SearchSection.LIBRARY.label(), library))
        if (SearchSection.MOVIES in shown) {
            if (state.stremio == null) {
                val label = stringResource(MR.strings.media_mode_movies_tv)
                add(TvRowData("stremio-loading", label, emptyList(), loading = true))
            } else {
                state.stremioByType.filter { it.first in shown }.forEach { (section, results) ->
                    add(TvRowData("type:${section.name}", section.label(), results.map { items.stremio(it) }))
                }
            }
        }
        if (SearchSection.ANIME in shown) {
            // AniList's matches: they open the AniList-backed title page, which finds a source to play.
            val catalog = state.catalog
            add(
                TvRowData(
                    "catalog",
                    SearchSection.ANIME.label(),
                    catalog.orEmpty().map { items.catalog(it) },
                    loading = catalog == null,
                ),
            )
            state.results.forEach { result ->
                add(
                    TvRowData(
                        key = "source:${result.sourceId}",
                        title = result.name,
                        items = result.items.map { items.source(result.sourceId, it) },
                        loading = result.loading,
                    ),
                )
            }
        }
    }
    TvBrowse(
        hero = emptyList(),
        rows = rows,
        requestFocus = false,
        header = {
            Column {
                TvSearchField(
                    query = query,
                    onQuery = search,
                    onSubmit = viewModel::record,
                )
                if (scopes.size > 2) TvScopeChips(scopes, scope) { chosen = it }
                if (!searching && history.isNotEmpty()) {
                    TvRecentSearches(history, onPick = search, onClear = viewModel::clearHistory)
                }
            }
        },
    )
}

/** Everything first, then the sections; Down from the field lands on the chosen one, Left reaches Everything. */
@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
private fun TvScopeChips(scopes: List<SearchScope>, selected: SearchScope, onSelect: (SearchScope) -> Unit) {
    val selectedRequester = remember { FocusRequester() }
    LazyRow(
        modifier = Modifier.padding(bottom = 16.dp).focusRestorer(selectedRequester),
        contentPadding = PaddingValues(start = LocalTvContentStart.current, end = TvDimens.SafeHorizontal),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        items(scopes, key = { it.name }) { scope ->
            FilterChip(
                selected = scope == selected,
                onClick = { onSelect(scope) },
                modifier = if (scope == selected) Modifier.focusRequester(selectedRequester) else Modifier,
                colors = FilterChipDefaults.colors(
                    selectedContainerColor = MaterialTheme.colorScheme.primary.copy(alpha = 0.35f),
                    selectedContentColor = MaterialTheme.colorScheme.onSurface,
                    focusedContainerColor = MaterialTheme.colorScheme.onSurface,
                    focusedContentColor = MaterialTheme.colorScheme.inverseOnSurface,
                    focusedSelectedContainerColor = MaterialTheme.colorScheme.onSurface,
                    focusedSelectedContentColor = MaterialTheme.colorScheme.inverseOnSurface,
                ),
            ) {
                Text(scope.label(), style = MaterialTheme.typography.labelLarge)
            }
        }
    }
}

/** The recent searches as chips: OK searches one again; the last chip clears them. */
@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
private fun TvRecentSearches(history: List<String>, onPick: (String) -> Unit, onClear: () -> Unit) {
    Column(Modifier.padding(start = LocalTvContentStart.current, end = TvDimens.SafeHorizontal, bottom = 16.dp)) {
        Text(
            stringResource(MR.strings.search_recent),
            style = MaterialTheme.typography.titleMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(bottom = 8.dp),
        )
        LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            items(history, key = { it }) { text ->
                FilterChip(
                    selected = false,
                    onClick = { onPick(text) },
                    leadingIcon = { Icon(MaterialSymbols.Rounded.History, null, Modifier.size(18.dp)) },
                    colors = FilterChipDefaults.colors(
                        focusedContainerColor = MaterialTheme.colorScheme.onSurface,
                        focusedContentColor = MaterialTheme.colorScheme.inverseOnSurface,
                    ),
                ) {
                    Text(text, style = MaterialTheme.typography.labelLarge, maxLines = 1)
                }
            }
            item(key = "clear") {
                FilterChip(
                    selected = false,
                    onClick = onClear,
                    colors = FilterChipDefaults.colors(
                        focusedContainerColor = MaterialTheme.colorScheme.onSurface,
                        focusedContentColor = MaterialTheme.colorScheme.inverseOnSurface,
                    ),
                ) {
                    Text(stringResource(MR.strings.search_clear_recent), style = MaterialTheme.typography.labelLarge)
                }
            }
        }
    }
}

@Composable
private fun TvSearchField(query: String, onQuery: (String) -> Unit, onSubmit: (String) -> Unit) {
    val keyboard = LocalSoftwareKeyboardController.current
    val focusManager = LocalFocusManager.current
    val interaction = remember { MutableInteractionSource() }
    val focused by interaction.collectIsFocusedAsState()
    val requester = remember { FocusRequester() }
    var pressed by remember { mutableStateOf(false) }
    // Only when Search opens: back from a title, focus returns to the card instead (TvBrowse).
    var opened by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (opened) return@LaunchedEffect
        opened = true
        withFrameNanos {}
        runCatching { requester.requestFocus() }
    }
    val colors = MaterialTheme.colorScheme
    BasicTextField(
        value = query,
        onValueChange = onQuery,
        singleLine = true,
        interactionSource = interaction,
        textStyle = MaterialTheme.typography.titleLarge.copy(color = colors.onSurface),
        cursorBrush = SolidColor(colors.primary),
        // The keyboard waits for OK, so D-pad focus can pass the field without covering the screen.
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search, showKeyboardOnFocus = false),
        keyboardActions = KeyboardActions(
            onSearch = {
                onSubmit(query)
                keyboard?.hide()
                focusManager.moveFocus(FocusDirection.Down)
            },
        ),
        modifier = Modifier
            .padding(start = LocalTvContentStart.current, end = TvDimens.SafeHorizontal, bottom = 12.dp)
            .fillMaxWidth()
            .focusRequester(requester)
            .onPreviewKeyEvent { event ->
                // The text field keeps Down for its cursor: on the remote it goes on to the chips and rows.
                if (event.key == Key.DirectionDown) {
                    if (event.type == KeyEventType.KeyDown) {
                        keyboard?.hide()
                        focusManager.moveFocus(FocusDirection.Down)
                    }
                    return@onPreviewKeyEvent true
                }
                val ok = event.key == Key.DirectionCenter || event.key == Key.Enter || event.key == Key.NumPadEnter
                // Only an OK pressed here: the one that picked Search in the menu lands its key-up on the field.
                if (ok && event.type == KeyEventType.KeyDown) pressed = true
                if (ok && event.type == KeyEventType.KeyUp && pressed) {
                    pressed = false
                    keyboard?.show()
                }
                false
            },
        decorationBox = { field ->
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .background(
                        if (focused) colors.surfaceVariant else colors.surfaceVariant.copy(alpha = 0.6f),
                        RoundedCornerShape(28.dp),
                    )
                    .border(
                        width = 2.dp,
                        color = if (focused) colors.onSurface else colors.surfaceVariant,
                        shape = RoundedCornerShape(28.dp),
                    )
                    .padding(horizontal = 22.dp, vertical = 14.dp),
            ) {
                Icon(
                    MaterialSymbols.Rounded.Search,
                    contentDescription = null,
                    tint = colors.onSurfaceVariant,
                    modifier = Modifier.size(26.dp),
                )
                Spacer(Modifier.width(14.dp))
                Box {
                    if (query.isEmpty()) {
                        Text(
                            stringResource(MR.strings.tvui_search_hint),
                            style = MaterialTheme.typography.titleLarge,
                            color = colors.onSurfaceVariant,
                        )
                    }
                    field()
                }
            }
        },
    )
}
