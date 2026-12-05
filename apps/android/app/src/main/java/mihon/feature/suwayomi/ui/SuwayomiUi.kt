package mihon.feature.suwayomi.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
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
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.util.Screen
import eu.kanade.tachiyomi.ui.browse.source.browse.BrowseSourceScreen
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.jellyfin.ui.SheetButton
import mihon.feature.media.jellyfin.ui.SheetField
import mihon.feature.media.ui.mediaErrorMessage
import mihon.feature.suwayomi.SuwayomiExtension
import mihon.feature.suwayomi.SuwayomiRules
import mihon.feature.suwayomi.SuwayomiServerRecord
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.ArrowOutward
import mihon.icons.materialsymbols.rounded.Autorenew
import mihon.icons.materialsymbols.rounded.Delete
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.GroupedSectionHeader
import tachiyomi.presentation.core.theme.IosColors
import tachiyomi.presentation.core.theme.groupedRow

const val SUWAYOMI_GUIDE_URL = "https://yorin.app/guides/suwayomi"

/** Sources › Your servers & folders: the Suwayomi servers; a tap opens one, the bin removes it. Nothing when none. */
@Composable
fun SuwayomiServersSection() {
    val navigator = LocalNavigator.currentOrThrow
    val servers = LocalContext.current.appGraph.suwayomiServers
    val list by servers.servers.collectAsState()
    var removing by remember { mutableStateOf<SuwayomiServerRecord?>(null) }
    if (list.isEmpty()) return
    GroupedSection(header = stringResource(MR.strings.suwayomi_servers)) {
        list.forEachIndexed { index, server ->
            if (index > 0) GroupedDivider()
            GroupedRow(
                title = server.name,
                subtitle = server.subtitle,
                trailing = {
                    IconButton(onClick = { removing = server }) {
                        Icon(
                            MaterialSymbols.Rounded.Delete,
                            contentDescription = stringResource(MR.strings.jellyfin_remove),
                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                },
                chevron = false,
                onClick = { navigator.push(SuwayomiServerScreen(server.serverId)) },
            )
        }
    }
    removing?.let { server ->
        AlertDialog(
            onDismissRequest = { removing = null },
            title = { Text(stringResource(MR.strings.jellyfin_remove_title, server.name)) },
            text = { Text(stringResource(MR.strings.suwayomi_remove_message)) },
            confirmButton = {
                TextButton(
                    onClick = {
                        servers.remove(server.serverId)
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

/** The Suwayomi part of Add server: name, address, optional login, Test connection and Add server. */
@Composable
fun SuwayomiAddForm(onAdded: () -> Unit) {
    val context = LocalContext.current
    val servers = context.appGraph.suwayomiServers
    val uriHandler = LocalUriHandler.current
    val scope = rememberCoroutineScope()
    var name by remember { mutableStateOf("") }
    var address by remember { mutableStateOf("") }
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var connected by remember { mutableStateOf<String?>(null) }

    fun run(block: suspend () -> Unit) {
        if (busy || address.isBlank()) return
        busy = true
        error = null
        connected = null
        scope.launch {
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error = mediaErrorMessage(context, e)
            }
            busy = false
        }
    }

    Text(
        stringResource(MR.strings.suwayomi_hint),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
    Text(
        stringResource(MR.strings.suwayomi_guide),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.primary,
        modifier = Modifier
            .clickable(role = Role.Button) { uriHandler.openUri(SUWAYOMI_GUIDE_URL) }
            .padding(bottom = 2.dp),
    )
    SheetField(name, { name = it }, stringResource(MR.strings.suwayomi_name_optional), KeyboardType.Text)
    SheetField(address, { address = it }, stringResource(MR.strings.jellyfin_address), KeyboardType.Uri)
    SheetField(username, { username = it }, stringResource(MR.strings.shares_username_optional), KeyboardType.Text)
    SheetField(
        password,
        { password = it },
        stringResource(MR.strings.suwayomi_password_optional),
        KeyboardType.Password,
        ImeAction.Go,
        onGo = { run { servers.add(name, address, username, password).also { onAdded() } } },
    )
    error?.let { Text(it, color = IosColors.Red, style = MaterialTheme.typography.bodySmall) }
    connected?.let { Text(it, color = IosColors.Green, style = MaterialTheme.typography.bodySmall) }
    Spacer(Modifier.height(4.dp))
    TextButton(
        onClick = {
            run {
                val about = servers.test(address, username, password)
                connected = context.stringResource(MR.strings.suwayomi_connected, about.name, about.version)
            }
        },
        enabled = !busy && address.isNotBlank(),
    ) { Text(stringResource(MR.strings.suwayomi_test)) }
    SheetButton(
        text = stringResource(MR.strings.jellyfin_add_server),
        enabled = !busy && address.isNotBlank(),
        busy = busy,
        onClick = { run { servers.add(name, address, username, password).also { onAdded() } } },
    )
}

/**
 * One Suwayomi server: its sources (each opens the normal source page), its extensions (install, update and remove on
 * the server, then the sources are read again) and its web page.
 */
class SuwayomiServerScreen(private val serverId: Long) : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val uriHandler = LocalUriHandler.current
        val servers = context.appGraph.suwayomiServers
        val list by servers.servers.collectAsState()
        val record = list.firstOrNull { it.serverId == serverId }
        val scope = rememberCoroutineScope()
        var extensions by remember { mutableStateOf<List<SuwayomiExtension>?>(null) }
        var error by remember { mutableStateOf<String?>(null) }
        var working by remember { mutableStateOf<String?>(null) }

        suspend fun guarded(block: suspend () -> Unit) {
            try {
                error = null
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error = mediaErrorMessage(context, e)
            }
        }

        LaunchedEffect(serverId) {
            if (servers.record(serverId) == null) return@LaunchedEffect
            guarded {
                servers.refreshSources(serverId)
                extensions = servers.client(serverId).extensions()
            }
        }

        fun change(extension: SuwayomiExtension, install: Boolean, update: Boolean, uninstall: Boolean) {
            if (working != null) return
            working = extension.pkgName
            scope.launch {
                guarded {
                    val api = servers.client(serverId)
                    api.updateExtension(extension.pkgName, install, update, uninstall)
                    extensions = api.extensions()
                    servers.refreshSources(serverId)
                }
                working = null
            }
        }

        Scaffold(
            topBar = { AppBar(title = record?.name.orEmpty(), navigateUp = navigator::pop) },
        ) { padding ->
            if (record == null) {
                EmptyScreen(stringResource(MR.strings.suwayomi_removed), modifier = Modifier.padding(padding))
                return@Scaffold
            }
            LazyColumn(
                contentPadding = PaddingValues(bottom = 32.dp),
                modifier = Modifier.fillMaxSize().padding(padding),
            ) {
                error?.let { message ->
                    item(key = "error") {
                        Text(
                            message,
                            color = IosColors.Red,
                            style = MaterialTheme.typography.bodySmall,
                            modifier = Modifier.padding(horizontal = 32.dp, vertical = 8.dp),
                        )
                    }
                }
                item(key = "sources") {
                    GroupedSection(
                        header = stringResource(MR.strings.suwayomi_sources),
                        footer = stringResource(MR.strings.suwayomi_no_sources).takeIf { record.sources.isEmpty() },
                    ) {
                        record.sources.forEachIndexed { index, source ->
                            if (index > 0) GroupedDivider()
                            val sourceId = SuwayomiRules.sourceId(record.serverId, source.id)
                            GroupedRow(
                                title = source.name,
                                subtitle = source.lang.uppercase(),
                                onClick = { navigator.push(BrowseSourceScreen(sourceId, null)) },
                            )
                        }
                    }
                }
                // A server's extension list runs to a thousand or more: one lazy item each, never one big section
                // (composing them all at once froze opening and leaving this page).
                item(key = "extensionsHeader") { GroupedSectionHeader(stringResource(MR.strings.suwayomi_extensions)) }
                val current = extensions
                val rows = 1 + (current?.size ?: 1)
                item(key = "checkExtensions") {
                    Box(Modifier.groupedRow(0, rows)) {
                        GroupedRow(
                            title = stringResource(MR.strings.suwayomi_check_extensions),
                            icon = MaterialSymbols.Rounded.Autorenew,
                            chevron = false,
                            onClick = {
                                if (working == null) {
                                    working = ""
                                    scope.launch {
                                        guarded { extensions = servers.client(serverId).fetchExtensions() }
                                        working = null
                                    }
                                }
                            },
                        )
                    }
                }
                if (current == null) {
                    item(key = "extensionsLoading") {
                        Column(Modifier.groupedRow(1, rows)) {
                            GroupedDivider()
                            CircularProgressIndicator(
                                Modifier.padding(16.dp).size(22.dp),
                                strokeWidth = 2.dp,
                            )
                        }
                    }
                }
                itemsIndexed(current.orEmpty(), key = { _, it -> "ext:" + it.pkgName }) { index, extension ->
                    Column(Modifier.groupedRow(index + 1, rows)) {
                        GroupedDivider()
                        ExtensionRow(
                            extension = extension,
                            busy = working == extension.pkgName,
                            onInstall = { change(extension, true, false, false) },
                            onUpdate = { change(extension, false, true, false) },
                            onRemove = { change(extension, false, false, true) },
                        )
                    }
                }
                item(key = "web") {
                    GroupedSection(Modifier.padding(top = 24.dp)) {
                        GroupedRow(
                            title = stringResource(MR.strings.suwayomi_open_web),
                            icon = MaterialSymbols.Rounded.ArrowOutward,
                            chevron = false,
                            onClick = { uriHandler.openUri(record.url) },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun ExtensionRow(
    extension: SuwayomiExtension,
    busy: Boolean,
    onInstall: () -> Unit,
    onUpdate: () -> Unit,
    onRemove: () -> Unit,
) {
    GroupedRow(
        title = extension.name,
        subtitle = listOf(extension.lang.uppercase(), extension.versionName).filter { it.isNotEmpty() }
            .joinToString(" · "),
        chevron = false,
        trailing = {
            if (busy) {
                CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            } else {
                Column(verticalArrangement = Arrangement.Center) {
                    when {
                        !extension.isInstalled -> TextButton(onClick = onInstall) {
                            Text(stringResource(MR.strings.ext_install))
                        }
                        extension.hasUpdate -> TextButton(onClick = onUpdate) {
                            Text(stringResource(MR.strings.ext_update))
                        }
                        else -> TextButton(onClick = onRemove) {
                            Text(stringResource(MR.strings.ext_uninstall), color = IosColors.Red)
                        }
                    }
                }
            }
        },
    )
}
