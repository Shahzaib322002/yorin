package mihon.feature.media.download.ui

import android.text.format.Formatter
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import mihon.feature.media.download.DownloadAction
import mihon.feature.media.download.DownloadPhase
import mihon.feature.media.download.DownloadQueue
import mihon.feature.media.download.MediaDownloadItem
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import kotlin.math.roundToInt

/** Under a movie's Play: Download, then its progress, then "Downloaded · 1.4 GB". */
@Composable
fun MovieDownloadButton(
    item: MediaDownloadItem?,
    onDownload: () -> Unit,
    onAction: (DownloadAction) -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val colors = MaterialTheme.colorScheme
    var menu by remember { mutableStateOf(false) }
    val label = when (item?.phase) {
        null -> stringResource(MR.strings.media_download_movie)
        DownloadPhase.DOWNLOADING -> stringResource(
            MR.strings.media_download_movie_progress,
            item.progress?.let { stringResource(MR.strings.media_download_percent, (it * 100).roundToInt()) }
                ?: Formatter.formatShortFileSize(context, item.bytes),
        )
        DownloadPhase.DONE ->
            stringResource(MR.strings.media_download_movie_done, Formatter.formatShortFileSize(context, item.bytes))
        else -> stringResource(phaseLabel(item.phase))
    }
    Box(
        modifier
            .padding(start = 16.dp, end = 16.dp, top = 10.dp)
            .fillMaxWidth()
            .height(46.dp)
            .clip(RoundedCornerShape(14.dp))
            .border(BorderStroke(1.dp, colors.outlineVariant), RoundedCornerShape(14.dp))
            .clickable(role = Role.Button) { if (item == null) onDownload() else menu = true },
    ) {
        Row(Modifier.align(Alignment.Center), verticalAlignment = Alignment.CenterVertically) {
            DownloadGlyph(item)
            Spacer(Modifier.width(8.dp))
            Text(label, style = MaterialTheme.typography.titleSmall, color = colors.onSurface)
        }
        if (item != null) {
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DownloadQueue.actions(item.phase).forEach { action ->
                    DropdownMenuItem(
                        text = { Text(stringResource(actionLabel(action))) },
                        leadingIcon = { Icon(actionIcon(action), null) },
                        onClick = {
                            menu = false
                            onAction(action)
                        },
                    )
                }
            }
        }
    }
}
