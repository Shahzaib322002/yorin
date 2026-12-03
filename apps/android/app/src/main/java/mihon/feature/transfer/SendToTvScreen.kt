package mihon.feature.transfer

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.util.Screen
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.IosSwitch
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import java.io.IOException
import java.util.concurrent.TimeUnit

/** Phone: Settings › Send to TV. Scans the TV's code, then sends the picked data sealed with the code's key. */
object SendToTvScreen : Screen() {

    private sealed interface Step {
        data object Scan : Step
        data class Choose(val invite: TransferInvite) : Step
        data object Sending : Step
        data object Sent : Step
        data class Failed(val message: String) : Step
    }

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val scope = rememberCoroutineScope()
        var step by remember { mutableStateOf<Step>(Step.Scan) }
        var choices by remember { mutableStateOf(TransferChoices()) }
        val invalid = stringResource(MR.strings.transfer_scan_invalid)
        val scanner = rememberLauncherForActivityResult(ScanContract()) { result ->
            val text = result.contents ?: return@rememberLauncherForActivityResult
            step = TransferInvite.parse(text)?.let { Step.Choose(it) } ?: Step.Failed(invalid)
        }
        fun scan() = scanner.launch(
            ScanOptions()
                .setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                .setPrompt("")
                .setBeepEnabled(false)
                .setOrientationLocked(false),
        )

        Scaffold(
            topBar = { AppBar(title = stringResource(MR.strings.transfer_send_title), navigateUp = navigator::pop) },
        ) { padding ->
            Column(
                Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(vertical = 16.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                when (val current = step) {
                    Step.Scan -> {
                        Text(
                            stringResource(MR.strings.transfer_scan_hint),
                            Modifier.padding(horizontal = 24.dp),
                            style = MaterialTheme.typography.bodyLarge,
                        )
                        Button(onClick = ::scan) { Text(stringResource(MR.strings.transfer_scan)) }
                    }
                    is Step.Choose -> {
                        GroupedSection(header = stringResource(MR.strings.transfer_choose, current.invite.host)) {
                            Option(MR.strings.transfer_opt_library, choices.library) {
                                choices = choices.copy(library = it)
                            }
                            Option(MR.strings.transfer_opt_trackers, choices.trackers) {
                                choices = choices.copy(trackers = it)
                            }
                            Option(MR.strings.transfer_opt_addons, choices.addons) {
                                choices = choices.copy(addons = it)
                            }
                            Option(MR.strings.transfer_opt_media_sources, choices.mediaSources) {
                                choices = choices.copy(mediaSources = it)
                            }
                            Option(MR.strings.transfer_opt_extensions, choices.extensions) {
                                choices = choices.copy(extensions = it)
                            }
                            Option(MR.strings.transfer_opt_settings, choices.settings) {
                                choices = choices.copy(settings = it)
                            }
                        }
                        Button(
                            enabled = choices.any,
                            onClick = {
                                step = Step.Sending
                                scope.launch {
                                    step = try {
                                        send(current.invite, TransferSender(context).build(choices))
                                        Step.Sent
                                    } catch (e: Exception) {
                                        Step.Failed(e.message ?: e::class.java.simpleName)
                                    }
                                }
                            },
                        ) { Text(stringResource(MR.strings.transfer_send)) }
                    }
                    Step.Sending -> {
                        CircularProgressIndicator()
                        Text(stringResource(MR.strings.transfer_sending))
                    }
                    Step.Sent -> Text(
                        stringResource(MR.strings.transfer_sent),
                        style = MaterialTheme.typography.titleMedium,
                    )
                    is Step.Failed -> {
                        Text(
                            stringResource(MR.strings.transfer_failed, current.message),
                            Modifier.padding(horizontal = 24.dp),
                            color = MaterialTheme.colorScheme.error,
                        )
                        Button(onClick = ::scan) { Text(stringResource(MR.strings.transfer_scan)) }
                    }
                }
            }
        }
    }

    @Composable
    private fun Option(
        label: dev.icerock.moko.resources.StringResource,
        checked: Boolean,
        onChange: (Boolean) -> Unit,
    ) {
        GroupedRow(
            title = stringResource(label),
            modifier = Modifier.fillMaxWidth(),
            chevron = false,
            trailing = { IosSwitch(checked = checked, onCheckedChange = onChange) },
            onClick = { onChange(!checked) },
        )
    }

    private suspend fun send(invite: TransferInvite, payload: TransferPayload) = withContext(Dispatchers.IO) {
        val sealed = TransferCrypto.seal(invite.key, invite.token, payload.encode())
        val client = OkHttpClient.Builder()
            .connectTimeout(10, TimeUnit.SECONDS)
            .writeTimeout(2, TimeUnit.MINUTES)
            .readTimeout(1, TimeUnit.MINUTES)
            .build()
        val request = Request.Builder()
            .url(invite.endpoint())
            .header(TransferInvite.TOKEN_HEADER, invite.token)
            .post(sealed.toRequestBody("application/octet-stream".toMediaType()))
            .build()
        client.newCall(request).execute().use { response ->
            if (!response.isSuccessful) throw IOException("TV answered ${response.code}")
        }
    }
}
