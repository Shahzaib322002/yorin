package mihon.feature.media.download.ui

import android.text.format.Formatter
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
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
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import mihon.feature.media.download.DownloadAction
import mihon.feature.media.download.DownloadPhase
import mihon.feature.media.download.DownloadQueue
import mihon.feature.media.download.MediaDownloadItem
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.SwapHoriz
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.IosColors
import kotlin.math.roundToInt

/**
 * Under a movie's Play, as on iOS: a tinted capsule that reads Download (with the source it saves from and Change),
 * then Queued, a filling bar with the percentage, "Downloaded · 1.4 GB", or "Download failed" with the reason and
 * Retry. Tapping a started download offers what its state allows.
 */
@Composable
fun MovieDownloadButton(
    item: MediaDownloadItem?,
    source: String?,
    onDownload: () -> Unit,
    onChooseSource: () -> Unit,
    onAction: (DownloadAction) -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val colors = MaterialTheme.colorScheme
    var menu by remember { mutableStateOf(false) }
    val failed = item?.phase == DownloadPhase.FAILED
    val title = when (item?.phase) {
        null -> stringResource(MR.strings.media_download_movie)
        DownloadPhase.DOWNLOADING -> stringResource(
            MR.strings.media_download_movie_progress,
            item.progress?.let { stringResource(MR.strings.media_download_percent, (it * 100).roundToInt()) }
                ?: Formatter.formatShortFileSize(context, item.bytes),
        )
        DownloadPhase.DONE ->
            stringResource(MR.strings.media_download_movie_done, Formatter.formatShortFileSize(context, item.bytes))
        DownloadPhase.FAILED -> stringResource(MR.strings.media_download_movie_failed)
        else -> stringResource(phaseLabel(item.phase))
    }
    val detail = when {
        item == null -> source?.ifBlank { null }?.let { stringResource(MR.strings.media_download_from_source, it) }
        failed -> downloadErrorText(item.error)
        else -> null
    }
    val tint = if (failed) IosColors.Red else colors.primary
    Column(modifier.padding(start = 16.dp, end = 16.dp, top = 10.dp)) {
        Box(
            Modifier
                .fillMaxWidth()
                .heightIn(min = 48.dp)
                .clip(RoundedCornerShape(14.dp))
                .background(tint.copy(alpha = 0.12f))
                .clickable(role = Role.Button) { if (item == null) onDownload() else menu = true },
        ) {
            val progress = item?.progress?.takeIf { item.phase == DownloadPhase.DOWNLOADING }
            if (progress != null) {
                Box(
                    Modifier
                        .fillMaxHeight()
                        .fillMaxWidth(progress.coerceIn(0f, 1f))
                        .background(tint.copy(alpha = 0.18f)),
                )
            }
            Row(
                Modifier.align(Alignment.Center).padding(horizontal = 14.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                DownloadGlyph(item)
                Column(Modifier.weight(1f, fill = false)) {
                    Text(
                        title,
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold,
                        color = if (failed) tint else colors.onSurface,
                    )
                    if (detail != null) {
                        Text(
                            detail,
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.onSurfaceVariant,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
            if (item != null) {
                DownloadMenu(item, menu, onDismiss = { menu = false }, onAction = onAction, onChooseSource)
            }
        }
        if ((item == null && !source.isNullOrBlank()) || failed) {
            Row(
                Modifier.fillMaxWidth().padding(top = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
            ) {
                if (failed) {
                    SmallAction(stringResource(MR.strings.action_retry)) { onAction(DownloadAction.RETRY) }
                }
                SmallAction(
                    stringResource(MR.strings.media_download_change_source),
                    MaterialSymbols.Rounded.SwapHoriz,
                    onChooseSource,
                )
            }
        }
    }
}

@Composable
private fun SmallAction(text: String, icon: ImageVector? = null, onClick: () -> Unit) {
    Row(
        Modifier
            .clip(CircleShape)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (icon != null) Icon(icon, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(18.dp))
        Text(text, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
    }
}

/** What a started download offers: its state's actions, "Download from…" once it failed. */
@Composable
internal fun DownloadMenu(
    item: MediaDownloadItem,
    expanded: Boolean,
    onDismiss: () -> Unit,
    onAction: (DownloadAction) -> Unit,
    onChooseSource: (() -> Unit)?,
) {
    DropdownMenu(expanded = expanded, onDismissRequest = onDismiss) {
        if (item.phase == DownloadPhase.FAILED) {
            DropdownMenuItem(
                text = {
                    Text(
                        downloadErrorText(item.error),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                },
                enabled = false,
                onClick = {},
            )
        }
        DownloadQueue.actions(item.phase).forEach { action ->
            DropdownMenuItem(
                text = { Text(stringResource(actionLabel(action))) },
                leadingIcon = { Icon(actionIcon(action), null) },
                onClick = {
                    onDismiss()
                    onAction(action)
                },
            )
        }
        if (item.phase == DownloadPhase.FAILED && onChooseSource != null) {
            DropdownMenuItem(
                text = { Text(stringResource(MR.strings.media_download_choose_source)) },
                leadingIcon = { Icon(MaterialSymbols.Rounded.SwapHoriz, null) },
                onClick = {
                    onDismiss()
                    onChooseSource()
                },
            )
        }
    }
}
