package mihon.feature.media.ui.browse

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import coil3.compose.AsyncImage
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.components.AppBarActions
import eu.kanade.presentation.components.tabRootScrollBehavior
import eu.kanade.tachiyomi.ui.main.MainActivity
import mihon.app.di.appGraph
import mihon.feature.browse.modern.BrowseStyleDialog
import mihon.feature.browse.modern.CustomizeBrowseSheet
import mihon.feature.browse.modern.ModernAnimeContent
import mihon.feature.browse.modern.ModernTvContent
import mihon.feature.browse.modern.StyledBrowse
import mihon.feature.browse.modern.browseAccent
import mihon.feature.browse.modern.browseOptions
import mihon.feature.media.discover.schedule.ScheduleScreen
import mihon.feature.media.discover.ui.DiscoverContent
import mihon.feature.media.runtime.InstalledMediaSource
import mihon.feature.media.servers.ConnectedServersSection
import mihon.feature.media.servers.ServerScope
import mihon.feature.media.servers.rememberServerEntries
import mihon.feature.media.stremio.ui.StremioSourcesList
import mihon.feature.media.stremio.ui.TvDiscoverContent
import mihon.feature.media.ui.MediaChips
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.UnverifiedBadge
import mihon.feature.media.ui.extensions.MediaExtensionsScreen
import mihon.feature.media.ui.extensions.MediaSourceGroups
import mihon.feature.media.ui.extensions.SourcesSection
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.CalendarMonth
import mihon.icons.materialsymbols.rounded.Hub
import mihon.icons.materialsymbols.rounded.SmartDisplay
import mihon.icons.materialsymbols.rounded.Storage
import mihon.icons.materialsymbols.roundedfilled.Extension
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.SegmentedPicker
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import tachiyomi.presentation.core.screens.EmptyScreenAction
import tachiyomi.presentation.core.screens.LoadingScreen
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.util.collectAsState as collectPreferenceAsState

/**
 * The Browse tab in a media mode: a Discover · Sources segment (the last one is remembered). Anime's sources are
 * the installed media sources, Movies & TV's the Stremio add-ons.
 */
@Composable
fun MediaBrowseScreen(mode: MediaMode) {
    val context = LocalContext.current
    LaunchedEffect(Unit) { (context as? MainActivity)?.ready = true }
    StyledBrowse(traditional = { TraditionalMediaBrowse(mode) }, modern = { ModernMediaBrowse(mode) })
}

/** Modern Browse in a media mode: the page of shelves; Schedule (anime) moves to the "…" menu. */
@Composable
private fun ModernMediaBrowse(mode: MediaMode) {
    val navigator = LocalNavigator.currentOrThrow
    var picking by rememberSaveable { mutableStateOf(false) }
    var customizing by rememberSaveable { mutableStateOf(false) }
    Scaffold(
        topBarScrollBehavior = tabRootScrollBehavior(),
        topBar = { scrollBehavior ->
            AppBar(
                title = stringResource(MR.strings.browse),
                largeTitle = true,
                scrollBehavior = scrollBehavior,
                actions = {
                    AppBarActions(
                        listOf(
                            AppBar.Action(
                                title = stringResource(MR.strings.media_extensions_title),
                                icon = MaterialSymbols.RoundedFilled.Extension,
                                iconTint = browseAccent(mode),
                                onClick = {
                                    navigator.push(MediaExtensionsScreen())
                                },
                            ),
                        ) + browseOptions(onStyle = { picking = true }, onCustomize = { customizing = true }) +
                            listOfNotNull(
                                AppBar.OverflowAction(
                                    title = stringResource(MR.strings.schedule_title),
                                    onClick = { navigator.push(ScheduleScreen()) },
                                ).takeIf { mode == MediaMode.ANIME },
                            ),
                    )
                },
            )
        },
    ) { padding ->
        if (mode == MediaMode.MOVIES_TV) {
            ModernTvContent(padding, onCustomize = { customizing = true })
        } else {
            ModernAnimeContent(padding, onCustomize = { customizing = true })
        }
    }
    if (picking) BrowseStyleDialog(onDismissRequest = { picking = false })
    if (customizing) CustomizeBrowseSheet(mode, onDismissRequest = { customizing = false })
}

