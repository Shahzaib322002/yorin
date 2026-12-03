package mihon.feature.media.tracking.tv.ui

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import eu.kanade.presentation.more.settings.Preference
import eu.kanade.tachiyomi.data.track.simkl.SimklDeviceCode
import eu.kanade.tachiyomi.data.track.simkl.SimklRequests
import eu.kanade.tachiyomi.util.system.openInBrowser
import eu.kanade.tachiyomi.util.system.toast
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.tracking.tv.TvTrackers
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Check
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.collectAsState

private val TraktRed = Color(0xFFED1C24)
private val SimklDark = Color(0xFF1C1C1E)

/** Settings › Tracking › Movies & TV: the Trakt and Simkl login rows and the Simkl anime toggle. */
@Composable
fun tvTrackingPreferences(): Preference.PreferenceGroup {
    val context = LocalContext.current
    val trackers = remember { context.appGraph.tvTrackers }
    var dialog by remember { mutableStateOf<TvDialog?>(null) }
    when (dialog) {
        TvDialog.TraktCode -> TraktCodeDialog(trackers) { dialog = null }
        TvDialog.SimklPin -> SimklPinDialog(trackers) { dialog = null }
        null -> Unit
    }
    val simklLoggedIn by remember {
        trackers.simklAccount.loggedInFlow
    }.collectAsState(trackers.simklAccount.isLoggedIn)
    return Preference.PreferenceGroup(
        title = stringResource(MR.strings.tv_tracking_services),
        preferenceItems = listOfNotNull(
            Preference.PreferenceItem.CustomPreference(title = "Trakt") {
                val loggedIn by remember { trackers.traktAccount.loggedInFlow }
                    .collectAsState(trackers.traktAccount.isLoggedIn)
                val username by remember { trackers.traktAccount.username }.collectAsState()
                val scope = rememberCoroutineScope()
                TvTrackerRow(
                    name = "Trakt",
                    initials = "TR",
                    color = TraktRed,
                    loggedIn = loggedIn,
                    username = username,
                    onLogIn = { context.openInBrowser(trackers.trakt.authorizeUrl(), forceDefaultBrowser = true) },
                    onLogOut = { scope.launch { trackers.trakt.logout() } },
                    onSecondary = if (loggedIn) null else ({ dialog = TvDialog.TraktCode }),
                    secondaryLabel = stringResource(MR.strings.tv_trakt_manual),
                )
            },
            Preference.PreferenceItem.CustomPreference(title = "Simkl") {
                val username by remember { trackers.simklAccount.username }.collectAsState()
                TvTrackerRow(
                    name = "Simkl",
                    initials = "S",
                    color = SimklDark,
                    loggedIn = simklLoggedIn,
                    username = username,
                    onLogIn = { dialog = TvDialog.SimklPin },
                    onLogOut = { trackers.simkl.logout() },
                )
            },
            Preference.PreferenceItem.InfoPreference(stringResource(MR.strings.tv_tracking_info)),
        ),
    )
}

private enum class TvDialog { TraktCode, SimklPin }

/** A login row in the tracker list's look, with the service's initials as its logo. */
@Composable
private fun TvTrackerRow(
    name: String,
    initials: String,
    color: Color,
    loggedIn: Boolean,
    username: String,
    onLogIn: () -> Unit,
    onLogOut: () -> Unit,
    onSecondary: (() -> Unit)? = null,
    secondaryLabel: String? = null,
) {
    Column(Modifier.fillMaxWidth()) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .fillMaxWidth()
                .clickable { if (loggedIn) onLogOut() else onLogIn() }
                .padding(horizontal = 16.dp, vertical = 8.dp),
        ) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(48.dp)
                    .background(color, MaterialTheme.shapes.medium),
            ) {
                Text(initials, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 17.sp)
            }
            Column(Modifier.weight(1f).padding(horizontal = 16.dp)) {
                Text(name, style = MaterialTheme.typography.bodyLarge)
                val subtitle = when {
                    loggedIn && username.isNotBlank() -> stringResource(MR.strings.tv_tracking_logged_in_as, username)
                    loggedIn -> stringResource(MR.strings.tv_tracking_logged_in)
                    else -> stringResource(MR.strings.tv_tracking_log_in)
                }
                Text(
                    subtitle,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (loggedIn) {
                Icon(
                    imageVector = MaterialSymbols.Rounded.Check,
                    contentDescription = stringResource(MR.strings.login_success),
                    tint = Color(0xFF4CAF50),
                    modifier = Modifier.padding(4.dp).size(28.dp),
                )
            }
        }
        if (onSecondary != null && secondaryLabel != null) {
            TextButton(onClick = onSecondary, modifier = Modifier.padding(start = 72.dp)) { Text(secondaryLabel) }
        }
    }
}

