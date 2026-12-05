package eu.kanade.presentation.more.settings.screen

import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.PasswordVisualTransformation
import eu.kanade.presentation.more.settings.Preference
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.torbox.TorBoxAccount
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

/**
 * Settings › Anime, Movies & TV › Debrid › TorBox (docs/TORBOX.md): paste the API key, it is checked with TorBox and
 * kept encrypted on the device; the row then shows the plan. With a key, the add-ons' torrents TorBox has cached play
 * as "TB ⚡" web streams, before every P2P torrent.
 */
object SettingsTorBoxScreen : SearchableSettings {

    @ReadOnlyComposable
    @Composable
    override fun getTitleRes() = MR.strings.torbox_debrid

    @Composable
    override fun getPreferences(): List<Preference> {
        val context = LocalContext.current
        val torBox = remember { context.appGraph.torBox }
        val connected by torBox.connected.collectAsState()
        var account by remember { mutableStateOf<TorBoxAccount?>(null) }
        var accountError by remember { mutableStateOf<String?>(null) }
        var adding by remember { mutableStateOf(false) }
        LaunchedEffect(connected) {
            account = null
            accountError = null
            if (!connected) return@LaunchedEffect
            try {
                account = torBox.account()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                accountError = e.message
            }
        }
        if (adding) {
            KeyDialog(
                onDismiss = { adding = false },
                onConnect = { key ->
                    val connectedAccount = torBox.connect(key)
                    account = connectedAccount
                    adding = false
                },
            )
        }
        val rows = if (connected) {
            listOf(
                Preference.PreferenceItem.TextPreference(
                    title = stringResource(MR.strings.torbox_title),
                    subtitle = accountError ?: account?.let { accountLine(context, it) }
                        ?: stringResource(MR.strings.torbox_connected),
                ),
                Preference.PreferenceItem.TextPreference(
                    title = stringResource(MR.strings.torbox_remove),
                    onClick = torBox::disconnect,
                ),
            )
        } else {
            listOf(
                Preference.PreferenceItem.TextPreference(
                    title = stringResource(MR.strings.torbox_add_key),
                    subtitle = stringResource(MR.strings.torbox_add_key_summary),
                    onClick = { adding = true },
                ),
            )
        }
        return listOf(
            Preference.PreferenceGroup(title = stringResource(MR.strings.torbox_title), preferenceItems = rows),
            Preference.PreferenceItem.InfoPreference(stringResource(MR.strings.torbox_about)),
        )
    }

    /** "Pro plan · until 5 Jan 2027". */
    private fun accountLine(context: android.content.Context, account: TorBoxAccount): String {
        val plan = account.planName ?: return context.stringResource(MR.strings.torbox_connected)
        val until = account.premiumExpiresAt?.let {
            runCatching {
                DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM)
                    .format(Instant.parse(it).atZone(ZoneOffset.UTC).toLocalDate())
            }.getOrNull()
        }
        return if (until != null) {
            context.stringResource(MR.strings.torbox_plan_until, plan, until)
        } else {
            context.stringResource(MR.strings.torbox_plan, plan)
        }
    }

    @Composable
    private fun KeyDialog(onDismiss: () -> Unit, onConnect: suspend (String) -> Unit) {
        val scope = rememberCoroutineScope()
        var key by remember { mutableStateOf("") }
        var busy by remember { mutableStateOf(false) }
        var error by remember { mutableStateOf<String?>(null) }
        AlertDialog(
            onDismissRequest = { if (!busy) onDismiss() },
            title = { Text(stringResource(MR.strings.torbox_title)) },
            text = {
                OutlinedTextField(
                    value = key,
                    onValueChange = {
                        key = it
                        error = null
                    },
                    label = { Text(stringResource(MR.strings.torbox_key)) },
                    supportingText = {
                        Text(
                            error ?: stringResource(MR.strings.torbox_add_key_summary),
                            color = if (error !=
                                null
                            ) {
                                MaterialTheme.colorScheme.error
                            } else {
                                MaterialTheme.colorScheme.onSurfaceVariant
                            },
                        )
                    },
                    isError = error != null,
                    singleLine = true,
                    enabled = !busy,
                    visualTransformation = PasswordVisualTransformation(),
                )
            },
            confirmButton = {
                TextButton(
                    enabled = key.isNotBlank() && !busy,
                    onClick = {
                        busy = true
                        scope.launch {
                            try {
                                onConnect(key)
                            } catch (e: CancellationException) {
                                throw e
                            } catch (e: Exception) {
                                error = e.message
                            } finally {
                                busy = false
                            }
                        }
                    },
                ) { Text(stringResource(MR.strings.torbox_connect)) }
            },
            dismissButton = {
                TextButton(enabled = !busy, onClick = onDismiss) { Text(stringResource(MR.strings.action_cancel)) }
            },
        )
    }
}
