package mihon.feature.media.ui.library

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.ZeroCornerSize
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.zacsweers.metrox.viewmodel.metroViewModel
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.components.tabRootScrollBehavior
import eu.kanade.tachiyomi.ui.home.HomeScreen
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.account.LibraryFriendsRow
import mihon.feature.media.jellyfin.ui.AddServerSheet
import mihon.feature.media.seasons.SeasonBadge
import mihon.feature.media.tracking.ui.TrackBadgeDot
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.MediaPosterCell
import mihon.feature.media.ui.MediaStill
import mihon.feature.media.ui.TvFilter
import mihon.feature.media.ui.detail.MediaDetailScreen
import mihon.feature.media.ui.extensions.MediaExtensionsScreen
import mihon.feature.media.ui.mediaErrorMessage
import mihon.feature.media.update.MediaUpdateJob
import mihon.feature.titles.displayTitle
import mihon.feature.titles.rememberTitleAliasState
import mihon.feature.titles.titleKind
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.automirroredrounded.Label
import mihon.icons.materialsymbols.rounded.BookmarkRemove
import mihon.icons.materialsymbols.rounded.DoneAll
import mihon.icons.materialsymbols.rounded.Explore
import mihon.icons.materialsymbols.rounded.Movie
import mihon.icons.materialsymbols.rounded.RemoveDone
import mihon.icons.materialsymbols.rounded.SelectAll
import mihon.icons.materialsymbols.rounded.SmartDisplay
import mihon.icons.materialsymbols.rounded.Storage
import mihon.icons.materialsymbols.rounded.Tune
import mihon.icons.materialsymbols.roundedfilled.CheckCircle
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.SegmentedPicker
import tachiyomi.presentation.core.components.material.PullRefresh
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import tachiyomi.presentation.core.screens.EmptyScreenAction
import tachiyomi.presentation.core.screens.LoadingScreen
import tachiyomi.presentation.core.theme.GroupedSectionHeader
import tachiyomi.presentation.core.util.collectAsState

