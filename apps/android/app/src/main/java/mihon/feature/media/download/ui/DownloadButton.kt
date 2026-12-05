package mihon.feature.media.download.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import dev.icerock.moko.resources.StringResource
import mihon.feature.media.download.DownloadAction
import mihon.feature.media.download.DownloadPhase
import mihon.feature.media.download.DownloadQueue
import mihon.feature.media.download.MediaDownloadItem
import mihon.feature.media.download.NoDownload
import mihon.feature.media.download.NoDownloadReason
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Close
import mihon.icons.materialsymbols.rounded.Delete
import mihon.icons.materialsymbols.rounded.Download
import mihon.icons.materialsymbols.rounded.Error
import mihon.icons.materialsymbols.rounded.Replay
import mihon.icons.materialsymbols.rounded.Schedule
import mihon.icons.materialsymbols.roundedfilled.CheckCircle
import mihon.icons.materialsymbols.roundedfilled.Pause
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.IosColors

/**
 * An episode's download control: a quiet arrow, a ring while it downloads (empty and turning while queued), a check
 * once it is on the device, a red mark when it failed. Tapping a started download offers what its state allows (a
 * failed one says why); a long press picks the source to download from.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun DownloadButton(
    item: MediaDownloadItem?,
    onDownload: () -> Unit,
    onAction: (DownloadAction) -> Unit,
    modifier: Modifier = Modifier,
    onChooseSource: (() -> Unit)? = null,
) {
    var menu by remember { mutableStateOf(false) }
    val label = item?.let { stringResource(phaseLabel(it.phase)) } ?: stringResource(MR.strings.media_download_episode)
    Box(
        modifier = modifier
            .size(40.dp)
            .clip(CircleShape)
            .combinedClickable(
                role = Role.Button,
                onClickLabel = label,
                onLongClickLabel = onChooseSource?.let { stringResource(MR.strings.media_download_choose_source) },
                onLongClick = onChooseSource?.takeIf { item == null || item.phase == DownloadPhase.FAILED },
            ) { if (item == null) onDownload() else menu = true }
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        DownloadGlyph(item)
        if (item != null) {
            DownloadMenu(item, menu, onDismiss = { menu = false }, onAction = onAction, onChooseSource)
        }
    }
}

/** Why a download failed, in words: no stream (and why), or the error itself. */
@Composable
fun downloadErrorText(error: String?): String {
    val (reason, source) = NoDownload.parse(error) ?: return error?.ifBlank { null }
        ?: stringResource(MR.strings.media_download_failed)
    return noDownloadText(reason, source)
}

@Composable
private fun noDownloadText(reason: NoDownloadReason, source: String?): String = when (reason) {
    NoDownloadReason.ONLY_TORRENTS -> stringResource(MR.strings.media_download_only_torrents)
    NoDownloadReason.ONLY_LINKS -> stringResource(MR.strings.media_download_only_links)
    NoDownloadReason.NOTHING_FOUND -> stringResource(MR.strings.media_download_nothing_found)
    NoDownloadReason.NOT_FROM_SOURCE -> stringResource(MR.strings.media_download_not_from_source, source.orEmpty())
}

