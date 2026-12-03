package mihon.feature.account

import android.text.format.DateUtils
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import coil3.compose.AsyncImage
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.util.Screen
import eu.kanade.tachiyomi.util.system.copyToClipboard
import eu.kanade.tachiyomi.util.system.toast
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.ContentCopy
import mihon.icons.materialsymbols.rounded.Delete
import mihon.icons.materialsymbols.rounded.Download
import mihon.icons.materialsymbols.rounded.Group
import mihon.icons.materialsymbols.rounded.Mobile
import mihon.icons.materialsymbols.rounded.Person
import mihon.icons.materialsymbols.rounded.Sync
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.GroupedSwitchRow
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.util.collectAsState
import yorin.account.AuthLinks
import yorin.account.BetaStatus
import yorin.account.Device
import yorin.account.Provider
import yorin.account.Redeem

/** Settings › Yorin account: the beta switch, sign-in, and the signed-in account with sync and friends. */
object AccountSettingsScreen : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val account = remember { context.appGraph.yorinAccount }
        val enabled by account.preferences.enabled.collectAsState()
        val state by account.state.collectAsState()

        Scaffold(
            topBar = { AppBar(title = stringResource(MR.strings.account_title), navigateUp = navigator::pop) },
        ) { padding ->
            Column(
                Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(vertical = 16.dp),
                verticalArrangement = Arrangement.spacedBy(20.dp),
            ) {
                if (!account.available) {
                    // Reached from What's new in a build without an account backend: say so, offer nothing.
                    GroupedSection(footer = stringResource(MR.strings.account_not_configured)) {
                        GroupedSwitchRow(
                            title = stringResource(MR.strings.account_beta),
                            checked = false,
                            onCheckedChange = {},
                        )
                    }
                    return@Column
                }
                GroupedSection(footer = stringResource(MR.strings.account_beta_summary)) {
                    GroupedSwitchRow(
                        title = stringResource(MR.strings.account_beta),
                        checked = enabled,
                        onCheckedChange = { on ->
                            account.preferences.enabled.set(on)
                            if (on) account.requestSync()
                        },
                    )
                }
                if (enabled) {
                    if (state.signedIn) SignedIn(account, state) else SignedOut(account)
                }
            }
        }
    }
}

@Composable
private fun SignedOut(account: YorinAccount) {
    val context = LocalContext.current
    val navigator = LocalNavigator.currentOrThrow
    if (account.isTv) {
        // A TV signs in only with a phone: there is no browser to sign in with.
        GroupedSection(header = stringResource(MR.strings.account_tv_sign_in)) {
            Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
                QrSignInContent(onSignedIn = {})
            }
        }
        return
    }
    GroupedSection(
        header = stringResource(MR.strings.account_sign_in_header),
        footer = stringResource(MR.strings.account_not_synced),
    ) {
        GroupedRow(
            title = stringResource(MR.strings.account_sign_in_google),
            icon = MaterialSymbols.Rounded.Person,
            onClick = { account.signIn(context, Provider.GOOGLE) },
        )
        GroupedDivider()
        GroupedRow(
            title = stringResource(MR.strings.account_sign_in_discord),
            icon = MaterialSymbols.Rounded.Group,
            onClick = { account.signIn(context, Provider.DISCORD) },
        )
        GroupedDivider()
        GroupedRow(
            title = stringResource(MR.strings.account_sign_in_phone),
            icon = MaterialSymbols.Rounded.Mobile,
            onClick = { navigator.push(QrSignInScreen) },
        )
    }
}

