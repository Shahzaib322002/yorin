package mihon.feature.media.torrent

import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/**
 * Shown once, the first time a torrent stream is picked ([TorrentPreferences.warningSeen]): everyone in the torrent
 * can see the user's IP address.
 */
@Composable
fun TorrentWarningDialog(onConfirm: () -> Unit, onDismissRequest: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismissRequest,
        title = { Text(stringResource(MR.strings.torrent_warning_title)) },
        text = { Text(stringResource(MR.strings.torrent_warning_text)) },
        confirmButton = {
            TextButton(onClick = onConfirm) { Text(stringResource(MR.strings.torrent_warning_confirm)) }
        },
        dismissButton = {
            TextButton(onClick = onDismissRequest) { Text(stringResource(MR.strings.action_cancel)) }
        },
    )
}
