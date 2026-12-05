package mihon.feature.media.ui.recents

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.zacsweers.metrox.viewmodel.metroViewModel
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.components.relativeDateText
import eu.kanade.presentation.components.tabRootScrollBehavior
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.core.AniListAiring
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.MediaStill
import mihon.feature.media.ui.detail.MediaDetailScreen
import mihon.feature.media.ui.library.episodeLabel
import mihon.feature.media.ui.library.remainingText
import mihon.feature.media.ui.mediaErrorMessage
import mihon.feature.titles.displayTitle
import mihon.feature.titles.titleKind
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.History
import mihon.icons.materialsymbols.rounded.NewReleases
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.SegmentedPicker
import tachiyomi.presentation.core.components.material.PullRefresh
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import tachiyomi.presentation.core.screens.LoadingScreen
import tachiyomi.presentation.core.theme.GroupedSectionHeader

/**
 * Recents in Anime or Movies & TV mode: watch history with a Continue watching hero, and Updates (new episodes by
 * day, then AniList's upcoming ones). Pull to refresh checks the library's sources.
 */
@Composable
fun MediaRecentsScreen(mode: MediaMode, updates: Boolean, onSelectSegment: (Int) -> Unit) {
    val navigator = LocalNavigator.currentOrThrow
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val viewModel = metroViewModel<MediaHistoryViewModel>()
    val state by viewModel.state.collectAsStateWithLifecycle()
    val updatesModel = metroViewModel<MediaUpdatesViewModel>()
    val updatesState by updatesModel.state.collectAsStateWithLifecycle()
    val refreshing by updatesModel.refreshing.collectAsStateWithLifecycle()
    val snackbar = remember { SnackbarHostState() }
    val launcher = context.appGraph.mediaPlaybackLauncher

    LifecycleResumeEffect(Unit) {
        viewModel.refresh()
        updatesModel.refresh()
        onPauseOrDispose {}
    }

    val play: (MediaHistoryItem, MediaEpisode?) -> Unit = { item, episode ->
        scope.launch {
            try {
                launcher.pressPlay(context, item.media, episode?.id)
            } catch (e: Exception) {
                snackbar.showSnackbar(mediaErrorMessage(context, e))
            }
        }
    }

    Scaffold(
        topBarScrollBehavior = tabRootScrollBehavior(),
        topBar = { scrollBehavior ->
            AppBar(
                title = stringResource(MR.strings.label_recents),
                largeTitle = true,
                scrollBehavior = scrollBehavior,
                bottomContent = {
                    SegmentedPicker(
                        options = listOf(
                            stringResource(MR.strings.history),
                            stringResource(MR.strings.label_recent_updates),
                        ),
                        selectedIndex = if (updates) 1 else 0,
                        onSelect = onSelectSegment,
                        modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 2.dp, bottom = 8.dp),
                    )
                },
            )
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        val items = remember(state.items, mode) { viewModel.forMode(mode, state.items) }
        val groups = remember(updatesState.groups, mode) { updatesModel.forMode(mode, updatesState.groups) }
        val upcoming = remember(updatesState.upcoming, mode) {
            updatesState.upcoming.filter { it.media.kind in mode.kinds }
        }
        PullRefresh(
            refreshing = refreshing,
            enabled = true,
            onRefresh = updatesModel::startUpdate,
            indicatorPadding = PaddingValues(top = padding.calculateTopPadding()),
        ) {
            when {
                updates && groups.isEmpty() && upcoming.isEmpty() -> EmptyScreen(
                    message = stringResource(MR.strings.media_no_new_episodes),
                    description = stringResource(MR.strings.media_no_new_episodes_description),
                    icon = MaterialSymbols.Rounded.NewReleases,
                    modifier = Modifier.padding(padding),
                )
                updates -> UpdatesList(
                    groups = groups,
                    upcoming = upcoming,
                    padding = padding,
                    onPlay = { item ->
                        scope.launch {
                            try {
                                launcher.pressPlay(context, item.media, item.episode.id)
                            } catch (e: Exception) {
                                snackbar.showSnackbar(mediaErrorMessage(context, e))
                            }
                        }
                    },
                    onOpen = { media -> navigator.push(MediaDetailScreen(media.sourceId, media.url, media.title)) },
                )
                state.loading -> LoadingScreen(Modifier.padding(padding))
                items.isEmpty() -> EmptyScreen(
                    message = stringResource(MR.strings.media_history_empty),
                    description = stringResource(MR.strings.media_history_empty_description),
                    icon = MaterialSymbols.Rounded.History,
                    modifier = Modifier.padding(padding),
                )
                else -> LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(
                        top = padding.calculateTopPadding(),
                        bottom = padding.calculateBottomPadding() + 16.dp,
                    ),
                ) {
                    MediaHistoryGrouping.hero(items)?.let { hero ->
                        item(key = "hero") { HeroCard(hero) { play(hero, hero.next) } }
                    }
                    MediaHistoryGrouping.byDay(items).forEach { (day, rows) ->
                        item(key = "day-$day") { GroupedSectionHeader(relativeDateText(day)) }
                        items(rows, key = { "h${it.episode.id}" }) { item ->
                            HistoryRow(
                                item = item,
                                onClick = { play(item, item.episode) },
                                onOpen = {
                                    val media = item.media
                                    navigator.push(MediaDetailScreen(media.sourceId, media.url, media.title))
                                },
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun UpdatesList(
    groups: List<Pair<UpdateBucket, List<MediaUpdateItem>>>,
    upcoming: List<UpcomingItem>,
    padding: PaddingValues,
    onPlay: (MediaUpdateItem) -> Unit,
    onOpen: (Media) -> Unit,
) {
    val now = remember(upcoming) { System.currentTimeMillis() }
    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(
            top = padding.calculateTopPadding(),
            bottom = padding.calculateBottomPadding() + 16.dp,
        ),
    ) {
        groups.forEach { (bucket, rows) ->
            item(key = "bucket-$bucket") {
                GroupedSectionHeader(
                    stringResource(
                        when (bucket) {
                            UpdateBucket.TODAY -> MR.strings.media_updates_today
                            UpdateBucket.YESTERDAY -> MR.strings.media_updates_yesterday
                            UpdateBucket.THIS_WEEK -> MR.strings.media_updates_this_week
                        },
                    ),
                )
            }
            items(rows, key = { "u${it.episode.id}" }) { item ->
                UpdateRow(item, onClick = { onPlay(item) }, onOpen = { onOpen(item.media) })
            }
        }
        if (upcoming.isNotEmpty()) {
            item(key = "upcoming") { GroupedSectionHeader(stringResource(MR.strings.media_updates_upcoming)) }
            items(upcoming, key = { "a${it.media.id}" }) { item ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable(role = Role.Button) { onOpen(item.media) }
                        .padding(horizontal = 16.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    MediaStill(
                        url = item.media.backgroundUrl ?: item.media.thumbnailUrl,
                        progress = 0f,
                        modifier = Modifier.width(96.dp),
                        corner = 8.dp,
                    )
                    Column(Modifier.padding(start = 12.dp).weight(1f)) {
                        Text(
                            displayTitle(item.media.title, item.media.titleKind),
                            style = MaterialTheme.typography.titleSmall,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Text(
                            item.label?.let {
                                stringResource(
                                    MR.strings.tv_upcoming_in,
                                    it,
                                    AniListAiring.countdown(item.airingAtMs - now),
                                )
                            } ?: stringResource(
                                MR.strings.media_upcoming_in,
                                item.episode,
                                AniListAiring.countdown(item.airingAtMs - now),
                            ),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.primary,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun UpdateRow(item: MediaUpdateItem, onClick: () -> Unit, onOpen: () -> Unit) {
    val episode = item.episode
    val progress = if (episode.durationMs > 0 && !episode.seen) {
        episode.positionMs.toFloat() / episode.durationMs
    } else {
        0f
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        MediaStill(
            url = episode.previewUrl ?: item.media.backgroundUrl ?: item.media.thumbnailUrl,
            progress = progress,
            showPlay = true,
            modifier = Modifier.width(128.dp),
            corner = 8.dp,
        )
        Column(Modifier.padding(start = 12.dp).weight(1f)) {
            Text(
                text = displayTitle(item.media.title, item.media.titleKind),
                style = MaterialTheme.typography.titleSmall,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.clickable(onClick = onOpen),
            )
            Text(
                text = listOfNotNull(
                    episodeLabel(episode.seasonNumber, episode.episodeNumber),
                    episode.name.ifBlank { null },
                ).joinToString(" · "),
                style = MaterialTheme.typography.bodySmall,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (episode.seen) {
                Text(
                    stringResource(MR.strings.media_watched),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

@Composable
private fun HeroCard(item: MediaHistoryItem, onPlay: () -> Unit) {
    val next = item.next ?: return
    val label = episodeLabel(next.seasonNumber, next.episodeNumber)
    val left = remainingText(next.positionMs, next.durationMs)
    val line = listOfNotNull(label, left?.let { stringResource(MR.strings.media_time_left, it) }).joinToString(" · ")
    val description = stringResource(MR.strings.media_resume_description, item.media.title, line)
    Column(
        Modifier
            .padding(horizontal = 16.dp, vertical = 8.dp)
            .clickable(role = Role.Button, onClick = onPlay)
            .semantics(mergeDescendants = true) { contentDescription = description },
    ) {
        GroupedSectionHeader(stringResource(MR.strings.media_continue_watching), Modifier.padding(start = 0.dp))
        MediaStill(
            url = next.previewUrl ?: item.media.backgroundUrl ?: item.media.thumbnailUrl,
            progress = if (next.durationMs > 0) next.positionMs.toFloat() / next.durationMs else 0f,
            showPlay = true,
            corner = 14.dp,
            modifier = Modifier.fillMaxWidth(),
        )
        Text(item.media.title, style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 8.dp))
        Text(line, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun HistoryRow(item: MediaHistoryItem, onClick: () -> Unit, onOpen: () -> Unit) {
    val episode = item.episode
    val label = episodeLabel(episode.seasonNumber, episode.episodeNumber)
    val status = when {
        episode.seen -> stringResource(MR.strings.media_watched)
        else -> remainingText(episode.positionMs, episode.durationMs)?.let {
            stringResource(MR.strings.media_time_left, it)
        }
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        MediaStill(
            url = episode.previewUrl ?: item.media.backgroundUrl ?: item.media.thumbnailUrl,
            progress = if (episode.durationMs > 0 &&
                !episode.seen
            ) {
                episode.positionMs.toFloat() / episode.durationMs
            } else {
                0f
            },
            modifier = Modifier.width(128.dp),
            corner = 8.dp,
        )
        Column(Modifier.padding(start = 12.dp).weight(1f)) {
            Text(
                text = displayTitle(item.media.title, item.media.titleKind),
                style = MaterialTheme.typography.titleSmall,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.clickable(onClick = onOpen),
            )
            Text(
                text = listOfNotNull(label, episode.name.ifBlank { null }).joinToString(" · "),
                style = MaterialTheme.typography.bodySmall,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            status?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}