/** "Download from…" with nothing to list: why. */
@Composable
fun NoDownloadMessage(reason: NoDownloadReason, modifier: Modifier = Modifier) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(stringResource(MR.strings.media_download_no_stream), style = MaterialTheme.typography.titleMedium)
        Text(
            noDownloadText(reason, null),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

/** The 22 dp glyph for a download's state, shared by the row button, the movie page and the Downloads screen. */
@Composable
fun DownloadGlyph(item: MediaDownloadItem?, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    when (item?.phase) {
        null -> Icon(
            MaterialSymbols.Rounded.Download,
            null,
            tint = colors.onSurfaceVariant.copy(alpha = 0.6f),
            modifier = modifier.size(22.dp),
        )
        DownloadPhase.DONE -> Icon(
            MaterialSymbols.RoundedFilled.CheckCircle,
            null,
            tint = colors.primary,
            modifier = modifier.size(22.dp),
        )
        DownloadPhase.FAILED -> Icon(
            MaterialSymbols.Rounded.Error,
            null,
            tint = IosColors.Red,
            modifier = modifier.size(22.dp),
        )
        DownloadPhase.WAITING_FOR_WIFI, DownloadPhase.WAITING_FOR_NETWORK -> Icon(
            MaterialSymbols.Rounded.Schedule,
            null,
            tint = colors.onSurfaceVariant,
            modifier = modifier.size(22.dp),
        )
        DownloadPhase.PAUSED -> Box(modifier.size(22.dp), contentAlignment = Alignment.Center) {
            Ring(item.progress ?: 0f, colors.onSurfaceVariant.copy(alpha = 0.6f))
            Icon(
                MaterialSymbols.RoundedFilled.Pause,
                null,
                tint = colors.onSurfaceVariant,
                modifier = Modifier.size(12.dp),
            )
        }
        DownloadPhase.DOWNLOADING -> Box(modifier.size(22.dp), contentAlignment = Alignment.Center) {
            val progress = item.progress
            if (progress == null) Spinner() else Ring(progress, colors.primary)
            Box(Modifier.size(6.dp).background(colors.primary, RoundedCornerShape(1.dp)))
        }
        DownloadPhase.PREPARING, DownloadPhase.QUEUED -> Box(
            modifier.size(22.dp),
            contentAlignment = Alignment.Center,
        ) {
            Spinner()
        }
    }
}

@Composable
private fun Ring(progress: Float, color: Color) {
    CircularProgressIndicator(
        progress = { progress.coerceIn(0f, 1f) },
        modifier = Modifier.size(20.dp),
        color = color,
        strokeWidth = 2.dp,
        trackColor = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.18f),
        strokeCap = StrokeCap.Round,
        gapSize = 0.dp,
    )
}

@Composable
private fun Spinner() {
    CircularProgressIndicator(
        modifier = Modifier.size(20.dp),
        color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f),
        strokeWidth = 2.dp,
        trackColor = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.12f),
        strokeCap = StrokeCap.Round,
    )
}

fun phaseLabel(phase: DownloadPhase): StringResource = when (phase) {
    DownloadPhase.PREPARING -> MR.strings.media_download_preparing
    DownloadPhase.QUEUED -> MR.strings.media_download_queued
    DownloadPhase.DOWNLOADING -> MR.strings.media_downloads_in_progress
    DownloadPhase.PAUSED -> MR.strings.media_download_paused
    DownloadPhase.WAITING_FOR_WIFI -> MR.strings.media_download_waiting_wifi
    DownloadPhase.WAITING_FOR_NETWORK -> MR.strings.media_download_waiting_network
    DownloadPhase.DONE -> MR.strings.media_download_done
    DownloadPhase.FAILED -> MR.strings.media_download_failed
}

fun actionLabel(action: DownloadAction): StringResource = when (action) {
    DownloadAction.PAUSE -> MR.strings.action_pause
    DownloadAction.RESUME -> MR.strings.action_resume
    DownloadAction.CANCEL -> MR.strings.media_download_cancel
    DownloadAction.RETRY -> MR.strings.action_retry
    DownloadAction.DELETE -> MR.strings.media_download_delete
}

fun actionIcon(action: DownloadAction): ImageVector = when (action) {
    DownloadAction.PAUSE -> MaterialSymbols.RoundedFilled.Pause
    DownloadAction.RESUME -> MaterialSymbols.RoundedFilled.PlayArrow
    DownloadAction.CANCEL -> MaterialSymbols.Rounded.Close
    DownloadAction.RETRY -> MaterialSymbols.Rounded.Replay
    DownloadAction.DELETE -> MaterialSymbols.Rounded.Delete
}
