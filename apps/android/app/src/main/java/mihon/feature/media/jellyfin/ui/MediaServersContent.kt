package mihon.feature.media.jellyfin.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import eu.kanade.presentation.components.AdaptiveSheet
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.jellyfin.JellyfinException
import mihon.feature.media.jellyfin.ServerRecord
import mihon.feature.media.shares.ShareException
import mihon.feature.media.shares.ShareKind
import mihon.feature.media.shares.ui.MediaSharesSection
import mihon.feature.media.ui.mediaErrorMessage
import mihon.feature.suwayomi.ui.SuwayomiAddForm
import mihon.feature.suwayomi.ui.SuwayomiServersSection
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import mihon.icons.materialsymbols.rounded.Delete
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.SegmentedPicker
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.GroupedSectionFooter
import tachiyomi.presentation.core.theme.IosColors

/** Extensions & Add-ons › Servers: "Add server" on top, then the servers and shared folders; a tap browses one. */
@Composable
fun MediaServersContent(startAdding: Boolean = false) {
    val navigator = LocalNavigator.currentOrThrow
    val servers = LocalContext.current.appGraph.jellyfinServers
    val list by servers.servers.collectAsState()
    val shares by LocalContext.current.appGraph.shares.shares.collectAsState()
    val suwayomi by LocalContext.current.appGraph.suwayomiServers.servers.collectAsState()
    var adding by rememberSaveable { mutableStateOf(startAdding) }
    var removing by remember { mutableStateOf<ServerRecord?>(null) }

    LazyColumn(contentPadding = PaddingValues(bottom = 32.dp), modifier = Modifier.fillMaxSize()) {
        item(key = "add") { AddServerButton { adding = true } }
        if (list.isNotEmpty()) {
            item(key = "servers") {
                GroupedSection(header = stringResource(MR.strings.media_segment_servers)) {
                    list.forEachIndexed { index, server ->
                        if (index > 0) GroupedDivider()
                        ServerRow(
                            server = server,
                            signedIn = servers.isSignedIn(server.sourceId),
                            onClick = { navigator.push(MediaServerScreen(server.sourceId)) },
                            trailing = {
                                IconButton(onClick = { removing = server }) {
                                    Icon(
                                        MaterialSymbols.Rounded.Delete,
                                        contentDescription = stringResource(MR.strings.jellyfin_remove),
                                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                            },
                        )
                    }
                }
            }
        }
        item(key = "shares") { MediaSharesSection() }
        item(key = "suwayomi") { SuwayomiServersSection() }
        item(key = "footer") {
            val footer = if (list.isEmpty() && shares.isEmpty() && suwayomi.isEmpty()) {
                MR.strings.jellyfin_no_servers_description
            } else {
                MR.strings.jellyfin_servers_footer
            }
            GroupedSectionFooter(stringResource(footer))
        }
    }

    if (adding) AddServerSheet(onDismissRequest = { adding = false })
    removing?.let { server ->
        AlertDialog(
            onDismissRequest = { removing = null },
            title = { Text(stringResource(MR.strings.jellyfin_remove_title, server.name)) },
            text = { Text(stringResource(MR.strings.jellyfin_remove_message)) },
            confirmButton = {
                TextButton(
                    onClick = {
                        servers.remove(server.sourceId)
                        removing = null
                    },
                ) { Text(stringResource(MR.strings.jellyfin_remove), color = IosColors.Red) }
            },
            dismissButton = {
                TextButton(onClick = { removing = null }) { Text(stringResource(MR.strings.action_cancel)) }
            },
        )
    }
}

@Composable
private fun ServerRow(
    server: ServerRecord,
    signedIn: Boolean,
    trailing: (@Composable () -> Unit)? = null,
    onClick: () -> Unit,
) {
    GroupedRow(
        title = server.name,
        subtitle = if (signedIn) {
            listOf(server.serverKind.displayName, server.host, server.userName).joinToString(" · ")
        } else {
            stringResource(MR.strings.jellyfin_signed_out)
        },
        trailing = trailing,
        chevron = trailing == null,
        onClick = onClick,
    )
}

@Composable
private fun AddServerButton(onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .padding(start = 16.dp, end = 16.dp, top = 8.dp)
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(MaterialTheme.colorScheme.primary.copy(alpha = 0.12f))
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
    ) {
        Icon(
            MaterialSymbols.Rounded.Add,
            null,
            tint = MaterialTheme.colorScheme.primary,
            modifier = Modifier.size(20.dp),
        )
        Spacer(Modifier.width(6.dp))
        Text(
            stringResource(MR.strings.jellyfin_add_server),
            style = MaterialTheme.typography.titleSmall,
            color = MaterialTheme.colorScheme.primary,
        )
    }
}

/** [AddServerSheet]'s Suwayomi tab. */
const val SERVER_KIND_SUWAYOMI = 3

/**
 * Jellyfin / Emby: server address, username, password, Sign in (the password lives only in this sheet). WebDAV / SMB:
 * folder address and an optional account, checked by listing the folder (the password goes to encrypted storage).
 * Suwayomi: [SuwayomiAddForm].
 */
@Composable
fun AddServerSheet(onDismissRequest: () -> Unit, startKind: Int = 0) {
    val context = LocalContext.current
    val servers = context.appGraph.jellyfinServers
    val shares = context.appGraph.shares
    val scope = rememberCoroutineScope()
    // 0 Jellyfin / Emby, 1 WebDAV, 2 SMB, 3 Suwayomi.
    var kind by rememberSaveable { mutableStateOf(startKind) }
    var address by remember { mutableStateOf("") }
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    fun signIn() {
        if (busy || address.isBlank() || (kind == 0 && username.isBlank())) return
        busy = true
        error = null
        scope.launch {
            try {
                when (kind) {
                    0 -> servers.add(address, username, password)
                    1 -> shares.add(ShareKind.WEBDAV, address, username, password)
                    else -> shares.add(ShareKind.SMB, address, username, password)
                }
                onDismissRequest()
            } catch (e: CancellationException) {
                throw e
            } catch (e: JellyfinException) {
                error = e.message
            } catch (e: ShareException) {
                error = e.message
            } catch (e: Exception) {
                error = mediaErrorMessage(context, e)
            }
            busy = false
        }
    }

    AdaptiveSheet(onDismissRequest = onDismissRequest) {
        Column(
            Modifier
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(stringResource(MR.strings.jellyfin_add_server), style = MaterialTheme.typography.titleLarge)
            SegmentedPicker(
                options = listOf(
                    stringResource(MR.strings.shares_kind_jellyfin),
                    stringResource(MR.strings.shares_kind_webdav),
                    stringResource(MR.strings.shares_kind_smb),
                    stringResource(MR.strings.shares_kind_suwayomi),
                ),
                selectedIndex = kind,
                onSelect = { kind = it },
            )
            if (kind == SERVER_KIND_SUWAYOMI) {
                SuwayomiAddForm(onAdded = onDismissRequest)
                return@Column
            }
            Text(
                stringResource(
                    when (kind) {
                        0 -> MR.strings.jellyfin_add_hint
                        1 -> MR.strings.shares_webdav_hint
                        else -> MR.strings.shares_smb_hint
                    },
                ),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            SheetField(
                address,
                { address = it },
                stringResource(if (kind == 0) MR.strings.jellyfin_address else MR.strings.shares_address),
                KeyboardType.Uri,
            )
            SheetField(
                username,
                { username = it },
                stringResource(if (kind == 0) MR.strings.jellyfin_username else MR.strings.shares_username_optional),
                KeyboardType.Text,
            )
            SheetField(
                password,
                { password = it },
                stringResource(MR.strings.jellyfin_password),
                KeyboardType.Password,
                ImeAction.Go,
                onGo = ::signIn,
            )
            error?.let {
                Text(it, color = IosColors.Red, style = MaterialTheme.typography.bodySmall)
            }
            Spacer(Modifier.height(4.dp))
            SheetButton(
                text = stringResource(if (kind == 0) MR.strings.jellyfin_sign_in else MR.strings.shares_add),
                enabled = !busy && address.isNotBlank() && (kind != 0 || username.isNotBlank()),
                busy = busy,
                onClick = ::signIn,
            )
        }
    }
}

/** The add sheet's full-width primary button. */
@Composable
internal fun SheetButton(text: String, enabled: Boolean, busy: Boolean, onClick: () -> Unit) {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(48.dp)
            .clip(CircleShape)
            .background(MaterialTheme.colorScheme.primary.copy(alpha = if (enabled) 1f else 0.4f))
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        if (busy) {
            CircularProgressIndicator(
                Modifier.size(22.dp),
                strokeWidth = 2.dp,
                color = MaterialTheme.colorScheme.onPrimary,
            )
        } else {
            Text(
                text,
                style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.onPrimary,
            )
        }
    }
}

@Composable
internal fun SheetField(
    value: String,
    onChange: (String) -> Unit,
    placeholder: String,
    type: KeyboardType,
    action: ImeAction = ImeAction.Next,
    onGo: () -> Unit = {},
) {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.07f))
            .heightIn(min = 48.dp)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        contentAlignment = Alignment.CenterStart,
    ) {
        if (value.isEmpty()) {
            Text(
                placeholder,
                style = MaterialTheme.typography.bodyLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f),
            )
        }
        BasicTextField(
            value = value,
            onValueChange = onChange,
            singleLine = true,
            textStyle = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface),
            cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
            visualTransformation = if (type == KeyboardType.Password) {
                PasswordVisualTransformation()
            } else {
                VisualTransformation.None
            },
            keyboardOptions = KeyboardOptions(keyboardType = type, imeAction = action, autoCorrectEnabled = false),
            keyboardActions = KeyboardActions(onGo = { onGo() }),
            modifier = Modifier.fillMaxWidth(),
        )
    }
}