@Composable
private fun TraditionalMediaBrowse(mode: MediaMode) {
    val navigator = LocalNavigator.currentOrThrow
    val context = LocalContext.current
    var picking by rememberSaveable { mutableStateOf(false) }
    var customizing by rememberSaveable { mutableStateOf(false) }
    val discoverPreferences = context.appGraph.discoverPreferences
    val segment by discoverPreferences.browseSegment.collectPreferenceAsState()
    val discover = segment == 0

    Scaffold(
        topBarScrollBehavior = tabRootScrollBehavior(),
        topBar = { scrollBehavior ->
            AppBar(
                title = stringResource(MR.strings.browse),
                largeTitle = true,
                scrollBehavior = scrollBehavior,
                actions = {
                    if (discover && mode == MediaMode.ANIME) {
                        IconButton(onClick = { navigator.push(ScheduleScreen()) }) {
                            Icon(
                                MaterialSymbols.Rounded.CalendarMonth,
                                contentDescription = stringResource(MR.strings.schedule_title),
                            )
                        }
                    }
                    IconButton(
                        onClick = {
                            navigator.push(MediaExtensionsScreen())
                        },
                    ) {
                        Icon(
                            MaterialSymbols.RoundedFilled.Extension,
                            contentDescription = stringResource(MR.strings.media_extensions_title),
                        )
                    }
                    AppBarActions(browseOptions(onStyle = { picking = true }, onCustomize = { customizing = true }))
                },
                bottomContent = {
                    SegmentedPicker(
                        options = listOf(
                            stringResource(MR.strings.discover_title),
                            stringResource(MR.strings.media_segment_sources),
                        ),
                        selectedIndex = segment.coerceIn(0, 1),
                        onSelect = discoverPreferences.browseSegment::set,
                        modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 2.dp, bottom = 8.dp),
                    )
                },
            )
        },
    ) { padding ->
        when {
            mode == MediaMode.MOVIES_TV && discover -> TvDiscoverContent(padding)
            mode == MediaMode.MOVIES_TV -> StremioSourcesList(Modifier.padding(padding)) {
                navigator.push(MediaExtensionsScreen(SourcesSection.ADDONS))
            }
            discover -> DiscoverContent(padding)
            else -> MediaSourcesList(Modifier.padding(padding)) { navigator.push(MediaExtensionsScreen()) }
        }
    }
    if (picking) BrowseStyleDialog(onDismissRequest = { picking = false })
    if (customizing) CustomizeBrowseSheet(mode, onDismissRequest = { customizing = false })
}

@Composable
private fun MediaSourcesList(modifier: Modifier, onGetSources: () -> Unit) {
    val navigator = LocalNavigator.currentOrThrow
    val manager = LocalContext.current.appGraph.mediaSourceManager
    val installed by manager.installed.collectAsState()
    val repos by manager.repositories.collectAsState()
    val loaded = installed ?: run {
        LoadingScreen(modifier)
        return
    }
    val servers = rememberServerEntries(ServerScope.VIDEO)
    if (loaded.isEmpty() && servers.isEmpty()) {
        EmptyScreen(
            message = stringResource(MR.strings.media_sources_empty),
            description = stringResource(MR.strings.media_sources_empty_description),
            icon = MaterialSymbols.Rounded.SmartDisplay,
            modifier = modifier,
            actions = listOf(
                EmptyScreenAction(MR.strings.media_action_get_sources, MaterialSymbols.Rounded.Storage, onGetSources),
            ),
        )
        return
    }
    val groups = MediaSourceGroups.group(loaded.values.toList(), repos, stringResource(MR.strings.media_our_sources))
    LazyColumn(modifier = modifier.fillMaxSize()) {
        item(key = "servers") { ConnectedServersSection(ServerScope.VIDEO) }
        if (loaded.isEmpty()) {
            item(key = "getSources") {
                GroupedSection {
                    GroupedRow(
                        title = stringResource(MR.strings.media_action_get_sources),
                        icon = MaterialSymbols.Rounded.Storage,
                        onClick = onGetSources,
                    )
                }
            }
        }
        groups.forEach { group ->
            item(key = group.title) {
                GroupedSection(header = group.title) {
                    group.sources.forEachIndexed { index, source ->
                        if (index > 0) GroupedDivider()
                        SourceRow(source) { navigator.push(MediaSourceScreen(source.id)) }
                    }
                }
            }
        }
        item { Spacer(Modifier.padding(bottom = 24.dp)) }
    }
}

@Composable
private fun SourceRow(source: InstalledMediaSource, onClick: () -> Unit) {
    GroupedRow(
        title = source.entry.name,
        subtitle = listOfNotNull(source.entry.lang.uppercase().ifBlank { null }, source.entry.version)
            .joinToString(" · "),
        trailing = {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                MediaChips(source.entry.type)
                if (!source.verified) UnverifiedBadge(stringResource(MR.strings.media_unverified))
            }
        },
        onClick = onClick,
    )
}

/** The source's icon, for headers. */
@Composable
fun MediaSourceIcon(source: InstalledMediaSource?, modifier: Modifier = Modifier) {
    AsyncImage(
        model = source?.icon ?: source?.entry?.iconUrl,
        contentDescription = null,
        modifier = modifier
            .size(28.dp)
            .clip(RoundedCornerShape(7.dp)),
    )
}