/** The Library tab in Anime or Movies & TV mode. */
@Composable
fun MediaLibraryScreen(mode: MediaMode) {
    val navigator = LocalNavigator.currentOrThrow
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val graph = context.appGraph
    val prefs = graph.mediaPreferences
    val viewModel = metroViewModel<MediaLibraryViewModel>()
    val state by viewModel.state.collectAsStateWithLifecycle()
    val tvFilter by prefs.tvFilter.collectAsState()
    val tabPreference = remember(mode) { prefs.libraryTab(mode) }
    val selectedTab by tabPreference.collectAsState()
    val snackbar = remember { SnackbarHostState() }
    var selection by remember { mutableStateOf(emptySet<Long>()) }
    var categorySheet by remember { mutableStateOf(false) }
    var displaySheet by remember { mutableStateOf(false) }
    val sort by prefs.librarySort.collectAsState()
    val descending by prefs.librarySortDescending.collectAsState()
    val showCounts by prefs.libraryShowCounts.collectAsState()
    val showContinue by prefs.libraryShowContinue.collectAsState()
    val groupSeasons by prefs.libraryGroupSeasons.collectAsState()
    val launcher = graph.mediaPlaybackLauncher
    val servers = rememberLibraryServers()
    val serverIds = remember(servers) { servers.map { it.sourceId }.toSet() }
    val serversById = remember(servers) { servers.associateBy { it.sourceId } }
    val sourcePreference = remember(mode) { prefs.librarySource(mode) }
    val sourceRaw by sourcePreference.collectAsState()
    val sourceFilter = remember(sourceRaw, serverIds) { LibraryServers.parse(sourceRaw, serverIds) }
    var addingServer by rememberSaveable { mutableStateOf(false) }
    // A server chip shows that server's own library, not only the titles saved from it.
    val shownServer = (sourceFilter as? SourceFilter.Server)?.let { serversById[it.sourceId] }
    val serverLibrary = shownServer?.let { server ->
        key(server.sourceId) { rememberServerLibrary(server, mode, tvFilter) }
    }
    val savedOnServer = remember(state.entries, shownServer) {
        shownServer?.let { ServerLibrary.saved(state.entries, it.sourceId) }.orEmpty()
    }
    val refreshing by remember { MediaUpdateJob.isRunning(context) }.collectAsState(initial = false)

    LifecycleResumeEffect(Unit) {
        viewModel.refresh()
        onPauseOrDispose {}
    }

    val entries = remember(state.entries, mode, tvFilter, sourceFilter, serverIds) {
        LibraryServers.filter(
            state.entries.filter { MediaLibraryGrouping.matches(it.media, mode, tvFilter) },
            sourceFilter,
            serverIds,
        )
    }
    val allLabel = stringResource(MR.strings.all)
    val titles by rememberTitleAliasState()
    val tabs = remember(entries, state.categories, state.statusCategories, sort, descending, titles) {
        MediaLibraryGrouping.tabs(entries, state.categories, state.statusCategories, allLabel, sort, descending) {
            titles.display(it.title, it.titleKind)
        }
    }
    // Titles that left the library drop out of the selection.
    val selectedEntries = remember(entries, selection) { entries.filter { it.media.id in selection } }
    LaunchedEffect(selection.isEmpty()) { HomeScreen.showBottomNav(selection.isEmpty()) }
    DisposableEffect(Unit) {
        onDispose { scope.launch { HomeScreen.showBottomNav(true) } }
    }
    BackHandler(enabled = selection.isNotEmpty()) { selection = emptySet() }
    val toggle: (MediaLibraryEntry) -> Unit = { entry ->
        selection = if (entry.media.id in selection) selection - entry.media.id else selection + entry.media.id
    }
    val continueWatching = remember(state.ungrouped, mode, tvFilter) {
        MediaLibraryGrouping.continueWatching(
            state.ungrouped.filter { MediaLibraryGrouping.matches(it.media, mode, tvFilter) },
        )
    }
    val current = tabs.getOrNull(selectedTab.coerceIn(0, (tabs.size - 1).coerceAtLeast(0)))

    val play: (MediaLibraryEntry) -> Unit = { entry ->
        scope.launch {
            try {
                launcher.pressPlay(context, entry.media, entry.resume?.id)
            } catch (e: Exception) {
                snackbar.showSnackbar(mediaErrorMessage(context, e))
            }
        }
    }
    val open: (MediaLibraryEntry) -> Unit = {
        navigator.push(MediaDetailScreen(it.media.sourceId, it.media.url, it.media.title))
    }

    Scaffold(
        topBarScrollBehavior = tabRootScrollBehavior(),
        topBar = { scrollBehavior ->
            AppBar(
                title = stringResource(MR.strings.label_library),
                largeTitle = true,
                scrollBehavior = scrollBehavior,
                actions = {
                    IconButton(onClick = { displaySheet = true }) {
                        Icon(MaterialSymbols.Rounded.Tune, stringResource(MR.strings.action_display))
                    }
                },
                actionModeCounter = selectedEntries.size,
                onCancelActionMode = { selection = emptySet() },
                actionModeActions = {
                    IconButton(onClick = { selection = selection + current?.entries.orEmpty().map { it.media.id } }) {
                        Icon(MaterialSymbols.Rounded.SelectAll, stringResource(MR.strings.action_select_all))
                    }
                },
            )
        },
        bottomBar = {
            MediaSelectionBar(
                visible = selectedEntries.isNotEmpty(),
                onCategories = { categorySheet = true },
                onWatched = {
                    viewModel.markWatched(selection, true)
                    selection = emptySet()
                },
                onUnwatched = {
                    viewModel.markWatched(selection, false)
                    selection = emptySet()
                },
                onRemove = {
                    viewModel.removeFromLibrary(selection)
                    selection = emptySet()
                },
            )
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        when {
            state.loading -> LoadingScreen(Modifier.padding(padding))
            state.entries.none { it.media.kind in mode.kinds } && servers.isEmpty() ->
                MediaLibraryEmpty(mode, Modifier.padding(padding)) {
                    navigator.push(MediaExtensionsScreen())
                }
            else -> PullRefresh(
                refreshing = refreshing,
                enabled = true,
                onRefresh = { MediaUpdateJob.startNow(context) },
                indicatorPadding = PaddingValues(top = padding.calculateTopPadding()),
            ) {
                LazyVerticalGrid(
                    columns = GridCells.Adaptive(112.dp),
                    contentPadding = PaddingValues(
                        start = 12.dp,
                        end = 12.dp,
                        top = padding.calculateTopPadding(),
                        bottom = padding.calculateBottomPadding() + 16.dp,
                    ),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    if (mode == MediaMode.MOVIES_TV) {
                        item(span = { GridItemSpan(maxLineSpan) }, key = "filter") {
                            SegmentedPicker(
                                options = listOf(
                                    stringResource(MR.strings.all),
                                    stringResource(MR.strings.media_filter_shows),
                                    stringResource(MR.strings.media_filter_movies),
                                ),
                                selectedIndex = tvFilter.ordinal,
                                onSelect = { prefs.tvFilter.set(TvFilter.entries[it]) },
                                modifier = Modifier.padding(horizontal = 4.dp, vertical = 6.dp),
                            )
                        }
                    }
                    if (servers.isNotEmpty() && selection.isEmpty()) {
                        item(span = { GridItemSpan(maxLineSpan) }, key = "servers") {
                            YourServersRow(
                                servers = servers,
                                onOpen = { navigator.openServer(it) },
                                onAdd = { addingServer = true },
                            )
                        }
                    }
                    if (selection.isEmpty()) {
                        item(span = { GridItemSpan(maxLineSpan) }, key = "friends") { LibraryFriendsRow() }
                    }
                    if (showContinue && continueWatching.isNotEmpty() && selection.isEmpty()) {
                        item(span = { GridItemSpan(maxLineSpan) }, key = "continue") {
                            ContinueWatchingRow(continueWatching, onPlay = play, onOpen = open)
                        }
                    }
                    if (servers.isNotEmpty()) {
                        item(span = { GridItemSpan(maxLineSpan) }, key = "sources") {
                            SourceFilterCapsules(
                                servers = servers,
                                selected = sourceFilter,
                                onSelect = { sourcePreference.set(LibraryServers.format(it)) },
                            )
                        }
                    }
                    if (shownServer != null && serverLibrary != null) {
                        serverTitleItems(shownServer, serverLibrary, savedOnServer) { navigator.push(it) }
                        return@LazyVerticalGrid
                    }
                    item(span = { GridItemSpan(maxLineSpan) }, key = "tabs") {
                        CategoryCapsules(
                            tabs = tabs,
                            showCounts = showCounts,
                            selected = tabs.indexOf(current),
                            onSelect = { tabPreference.set(it) },
                        )
                    }
                    val items = current?.entries.orEmpty()
                    if (items.isEmpty()) {
                        item(span = { GridItemSpan(maxLineSpan) }, key = "emptyTab") {
                            Text(
                                text = stringResource(MR.strings.media_category_empty),
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.padding(horizontal = 8.dp, vertical = 32.dp),
                            )
                        }
                    }
                    items(items, key = { "m" + it.media.id }) { entry ->
                        val badgeDescription =
                            stringResource(MR.strings.media_new_episodes_badge, entry.newEpisodes)
                        MediaPosterCell(
                            title = displayTitle(entry.media.title, entry.media.titleKind),
                            cover = entry.media.thumbnailUrl,
                            progress = entry.progress,
                            badge = entry.newEpisodes,
                            badgeDescription = badgeDescription,
                            subtitle = entry.seasonBadge?.let { seasonBadgeText(it) },
                            onClick = { if (selection.isEmpty()) open(entry) else toggle(entry) },
                            onLongClick = { toggle(entry) },
                            overlay = {
                                serversById[entry.media.sourceId]?.let { SourceBadge(it) }
                                TrackBadgeDot(entry.trackBadge)
                                if (entry.media.id in selection) SelectedOverlay()
                            },
                        )
                    }
                }
            }
        }
    }

    if (categorySheet && selectedEntries.isNotEmpty()) {
        MediaCategorySheet(
            entries = selectedEntries,
            categories = state.categories,
            onDismissRequest = {
                categorySheet = false
                selection = emptySet()
            },
            onApply = { checked, unchecked ->
                viewModel.setCategories(selectedEntries.map { it.media.id }, checked, unchecked)
            },
            onAddCategory = viewModel::addCategory,
            onEditCategories = { navigator.push(MediaCategoriesScreen()) },
        )
    }
    if (addingServer) AddServerSheet(onDismissRequest = { addingServer = false })
    if (displaySheet) {
        MediaLibraryDisplaySheet(
            sort = sort,
            descending = descending,
            showCounts = showCounts,
            showContinue = showContinue,
            groupSeasons = groupSeasons.takeIf { mode == MediaMode.ANIME },
            onSort = { prefs.librarySort.set(it) },
            onDescending = { prefs.librarySortDescending.set(it) },
            onShowCounts = { prefs.libraryShowCounts.set(it) },
            onShowContinue = { prefs.libraryShowContinue.set(it) },
            onGroupSeasons = { prefs.libraryGroupSeasons.set(it) },
            onEditCategories = { navigator.push(MediaCategoriesScreen()) },
            onDismissRequest = { displaySheet = false },
        )
    }
}

/** A franchise card's line: "Continue S2 · E5", "Start S2", "S2 · Watched". */
@Composable
private fun seasonBadgeText(badge: SeasonBadge): String = when (badge.kind) {
    SeasonBadge.Kind.CONTINUE -> stringResource(MR.strings.media_season_badge_continue, badge.label, badge.nextEpisode)
    SeasonBadge.Kind.START -> stringResource(MR.strings.media_season_badge_start, badge.label)
    SeasonBadge.Kind.WATCHED -> stringResource(MR.strings.media_season_badge_watched, badge.label)
}

/** A selected poster: a light wash and a check in the corner. */
@Composable
private fun BoxScope.SelectedOverlay() {
    Box(Modifier.matchParentSize().background(MaterialTheme.colorScheme.primary.copy(alpha = 0.28f)))
    Icon(
        MaterialSymbols.RoundedFilled.CheckCircle,
        null,
        tint = MaterialTheme.colorScheme.primary,
        modifier = Modifier
            .align(Alignment.TopStart)
            .padding(6.dp)
            .size(24.dp)
            .clip(CircleShape)
            .background(Color.White),
    )
}

/** The selection's actions above the navigation bar: categories, watched, unwatched, remove. */
@Composable
private fun MediaSelectionBar(
    visible: Boolean,
    onCategories: () -> Unit,
    onWatched: () -> Unit,
    onUnwatched: () -> Unit,
    onRemove: () -> Unit,
) {
    AnimatedVisibility(visible = visible, enter = expandVertically(), exit = shrinkVertically()) {
        Surface(
            shape = MaterialTheme.shapes.large.copy(bottomEnd = ZeroCornerSize, bottomStart = ZeroCornerSize),
            color = MaterialTheme.colorScheme.surfaceContainerHigh,
        ) {
            Row(Modifier.navigationBarsPadding().padding(horizontal = 8.dp, vertical = 10.dp)) {
                SelectionAction(
                    MaterialSymbols.AutoMirroredRounded.Label,
                    stringResource(MR.strings.categories),
                    onCategories,
                )
                SelectionAction(MaterialSymbols.Rounded.DoneAll, stringResource(MR.strings.media_watched), onWatched)
                SelectionAction(
                    MaterialSymbols.Rounded.RemoveDone,
                    stringResource(MR.strings.media_mark_unwatched),
                    onUnwatched,
                )
                SelectionAction(
                    MaterialSymbols.Rounded.BookmarkRemove,
                    stringResource(MR.strings.action_remove),
                    onRemove,
                )
            }
        }
    }
}

@Composable
private fun RowScope.SelectionAction(icon: ImageVector, label: String, onClick: () -> Unit) {
    Column(
        modifier = Modifier
            .weight(1f)
            .clip(MaterialTheme.shapes.medium)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(icon, null, modifier = Modifier.size(22.dp))
        Text(
            label,
            style = MaterialTheme.typography.labelSmall,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 4.dp),
        )
    }
}