/** The manual Trakt login: opens the authorize page with the out-of-band redirect, then takes the pasted code. */
@Composable
private fun TraktCodeDialog(trackers: TvTrackers, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var code by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(MR.strings.tv_trakt_code_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(MR.strings.tv_trakt_code_message))
                TextButton(
                    onClick = {
                        context.openInBrowser(trackers.trakt.authorizeUrl(oob = true), forceDefaultBrowser = true)
                    },
                ) { Text(stringResource(MR.strings.tv_trakt_open_code_page)) }
                OutlinedTextField(
                    value = code,
                    onValueChange = { code = it },
                    singleLine = true,
                    label = { Text(stringResource(MR.strings.tv_trakt_code_hint)) },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        },
        confirmButton = {
            Button(
                enabled = code.isNotBlank() && !busy,
                onClick = {
                    busy = true
                    scope.launch {
                        val result = runCatching { trackers.trakt.login(code, state = null) }
                        busy = false
                        result.onSuccess {
                            context.toast(MR.strings.login_success)
                            onDismiss()
                        }.onFailure { context.loginFailed(it) }
                    }
                },
            ) {
                if (busy) {
                    CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                } else {
                    Text(stringResource(MR.strings.login))
                }
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(MR.strings.action_cancel)) } },
    )
}

/**
 * Simkl's OAuth 2.0 device login: shows the code, opens simkl.com/pin with it prefilled and polls until the user
 * approves it.
 */
@Composable
private fun SimklPinDialog(trackers: TvTrackers, onDismiss: () -> Unit) {
    val context = LocalContext.current
    var pin by remember { mutableStateOf<SimklDeviceCode?>(null) }
    var expired by remember { mutableStateOf(false) }
    var attempt by remember { mutableStateOf(0) }
    LaunchedEffect(attempt) {
        expired = false
        pin = null
        val current = try {
            trackers.simkl.requestDeviceCode()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            context.loginFailed(e)
            onDismiss()
            return@LaunchedEffect
        }
        pin = current
        val deadline = System.currentTimeMillis() + current.expiresIn * 1000L
        var interval = current.interval.coerceAtLeast(5)
        while (System.currentTimeMillis() < deadline) {
            delay(interval * 1000L)
            val result = try {
                trackers.simkl.pollDeviceCode(current.deviceCode)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                continue
            }
            when (result) {
                is SimklRequests.PollResult.Token -> {
                    context.toast(MR.strings.login_success)
                    onDismiss()
                    return@LaunchedEffect
                }
                SimklRequests.PollResult.Denied -> {
                    context.toast(MR.strings.tv_simkl_pin_denied)
                    onDismiss()
                    return@LaunchedEffect
                }
                SimklRequests.PollResult.Expired -> break
                SimklRequests.PollResult.SlowDown -> interval += 5
                SimklRequests.PollResult.Pending -> Unit
            }
        }
        expired = true
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(MR.strings.tv_simkl_pin_title)) },
        text = {
            Column(
                verticalArrangement = Arrangement.spacedBy(12.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                val current = pin
                when {
                    expired -> Text(stringResource(MR.strings.tv_simkl_pin_expired))
                    current == null -> CircularProgressIndicator(Modifier.size(28.dp))
                    else -> {
                        Text(stringResource(MR.strings.tv_simkl_pin_message))
                        SelectionContainer {
                            Text(
                                current.userCode,
                                fontFamily = FontFamily.Monospace,
                                fontWeight = FontWeight.Bold,
                                fontSize = 32.sp,
                                letterSpacing = 4.sp,
                            )
                        }
                    }
                }
            }
        },
        confirmButton = {
            val current = pin
            if (expired) {
                TextButton(onClick = { attempt++ }) { Text(stringResource(MR.strings.action_retry)) }
            } else if (current != null) {
                TextButton(onClick = { context.openInBrowser(current.verificationUrl, forceDefaultBrowser = true) }) {
                    Text(stringResource(MR.strings.tv_simkl_pin_open))
                }
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(MR.strings.action_cancel)) } },
    )
}

private fun Context.loginFailed(error: Throwable) {
    toast(stringResource(MR.strings.tv_login_failed, error.message ?: error::class.simpleName.orEmpty()))
}