@Composable
private fun SignedIn(account: YorinAccount, state: YorinAccount.State) {
    val context = LocalContext.current
    val navigator = LocalNavigator.currentOrThrow
    val scope = rememberCoroutineScope()
    val tv = account.isTv
    var renaming by remember { mutableStateOf(false) }
    var inviting by remember { mutableStateOf(false) }
    var confirmSignOut by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    var removing by remember { mutableStateOf<Device?>(null) }
    var devices by remember { mutableStateOf<List<Device>>(emptyList()) }
    var reloadDevices by remember { mutableIntStateOf(0) }
    val profile = state.profile

    LaunchedEffect(state.userId) { runCatching { account.refreshProfile() } }
    LaunchedEffect(state.userId, reloadDevices, state.lastSync) {
        devices = runCatching { account.devices() }.getOrDefault(devices)
    }

    fun launch(block: suspend () -> Unit) = scope.launch {
        runCatching { block() }.onFailure { context.toast(it.message) }
    }

    val invalidCode = stringResource(MR.strings.account_scan_invalid)
    val scanner = rememberLauncherForActivityResult(ScanContract()) { result ->
        val text = result.contents ?: return@rememberLauncherForActivityResult
        val code = AuthLinks.parseLoginLink(text)
        if (code == null) context.toast(invalidCode) else navigator.push(ApproveLoginScreen(code))
    }
    val exported = stringResource(MR.strings.account_exported)
    val exporter =
        rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
            if (uri != null) launch { account.exportTo(uri).also { context.toast(exported) } }
        }

    GroupedSection {
        Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
            Avatar(state.avatarUrl, state.displayName, 56)
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f)) {
                Text(state.displayName, style = MaterialTheme.typography.titleMedium)
                state.session?.email?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
        if (!tv) {
            GroupedDivider(startInset = 16.dp)
            GroupedRow(
                title = stringResource(MR.strings.account_name),
                value = profile?.displayName,
                onClick = { renaming = true }.takeIf { profile != null },
            )
            val copied = stringResource(MR.strings.account_friend_code_copied)
            if (!profile?.friendCode.isNullOrEmpty()) {
                GroupedDivider(startInset = 16.dp)
                GroupedRow(
                    title = stringResource(MR.strings.account_friend_code),
                    value = profile!!.friendCode,
                    chevron = false,
                    trailing = {
                        androidx.compose.material3.Icon(
                            MaterialSymbols.Rounded.ContentCopy,
                            contentDescription = null,
                            modifier = Modifier.padding(start = 8.dp).size(20.dp),
                            tint = MaterialTheme.colorScheme.primary,
                        )
                    },
                    onClick = {
                        context.copyToClipboard(copied, profile.friendCode)
                        context.toast(copied)
                    },
                )
            }
        }
    }

    if (state.held) {
        GroupedSection(
            header = stringResource(MR.strings.account_beta_header),
            footer = stringResource(MR.strings.account_waitlist_summary),
        ) {
            val blocked = state.beta == BetaStatus.BLOCKED
            GroupedRow(
                title = stringResource(
                    if (blocked) MR.strings.account_beta_blocked else MR.strings.account_waitlist,
                ),
                subtitle = if (state.syncing) {
                    stringResource(MR.strings.account_syncing)
                } else if (blocked) {
                    null
                } else {
                    stringResource(MR.strings.account_waitlist_subtitle)
                },
                icon = MaterialSymbols.Rounded.Sync,
                chevron = false,
                onClick = { if (!state.syncing) scope.launch { runCatching { account.syncNow() } } },
            )
            if (!blocked) {
                GroupedDivider()
                GroupedRow(
                    title = stringResource(MR.strings.account_invite_enter),
                    icon = MaterialSymbols.Rounded.Person,
                    onClick = { inviting = true },
                )
            }
        }
    }

    if (!state.held) {
        GroupedSection(header = stringResource(MR.strings.account_sync_header)) {
            val subtitle = when {
                state.syncing -> stringResource(MR.strings.account_syncing)
                state.syncError != null -> stringResource(MR.strings.account_sync_failed, state.syncError)
                state.lastSync > 0 -> stringResource(
                    MR.strings.account_last_sync,
                    DateUtils.getRelativeTimeSpanString(state.lastSync).toString(),
                )
                else -> stringResource(MR.strings.account_never_synced)
            }
            GroupedRow(
                title = stringResource(MR.strings.account_sync_now),
                subtitle = subtitle,
                icon = MaterialSymbols.Rounded.Sync,
                chevron = false,
                trailing = if (state.syncing) {
                    { CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp) }
                } else {
                    null
                },
                onClick = { if (!state.syncing) scope.launch { runCatching { account.syncNow() } } },
            )
            state.counts?.let { counts ->
                GroupedDivider()
                Text(
                    stringResource(MR.strings.account_counts, counts.library, counts.progress, counts.categories),
                    Modifier.padding(start = 60.dp, end = 16.dp, top = 10.dp, bottom = 10.dp),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (!tv && profile != null) {
                GroupedDivider()
                GroupedSwitchRow(
                    title = stringResource(MR.strings.account_share_activity),
                    subtitle = stringResource(MR.strings.account_share_activity_summary),
                    checked = profile.shareActivity,
                    onCheckedChange = { share -> launch { account.setShareActivity(share) } },
                )
            }
        }
    }

    if (!tv && !state.held) {
        GroupedSection {
            GroupedRow(
                title = stringResource(MR.strings.account_friends),
                subtitle = stringResource(MR.strings.account_friends_summary),
                icon = MaterialSymbols.Rounded.Group,
                onClick = { navigator.push(FriendsScreen) },
            )
            GroupedDivider()
            GroupedRow(
                title = stringResource(MR.strings.account_approve),
                subtitle = stringResource(MR.strings.account_approve_summary),
                icon = MaterialSymbols.Rounded.Mobile,
                onClick = {
                    scanner.launch(
                        ScanOptions()
                            .setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                            .setPrompt("")
                            .setBeepEnabled(false)
                            .setOrientationLocked(false),
                    )
                },
            )
        }
    }

    if (devices.isNotEmpty()) {
        GroupedSection(header = stringResource(MR.strings.account_devices)) {
            val mine = account.device.id.lowercase()
            devices.forEachIndexed { index, device ->
                if (index > 0) GroupedDivider(startInset = 16.dp)
                val seen = DateUtils.getRelativeTimeSpanString(device.lastSeen).toString()
                val thisOne = device.id.lowercase() == mine
                GroupedRow(
                    title = device.name.ifBlank { device.platform },
                    subtitle = if (thisOne) {
                        stringResource(MR.strings.account_this_device)
                    } else {
                        stringResource(MR.strings.account_device_seen, platformName(device.platform), seen)
                    },
                    chevron = false,
                    onClick = { removing = device }.takeIf { !thisOne && !tv },
                )
            }
        }
    }

    GroupedSection(header = stringResource(MR.strings.account_header_data)) {
        if (!tv) {
            GroupedRow(
                title = stringResource(MR.strings.account_export),
                icon = MaterialSymbols.Rounded.Download,
                chevron = false,
                onClick = { exporter.launch("yorin-account.json") },
            )
            GroupedDivider()
        }
        GroupedRow(
            title = stringResource(MR.strings.account_sign_out),
            titleColor = MaterialTheme.colorScheme.primary,
            chevron = false,
            onClick = { confirmSignOut = true },
        )
        if (!tv) {
            GroupedDivider()
            GroupedRow(
                title = stringResource(MR.strings.account_delete),
                icon = MaterialSymbols.Rounded.Delete,
                iconColor = MaterialTheme.colorScheme.error,
                titleColor = MaterialTheme.colorScheme.error,
                chevron = false,
                onClick = { confirmDelete = true },
            )
        }
    }

    if (renaming && profile != null) {
        TextDialog(
            title = stringResource(MR.strings.account_name),
            initial = profile.displayName,
            maxLength = yorin.account.Profile.NAME_MAX,
            onDismiss = { renaming = false },
            onConfirm = { name ->
                renaming = false
                launch { account.rename(name) }
            },
        )
    }
    if (inviting) {
        val messages = mapOf(
            Redeem.APPROVED to stringResource(MR.strings.account_invite_approved),
            Redeem.INVALID to stringResource(MR.strings.account_invite_invalid),
            Redeem.EXPIRED to stringResource(MR.strings.account_invite_expired),
            Redeem.USED_UP to stringResource(MR.strings.account_invite_used_up),
            Redeem.BLOCKED to stringResource(MR.strings.account_beta_blocked),
        )
        TextDialog(
            title = stringResource(MR.strings.account_invite_enter),
            initial = "",
            maxLength = 40,
            onDismiss = { inviting = false },
            onConfirm = { code ->
                inviting = false
                launch { context.toast(messages[account.redeemInvite(code)]) }
            },
        )
    }
    if (confirmSignOut) {
        ConfirmDialog(
            text = stringResource(MR.strings.account_sign_out_confirm),
            confirm = stringResource(MR.strings.account_sign_out),
            onDismiss = { confirmSignOut = false },
            onConfirm = {
                confirmSignOut = false
                launch { account.signOut() }
            },
        )
    }
    removing?.let { device ->
        ConfirmDialog(
            text = stringResource(MR.strings.account_remove_device, device.name),
            confirm = stringResource(MR.strings.action_remove),
            onDismiss = { removing = null },
            onConfirm = {
                removing = null
                launch {
                    account.removeDevice(device.id)
                    reloadDevices++
                }
            },
        )
    }
    if (confirmDelete) {
        val deleted = stringResource(MR.strings.account_deleted)
        DeleteDialog(
            onDismiss = { confirmDelete = false },
            onConfirm = {
                confirmDelete = false
                launch {
                    account.deleteAccount()
                    context.toast(deleted)
                }
            },
        )
    }
}

