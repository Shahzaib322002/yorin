package mihon.feature.tv

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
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
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import dev.zacsweers.metrox.viewmodel.metroViewModel
import kotlinx.coroutines.delay
import mihon.app.di.appGraph
import mihon.feature.media.stremio.StremioMetaPreview
import mihon.feature.media.stremio.StremioSearchSection
import mihon.feature.media.stremio.ui.typeLabel
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.search.MediaSearchRanking
import mihon.feature.media.ui.search.MediaSearchViewModel
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Search
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.collectAsState

/**
 * Search on TV: one field (the system keyboard, with its voice input, opens on OK) over rows of results from the
 * anime sources and the Movies & TV add-ons.
 */
@Composable
fun TvSearchPage() {
    val context = LocalContext.current
    val items = rememberTvItems()
    val viewModel = metroViewModel<MediaSearchViewModel>()
    val state by viewModel.state.collectAsStateWithLifecycle()
    val hidden by context.appGraph.mediaPreferences.hiddenModes.collectAsState()
    val animeOn = MediaMode.ANIME.name !in hidden
    val moviesOn = MediaMode.MOVIES_TV.name !in hidden
    var query by rememberSaveable { mutableStateOf(state.query) }
    var stremio by remember { mutableStateOf<List<Pair<StremioSearchSection, List<StremioMetaPreview>>>?>(null) }
    LaunchedEffect(query, moviesOn) {
        val text = query.trim()
        stremio = null
        if (text.isEmpty() || !moviesOn) return@LaunchedEffect
        delay(MediaSearchRanking.SEARCH_DEBOUNCE_MS)
        stremio = context.appGraph.stremioProvider.search(text)
    }
    val searching = query.isNotBlank()
    val rows = buildList {
        if (!searching) return@buildList
        if (animeOn) {
            // AniList's matches first: they open the AniList-backed title page, which finds a source to play.
            val catalog = state.catalog
            add(
                TvRowData(
                    "catalog",
                    stringResource(MR.strings.media_mode_anime),
                    catalog.orEmpty().map { items.catalog(it) },
                    loading = catalog == null,
                ),
            )
        }
        if (moviesOn) {
            val sections = stremio
            if (sections == null) {
                add(
                    TvRowData(
                        "stremio-loading",
                        stringResource(MR.strings.media_mode_movies_tv),
                        emptyList(),
                        loading = true,
                    ),
                )
            } else {
                sections.forEach { (section, results) ->
                    add(
                        TvRowData(
                            key = "stremio:${section.addon.key}:${section.catalog.key}",
                            title = "${typeLabel(section.catalog.type)} · ${section.addon.name}",
                            items = results.map { items.stremio(it) },
                        ),
                    )
                }
            }
        }
        if (animeOn) {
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
            TvSearchField(
                query = query,
                onQuery = {
                    query = it
                    if (animeOn) viewModel.setQuery(it)
                },
            )
        },
    )
}

@Composable
private fun TvSearchField(query: String, onQuery: (String) -> Unit) {
    val keyboard = LocalSoftwareKeyboardController.current
    val focusManager = LocalFocusManager.current
    val interaction = remember { MutableInteractionSource() }
    val focused by interaction.collectIsFocusedAsState()
    val requester = remember { FocusRequester() }
    LaunchedEffect(Unit) {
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
                keyboard?.hide()
                focusManager.moveFocus(FocusDirection.Down)
            },
        ),
        modifier = Modifier
            .padding(start = LocalTvContentStart.current, end = TvDimens.SafeHorizontal, bottom = 12.dp)
            .fillMaxWidth()
            .focusRequester(requester)
            .onPreviewKeyEvent { event ->
                val ok = event.key == Key.DirectionCenter || event.key == Key.Enter || event.key == Key.NumPadEnter
                if (ok && event.type == KeyEventType.KeyUp) keyboard?.show()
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
