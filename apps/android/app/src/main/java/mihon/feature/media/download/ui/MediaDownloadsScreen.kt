package mihon.feature.media.download.ui

import android.text.format.Formatter
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SmallExtendedFloatingActionButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.animateFloatingActionButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.components.AppBarActions
import eu.kanade.presentation.util.Screen
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.download.DownloadAction
import mihon.feature.media.download.DownloadPhase
import mihon.feature.media.download.DownloadStorage
import mihon.feature.media.download.MediaDownloadItem
import mihon.feature.media.ui.detail.ShowKind
import mihon.feature.media.ui.library.episodeLabel
import mihon.feature.titles.displayTitle
import mihon.feature.titles.mediaTitleKind
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Delete
import mihon.icons.materialsymbols.rounded.DeleteSweep
import mihon.icons.materialsymbols.rounded.Download
import mihon.icons.materialsymbols.roundedfilled.Pause
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import shiori.domain.media.model.MediaKind
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.ListGroupHeader
import tachiyomi.presentation.core.components.Pill
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.components.material.padding
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import kotlin.math.roundToInt

/** Video downloads, laid out like the manga download queue: the running queue, then what is on the device. */
class MediaDownloadsScreen : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val scope = rememberCoroutineScope()
        val downloads = remember { context.appGraph.mediaDownloads }
        LaunchedEffect(Unit) { downloads.start() }
        val items by downloads.items.collectAsStateWithLifecycle()
        val allPaused by downloads.allPaused.collectAsStateWithLifecycle()
        val (active, done) = remember(items) { items.partition { it.phase != DownloadPhase.DONE } }
        var confirmRemoveAll by remember { mutableStateOf(false) }

        val play: (MediaDownloadItem) -> Unit = { item ->
            scope.launch {
                val graph = context.appGraph
                val media = graph.mediaRepository.getById(item.info.mediaId) ?: return@launch
                runCatching { graph.mediaPlaybackLauncher.play(context, media, item.info.episodeId) }
            }
        }

        Scaffold(
            topBar = { scrollBehavior ->
                AppBar(
                    titleContent = {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(stringResource(MR.strings.media_downloads_title), maxLines = 1)
                            if (active.isNotEmpty()) {
                                Pill(
                                    text = "${active.size}",
                                    modifier = Modifier.padding(start = 4.dp),
                                    color = MaterialTheme.colorScheme.onBackground
                                        .copy(alpha = if (isSystemInDarkTheme()) 0.12f else 0.08f),
                                    fontSize = 14.sp,
                                )
                            }
                        }
                    },
                    navigateUp = navigator::pop,
                    actions = {
                        if (items.isNotEmpty()) {
                            AppBarActions(
                                listOf(
                                    AppBar.OverflowAction(
                                        title = stringResource(MR.strings.media_downloads_remove_all),
                                        icon = MaterialSymbols.Rounded.DeleteSweep,
                                        onClick = { confirmRemoveAll = true },
                                    ),
                                ),
                            )
                        }
                    },
                    scrollBehavior = scrollBehavior,
                )
            },
            floatingActionButton = {
                SmallExtendedFloatingActionButton(
                    text = {
                        val label = if (allPaused) {
                            MR.strings.media_downloads_resume_all
                        } else {
                            MR.strings.media_downloads_pause_all
                        }
                        Text(stringResource(label))
                    },
                    icon = {
                        val icon = if (allPaused) {
                            MaterialSymbols.RoundedFilled.PlayArrow
                        } else {
                            MaterialSymbols.RoundedFilled.Pause
                        }
                        Icon(icon, null)
                    },
                    onClick = { if (allPaused) downloads.resumeAll() else downloads.pauseAll() },
                    modifier = Modifier.animateFloatingActionButton(
                        visible = active.any { it.phase.active },
                        alignment = Alignment.BottomEnd,
                    ),
                )
            },
        ) { contentPadding ->
            if (items.isEmpty()) {
                EmptyScreen(
                    stringRes = MR.strings.media_downloads_title,
                    description = stringResource(MR.strings.media_downloads_empty),
                    icon = MaterialSymbols.Rounded.Download,
                    modifier = Modifier.padding(contentPadding),
                )
                return@Scaffold
            }
            LazyColumn(contentPadding = contentPadding) {
                if (active.isNotEmpty()) {
                    item(key = "active") { ListGroupHeader(stringResource(MR.strings.media_downloads_in_progress)) }
                    items(active, key = { "a" + it.id }) { item ->
                        DownloadRow(item, onClick = {}, onAction = { downloads.act(item.info.episodeId, it) })
                    }
                }
                showSections(done, onPlay = play, onAction = downloads::act, onDeleteShow = downloads::removeMedia)
            }
        }

        if (confirmRemoveAll) {
            AlertDialog(
                onDismissRequest = { confirmRemoveAll = false },
                text = { Text(stringResource(MR.strings.media_downloads_remove_all_confirm)) },
                confirmButton = {
                    TextButton(
                        onClick = {
                            confirmRemoveAll = false
                            downloads.removeAll()
                        },
                    ) { Text(stringResource(MR.strings.action_delete)) }
                },
                dismissButton = {
                    TextButton(onClick = {
                        confirmRemoveAll = false
                    }) { Text(stringResource(MR.strings.action_cancel)) }
                },
            )
        }
    }
}

