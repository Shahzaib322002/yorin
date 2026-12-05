package eu.kanade.presentation.player

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.platform.LocalContext
import eu.kanade.tachiyomi.ui.player.PlayerViewModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import mihon.feature.media.core.CustomSubtitleFile
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR

/** "Load subtitle file…": the system file picker, then the file into the player as a Custom track. */
@Composable
fun rememberSubtitleFilePicker(viewModel: PlayerViewModel): () -> Unit {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val file = readFile(context, uri)
            val loaded = file != null && viewModel.loadCustomSubtitle(file.first, file.second)
            if (!loaded) {
                Toast.makeText(
                    context,
                    context.stringResource(MR.strings.player_subtitle_file_failed),
                    Toast.LENGTH_LONG,
                )
                    .show()
            }
        }
    }
    return remember(launcher) { { launcher.launch(CustomSubtitleFile.MIME_TYPES) } }
}

/** The file's display name and bytes; null when it can't be read or is larger than any subtitle file. */
private suspend fun readFile(context: Context, uri: Uri): Pair<String, ByteArray>? = withContext(Dispatchers.IO) {
    try {
        val resolver = context.contentResolver
        val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) cursor.getString(0) else null
        } ?: uri.lastPathSegment?.substringAfterLast('/') ?: "subtitle"
        val bytes = resolver.openInputStream(uri)?.use { it.readBytes() } ?: return@withContext null
        if (bytes.size > MAX_FILE_BYTES) null else name to bytes
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        null
    }
}

private const val MAX_FILE_BYTES = 20 * 1024 * 1024
