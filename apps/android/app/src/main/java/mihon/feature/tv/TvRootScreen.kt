package mihon.feature.tv

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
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
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.unit.dp
import androidx.tv.material3.DrawerValue
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.ModalNavigationDrawer
import androidx.tv.material3.NavigationDrawerItem
import androidx.tv.material3.NavigationDrawerItemDefaults
import androidx.tv.material3.Text
import androidx.tv.material3.rememberDrawerState
import cafe.adriel.voyager.navigator.CurrentScreen
import cafe.adriel.voyager.navigator.Navigator
import dev.icerock.moko.resources.StringResource
import eu.kanade.presentation.util.Screen
import eu.kanade.tachiyomi.ui.setting.SettingsScreen
import kotlinx.coroutines.delay
import mihon.app.di.appGraph
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.extensions.MediaExtensionsScreen
import mihon.feature.media.ui.search.SearchScope
import mihon.feature.media.ui.search.SearchScopes
import mihon.feature.transfer.TransferFirstRunPrompt
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Book
import mihon.icons.materialsymbols.rounded.Explore
import mihon.icons.materialsymbols.rounded.Hub
import mihon.icons.materialsymbols.rounded.Movie
import mihon.icons.materialsymbols.rounded.Search
import mihon.icons.materialsymbols.rounded.Settings
import mihon.icons.materialsymbols.rounded.SmartDisplay
import mihon.icons.materialsymbols.rounded.VideoLibrary
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.collectAsState

/** The app on a TV: a side menu that collapses to icons beside full-screen pages made for the remote. */
object TvRootScreen : Screen() {

    @Composable
    override fun Content() {
        TvTheme {
            TvShell()
            TransferFirstRunPrompt()
        }
    }
}

private enum class TvSection(
    val label: StringResource,
    val icon: ImageVector,
    val mode: MediaMode? = null,
    val accent: Color? = null,
) {
    HOME(MR.strings.tvui_home, MaterialSymbols.Rounded.Explore),
    SEARCH(MR.strings.action_search, MaterialSymbols.Rounded.Search),
    LIBRARY(MR.strings.label_library, MaterialSymbols.Rounded.VideoLibrary),
    ANIME(MR.strings.media_mode_anime, MaterialSymbols.Rounded.SmartDisplay, MediaMode.ANIME, TvAccents.Anime),
    MOVIES(MR.strings.media_mode_movies_tv, MaterialSymbols.Rounded.Movie, MediaMode.MOVIES_TV, TvAccents.Shows),
    MANGA(MR.strings.media_mode_manga, MaterialSymbols.Rounded.Book, MediaMode.MANGA),
    SOURCES(MR.strings.pref_media_sources, MaterialSymbols.Rounded.Hub),
    SETTINGS(MR.strings.label_settings, MaterialSymbols.Rounded.Settings),
}

/** The collapsed menu: its start padding, one icon item and its end padding. */
private val MenuWidth = 20.dp + NavigationDrawerItemDefaults.CollapsedDrawerItemWidth + 12.dp