internal fun platformName(platform: String) = when (platform) {
    "ios" -> "iOS"
    "android" -> "Android"
    "tv" -> "Android TV"
    "desktop" -> "Desktop"
    else -> platform
}

/** The user's picture, or their initial on a tinted circle. */
@Composable
internal fun Avatar(url: String?, name: String, sizeDp: Int) {
    Box(
        Modifier.size(sizeDp.dp).clip(CircleShape).background(MaterialTheme.colorScheme.primaryContainer),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            name.trim().take(1).uppercase(),
            style = if (sizeDp >= 48) MaterialTheme.typography.titleLarge else MaterialTheme.typography.titleSmall,
            color = MaterialTheme.colorScheme.onPrimaryContainer,
        )
        if (url != null) {
            AsyncImage(
                model = url,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        }
    }
}

@Composable
internal fun ConfirmDialog(text: String, confirm: String, onDismiss: () -> Unit, onConfirm: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        text = { Text(text) },
        confirmButton = { TextButton(onClick = onConfirm) { Text(confirm) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(MR.strings.action_cancel)) } },
    )
}

@Composable
private fun TextDialog(
    title: String,
    initial: String,
    maxLength: Int,
    onDismiss: () -> Unit,
    onConfirm: (String) -> Unit,
) {
    var text by remember { mutableStateOf(initial) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            OutlinedTextField(
                value = text,
                onValueChange = { text = it.take(maxLength) },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )
        },
        confirmButton = {
            TextButton(onClick = { onConfirm(text) }, enabled = text.isNotBlank()) {
                Text(stringResource(MR.strings.action_ok))
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(MR.strings.action_cancel)) } },
    )
}

/** Deleting the account asks for DELETE typed out. */
@Composable
private fun DeleteDialog(onDismiss: () -> Unit, onConfirm: () -> Unit) {
    var text by remember { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(MR.strings.account_delete)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(MR.strings.account_delete_confirm))
                OutlinedTextField(
                    value = text,
                    onValueChange = { text = it },
                    singleLine = true,
                    placeholder = { Text("DELETE") },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        },
        confirmButton = {
            TextButton(onClick = onConfirm, enabled = text.trim() == "DELETE") {
                Text(stringResource(MR.strings.account_delete), color = MaterialTheme.colorScheme.error)
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(MR.strings.action_cancel)) } },
    )
}
