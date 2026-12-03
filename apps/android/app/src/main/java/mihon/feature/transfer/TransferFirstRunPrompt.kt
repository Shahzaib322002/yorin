package mihon.feature.transfer

import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import tachiyomi.core.common.preference.Preference
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/** On a TV with an empty library, offers once to set it up from a phone. */
@Composable
fun TransferFirstRunPrompt() {
    val context = LocalContext.current
    val navigator = LocalNavigator.currentOrThrow
    val graph = remember(context) { context.transferGraph }
    val prompted = remember(graph) {
        graph.transferPreferenceStore.getBoolean(Preference.appStateKey("transfer_first_run_prompted"), false)
    }
    var show by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (prompted.get()) return@LaunchedEffect
        show = withContext(Dispatchers.IO) {
            graph.transferGetFavorites.await().isEmpty() && graph.transferMediaRepository.getFavorites().isEmpty()
        }
        if (!show) prompted.set(true)
    }
    if (!show) return
    fun close() {
        prompted.set(true)
        show = false
    }
    AlertDialog(
        onDismissRequest = ::close,
        title = { Text(stringResource(MR.strings.transfer_first_run_title)) },
        text = { Text(stringResource(MR.strings.transfer_first_run_text)) },
        confirmButton = {
            TextButton(
                onClick = {
                    close()
                    navigator.push(ReceiveFromPhoneScreen)
                },
            ) { Text(stringResource(MR.strings.transfer_receive_title)) }
        },
        dismissButton = { TextButton(onClick = ::close) { Text(stringResource(MR.strings.action_not_now)) } },
    )
}