@Composable
private fun TvShell() {
    val context = LocalContext.current
    var section by rememberSaveable { mutableStateOf(TvSection.HOME) }
    var reselected by remember { mutableIntStateOf(0) }
    // Search opened from Anime, Movies & TV or Manga starts in that section's scope.
    var searchScope by rememberSaveable { mutableStateOf(SearchScope.ALL) }
    val hidden by context.appGraph.mediaPreferences.hiddenModes.collectAsState()
    val sections = TvSection.entries.filter { it.mode == null || it.mode.name !in hidden }
    val drawerState = rememberDrawerState(DrawerValue.Closed)
    val requesters = remember { TvSection.entries.associateWith { FocusRequester() } }
    val content = remember { FocusRequester() }
    val focusManager = LocalFocusManager.current
    var menuFocused by remember { mutableStateOf(false) }

    val toMenu: () -> Unit = { runCatching { requesters.getValue(section).requestFocus() } }

    // Back walks out: from a page to the menu, from the menu to Home, and from Home's menu out of the app.
    BackHandler(enabled = !menuFocused) { toMenu() }
    BackHandler(enabled = menuFocused && section != TvSection.HOME) { section = TvSection.HOME }

    LaunchedEffect(section, reselected) {
        if (reselected == 0 && section == TvSection.HOME) return@LaunchedEffect
        withFrameNanos {}
        runCatching { content.requestFocus() }
    }

    ModalNavigationDrawer(
        modifier = Modifier.tvKeepFocus(content, requesters.getValue(section)),
        drawerState = drawerState,
        scrimBrush = Brush.horizontalGradient(listOf(Color.Black.copy(alpha = 0.9f), Color.Black.copy(alpha = 0.3f))),
        drawerContent = { value ->
            Column(
                modifier = Modifier
                    .fillMaxHeight()
                    .then(
                        if (value == DrawerValue.Open) {
                            Modifier.background(
                                Brush.horizontalGradient(
                                    0f to MaterialTheme.colorScheme.surface.copy(alpha = 0.96f),
                                    0.75f to MaterialTheme.colorScheme.surface.copy(alpha = 0.8f),
                                    1f to Color.Transparent,
                                ),
                            )
                        } else {
                            // Rows scroll under the collapsed rail: a dark edge keeps its icons off the posters.
                            Modifier.background(
                                Brush.horizontalGradient(
                                    0f to TvBackground.copy(alpha = 0.92f),
                                    0.7f to TvBackground.copy(alpha = 0.75f),
                                    1f to Color.Transparent,
                                ),
                            )
                        },
                    )
                    .padding(start = 20.dp, end = 12.dp, top = TvDimens.SafeVertical, bottom = TvDimens.SafeVertical)
                    .onFocusChanged { menuFocused = it.hasFocus }
                    // Right from the menu goes back into the page, to where the user was. The drawer's own focus
                    // search finds nothing there (the open drawer covers the page).
                    .onPreviewKeyEvent { event ->
                        if (event.key != Key.DirectionRight) return@onPreviewKeyEvent false
                        if (event.type == KeyEventType.KeyDown) runCatching { content.requestFocus() }
                        true
                    }
                    .focusRestorer(requesters.getValue(section))
                    .selectableGroup(),
                verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
            ) {
                sections.forEach { item ->
                    NavigationDrawerItem(
                        selected = section == item,
                        onClick = {
                            if (item == TvSection.SEARCH && section != item) {
                                searchScope = section.mode?.let(SearchScopes::default) ?: SearchScope.ALL
                            }
                            if (section == item) reselected++ else section = item
                        },
                        leadingContent = { Icon(item.icon, contentDescription = null) },
                        modifier = Modifier.focusRequester(requesters.getValue(item)),
                        colors = NavigationDrawerItemDefaults.colors(
                            inactiveContentColor = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.6f),
                            selectedContainerColor = (item.accent ?: MaterialTheme.colorScheme.primary)
                                .copy(alpha = 0.3f),
                            selectedContentColor = MaterialTheme.colorScheme.onSurface,
                        ),
                    ) {
                        Text(stringResource(item.label), style = MaterialTheme.typography.titleMedium)
                    }
                }
            }
        },
    ) {
        CompositionLocalProvider(LocalTvContentStart provides MenuWidth + 24.dp, LocalTvToMenu provides toMenu) {
            Box(
                Modifier
                    .fillMaxSize()
                    .background(TvBackground)
                    // Left from a page's leftmost item always reaches the menu, even where a page's own layout
                    // has nothing to the left (a scrolled row, a pane of the settings).
                    .onKeyEvent { event ->
                        if (event.key != Key.DirectionLeft || event.type != KeyEventType.KeyDown) {
                            return@onKeyEvent false
                        }
                        // Into the menu always on the current section, not on whichever item is level with the page's.
                        if (!focusManager.moveFocus(FocusDirection.Left) || menuFocused) toMenu()
                        true
                    }
                    .focusRequester(content)
                    .focusRestorer()
                    .focusGroup(),
            ) {
                key(section) {
                    when (section) {
                        TvSection.HOME -> TvHomePage()
                        TvSection.SEARCH -> TvSearchPage(searchScope)
                        TvSection.LIBRARY -> TvLibraryPage()
                        TvSection.ANIME -> TvAnimePage()
                        TvSection.MOVIES -> TvMoviesPage()
                        TvSection.MANGA -> TvMangaPage()
                        TvSection.SOURCES -> TvPhonePage { MediaExtensionsScreen() }
                        TvSection.SETTINGS -> TvPhonePage { SettingsScreen() }
                    }
                }
            }
        }
    }
}

/** A phone screen (settings, sources and add-ons) as on a tablet, right of the menu, with its own back stack. */
@Composable
private fun TvPhonePage(root: () -> Screen) {
    Box(
        Modifier
            .fillMaxSize()
            .padding(
                start = LocalTvContentStart.current - 8.dp,
                end = TvDimens.SafeHorizontal - 16.dp,
                top = TvDimens.SafeVertical - 8.dp,
                bottom = TvDimens.SafeVertical - 8.dp,
            ),
    ) {
        val focus = remember { FocusRequester() }
        Navigator(remember { root() }) { navigator ->
            // A screen opened or closed here starts with nothing focused, and the remote would land in the menu: move
            // into the new screen once it has something to focus. Not on the first screen, which the menu opens.
            var first by remember { mutableStateOf(true) }
            LaunchedEffect(navigator.lastItem.key) {
                if (first) {
                    first = false
                    return@LaunchedEffect
                }
                repeat(20) {
                    withFrameNanos {}
                    if (runCatching { focus.requestFocus() }.getOrDefault(false)) return@LaunchedEffect
                    delay(50)
                }
            }
            Box(
                Modifier
                    .fillMaxSize()
                    .focusRequester(focus)
                    .focusGroup(),
            ) {
                CurrentScreen()
            }
        }
    }
}