@Composable
private fun CategoryCapsules(tabs: List<MediaLibraryTab>, showCounts: Boolean, selected: Int, onSelect: (Int) -> Unit) {
    val haptic = LocalHapticFeedback.current
    LazyRow(
        contentPadding = PaddingValues(horizontal = 4.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        items(tabs.size) { index ->
            val tab = tabs[index]
            val isSelected = index == selected
            Text(
                text = if (showCounts) "${tab.category.name}  ${tab.entries.size}" else tab.category.name,
                style = MaterialTheme.typography.labelLarge,
                color = if (isSelected) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.onSurface,
                maxLines = 1,
                modifier = Modifier
                    .clip(CircleShape)
                    .background(MaterialTheme.colorScheme.run { if (isSelected) primary else surfaceContainerHighest })
                    .clickable(role = Role.Tab) {
                        haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
                        onSelect(index)
                    }
                    .semantics { this.selected = isSelected }
                    .padding(horizontal = 14.dp, vertical = 7.dp),
            )
        }
    }
}

@Composable
private fun MediaLibraryEmpty(mode: MediaMode, modifier: Modifier, onOpenExtensions: () -> Unit) {
    val scope = rememberCoroutineScope()
    if (mode == MediaMode.MOVIES_TV) {
        EmptyScreen(
            message = stringResource(MR.strings.media_library_empty_tv),
            description = stringResource(MR.strings.media_library_empty_tv_description),
            icon = MaterialSymbols.Rounded.Movie,
            modifier = modifier,
        )
        return
    }
    EmptyScreen(
        message = stringResource(MR.strings.media_library_empty_anime),
        description = stringResource(MR.strings.media_library_empty_anime_description),
        icon = MaterialSymbols.Rounded.SmartDisplay,
        modifier = modifier,
        actions = listOf(
            EmptyScreenAction(MR.strings.media_action_browse_sources, MaterialSymbols.Rounded.Explore) {
                scope.launch { HomeScreen.openTab(HomeScreen.Tab.Browse()) }
            },
            EmptyScreenAction(MR.strings.media_action_get_sources, MaterialSymbols.Rounded.Storage, onOpenExtensions),
        ),
    )
}