/** Finished downloads, one section per title with the space it takes. */
private fun LazyListScope.showSections(
    done: List<MediaDownloadItem>,
    onPlay: (MediaDownloadItem) -> Unit,
    onAction: (Long, DownloadAction) -> Unit,
    onDeleteShow: (Long) -> Unit,
) {
    val sizes = DownloadStorage.perMedia(done)
    done.groupBy { it.info.mediaId }.forEach { (mediaId, episodes) ->
        item(key = "s$mediaId") {
            ShowHeader(episodes.first(), sizes[mediaId] ?: 0, onDelete = { onDeleteShow(mediaId) })
        }
        items(
            episodes.sortedWith(compareBy({ it.info.season }, { it.info.episodeNumber })),
            key = { "d" + it.id },
        ) { item ->
            DownloadRow(item, onClick = { onPlay(item) }, onAction = { onAction(item.info.episodeId, it) })
        }
    }
}

@Composable
private fun ShowHeader(first: MediaDownloadItem, bytes: Long, onDelete: () -> Unit) {
    val context = LocalContext.current
    val accent = when (MediaKind.from(first.info.kind)) {
        MediaKind.TV -> ShowKind.TV.accent
        MediaKind.MOVIE -> ShowKind.MOVIE.accent
        MediaKind.ANIME, MediaKind.OTHER -> ShowKind.ANIME.accent
    }
    Row(
        Modifier
            .fillMaxWidth()
            .padding(start = MaterialTheme.padding.medium, end = MaterialTheme.padding.extraSmall, top = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(8.dp).background(accent, CircleShape))
        Text(
            displayTitle(first.info.title, mediaTitleKind(first.info.kind)),
            style = MaterialTheme.typography.titleSmall,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f).padding(start = 8.dp),
        )
        Text(
            Formatter.formatShortFileSize(context, bytes),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Box(
            Modifier
                .size(40.dp)
                .clickable(onClick = onDelete),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                MaterialSymbols.Rounded.Delete,
                stringResource(MR.strings.media_download_delete_show),
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(20.dp),
            )
        }
    }
}

@Composable
private fun DownloadRow(item: MediaDownloadItem, onClick: () -> Unit, onAction: (DownloadAction) -> Unit) {
    val context = LocalContext.current
    val info = item.info
    val movie = MediaKind.from(info.kind) == MediaKind.MOVIE
    val episode = listOfNotNull(
        episodeLabel(info.season, info.episodeNumber).takeUnless { movie },
        info.episodeName,
    ).joinToString(" · ").ifEmpty { info.title }
    val status = when (item.phase) {
        DownloadPhase.DOWNLOADING -> listOfNotNull(
            item.progress?.let { stringResource(MR.strings.media_download_percent, (it * 100).roundToInt()) },
            Formatter.formatShortFileSize(context, item.bytes),
        ).joinToString(" · ")
        DownloadPhase.DONE -> listOfNotNull(info.quality, Formatter.formatShortFileSize(context, item.bytes))
            .joinToString(" · ")
        DownloadPhase.FAILED -> item.error ?: stringResource(MR.strings.media_download_failed)
        else -> stringResource(phaseLabel(item.phase))
    }
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(enabled = item.phase == DownloadPhase.DONE, onClick = onClick)
            .padding(start = MaterialTheme.padding.medium, end = MaterialTheme.padding.extraSmall),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(
            Modifier
                .weight(1f)
                .padding(vertical = MaterialTheme.padding.small),
            verticalArrangement = Arrangement.spacedBy(MaterialTheme.padding.extraSmall),
        ) {
            if (item.phase != DownloadPhase.DONE) {
                Text(
                    displayTitle(info.title, mediaTitleKind(info.kind)),
                    style = MaterialTheme.typography.bodyMedium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Text(
                episode,
                style = if (item.phase == DownloadPhase.DONE) {
                    MaterialTheme.typography.bodyMedium
                } else {
                    MaterialTheme.typography.bodySmall
                },
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                status,
                style = MaterialTheme.typography.bodySmall,
                color = if (item.phase == DownloadPhase.FAILED) {
                    MaterialTheme.colorScheme.error
                } else {
                    MaterialTheme.colorScheme.onSurfaceVariant
                },
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (item.phase == DownloadPhase.DOWNLOADING || item.phase == DownloadPhase.PAUSED) {
                val progress = item.progress
                if (progress != null) {
                    LinearProgressIndicator(progress = {
                        progress
                    }, modifier = Modifier.fillMaxWidth().padding(top = 2.dp))
                } else {
                    LinearProgressIndicator(modifier = Modifier.fillMaxWidth().padding(top = 2.dp))
                }
            }
        }
        DownloadButton(item, onDownload = {}, onAction = onAction)
    }
}
