package mihon.feature.media.ui.library

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.core.screen.Screen
import cafe.adriel.voyager.navigator.Navigator
import mihon.app.di.appGraph
import mihon.feature.media.jellyfin.ServerKind
import mihon.feature.media.jellyfin.ui.MediaServerScreen
import mihon.feature.media.servers.ServerStatus
import mihon.feature.media.shares.ShareKind
import mihon.feature.media.shares.ui.ShareFolderScreen
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import mihon.icons.materialsymbols.rounded.Dns
import mihon.icons.materialsymbols.rounded.FolderShared
import mihon.icons.materialsymbols.rounded.Lan
import tachiyomi.core.common.i18n.pluralStringResource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSectionHeader
import tachiyomi.presentation.core.theme.IosColors
import tachiyomi.presentation.core.theme.SettingsIcon
import tachiyomi.presentation.core.theme.card
import java.text.NumberFormat

/** Every server and shared folder with its status; asks Jellyfin and Emby servers for their counts once. */
@Composable
fun rememberLibraryServers(): List<LibraryServer> {
    val graph = LocalContext.current.appGraph
    val jellyfin = graph.jellyfinServers
    val shares = graph.shares
    val servers by jellyfin.servers.collectAsState()
    val folders by shares.shares.collectAsState()
    val health by jellyfin.health.states.collectAsState()
    LaunchedEffect(servers) { servers.forEach { jellyfin.loadCounts(it.sourceId) } }
    return remember(servers, folders, health) {
        servers.map {
            LibraryServer(
                sourceId = it.sourceId,
                name = it.name,
                type = if (it.serverKind == ServerKind.EMBY) ServerType.EMBY else ServerType.JELLYFIN,
                status = LibraryServers.status(jellyfin.isSignedIn(it.sourceId), health[it.sourceId]),
            )
        } + folders.map {
            LibraryServer(
                sourceId = it.sourceId,
                name = it.name,
                type = if (it.shareKind == ShareKind.SMB) ServerType.SMB else ServerType.WEBDAV,
                status = LibraryServers.status(shares.hasPassword(it), health[it.sourceId]),
            )
        }
    }
}

/** A server's page: Home rows, libraries and search; a share's top folder. */
fun Navigator.openServer(server: LibraryServer) = push(server.screen())

fun LibraryServer.screen(): Screen = when (type) {
    ServerType.JELLYFIN, ServerType.EMBY -> MediaServerScreen(sourceId)
    ServerType.WEBDAV, ServerType.SMB -> ShareFolderScreen(sourceId, "/")
}

val ServerType.icon: ImageVector
    get() = when (this) {
        ServerType.JELLYFIN, ServerType.EMBY -> MaterialSymbols.Rounded.Dns
        ServerType.WEBDAV -> MaterialSymbols.Rounded.FolderShared
        ServerType.SMB -> MaterialSymbols.Rounded.Lan
    }

val ServerType.color: Color
    get() = when (this) {
        ServerType.JELLYFIN -> IosColors.Purple
        ServerType.EMBY -> IosColors.Green
        ServerType.WEBDAV -> IosColors.Blue
        ServerType.SMB -> IosColors.Teal
    }

@Composable
fun serverStatusText(status: ServerStatus): String {
    val context = LocalContext.current
    val signedIn = stringResource(MR.strings.library_server_signed_in)
    val signedOut = stringResource(MR.strings.library_server_signed_out)
    val unreachable = stringResource(MR.strings.library_server_unreachable)
    return remember(status, signedIn) {
        val number = NumberFormat.getIntegerInstance()
        val texts = ServerStatusTexts(
            signedIn = signedIn,
            signedOut = signedOut,
            unreachable = unreachable,
            movies = { context.pluralStringResource(MR.plurals.library_server_movies, it, number.format(it)) },
            shows = { context.pluralStringResource(MR.plurals.library_server_shows, it, number.format(it)) },
        )
        LibraryServers.statusText(status, texts)
    }
}

/** Library › "Your servers": one card per server and share, then "Add server". */
@Composable
fun YourServersRow(servers: List<LibraryServer>, onOpen: (LibraryServer) -> Unit, onAdd: () -> Unit) {
    Column(Modifier.padding(bottom = 4.dp)) {
        GroupedSectionHeader(stringResource(MR.strings.library_your_servers))
        LazyRow(
            contentPadding = PaddingValues(horizontal = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            items(servers, key = { it.sourceId }) { server ->
                val status = serverStatusText(server.status)
                ServerCard(
                    icon = server.type.icon,
                    color = server.type.color,
                    title = server.name,
                    subtitle = status,
                    subtitleColor = when (server.status) {
                        is ServerStatus.SignedIn -> MaterialTheme.colorScheme.onSurfaceVariant
                        ServerStatus.SignedOut -> IosColors.Orange
                        ServerStatus.Unreachable -> IosColors.Red
                    },
                    onClick = { onOpen(server) },
                )
            }
            item(key = "add") {
                ServerCard(
                    icon = MaterialSymbols.Rounded.Add,
                    color = MaterialTheme.colorScheme.primary,
                    title = stringResource(MR.strings.jellyfin_add_server),
                    subtitle = null,
                    subtitleColor = Color.Unspecified,
                    onClick = onAdd,
                )
            }
        }
    }
}

@Composable
private fun ServerCard(
    icon: ImageVector,
    color: Color,
    title: String,
    subtitle: String?,
    subtitleColor: Color,
    onClick: () -> Unit,
) {
    val haptic = LocalHapticFeedback.current
    Row(
        modifier = Modifier
            .width(if (subtitle == null) 160.dp else 220.dp)
            .heightIn(min = 60.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(MaterialTheme.colorScheme.card)
            .clickable(role = Role.Button) {
                haptic.performHapticFeedback(HapticFeedbackType.ContextClick)
                onClick()
            }
            .semantics(mergeDescendants = true) {}
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        SettingsIcon(icon, color, size = 32.dp)
        Column {
            Text(
                title,
                style = MaterialTheme.typography.titleSmall,
                color = if (subtitle ==
                    null
                ) {
                    MaterialTheme.colorScheme.primary
                } else {
                    MaterialTheme.colorScheme.onSurface
                },
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (subtitle != null) {
                Text(
                    subtitle,
                    style = MaterialTheme.typography.bodySmall,
                    color = subtitleColor,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/** Library › source filter capsules: All, Sources & add-ons, then each server by name. */
@Composable
fun SourceFilterCapsules(servers: List<LibraryServer>, selected: SourceFilter, onSelect: (SourceFilter) -> Unit) {
    val haptic = LocalHapticFeedback.current
    val options = listOf(
        SourceFilter.All to stringResource(MR.strings.library_source_all),
        SourceFilter.SourcesAndAddons to stringResource(MR.strings.library_source_addons),
    ) + servers.map { SourceFilter.Server(it.sourceId) to it.name }
    LazyRow(
        contentPadding = PaddingValues(horizontal = 4.dp, vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        items(options, key = { LibraryServers.format(it.first) }) { (filter, label) ->
            val isSelected = filter == selected
            val server = (filter as? SourceFilter.Server)?.let { f ->
                servers.firstOrNull { it.sourceId == f.sourceId }
            }
            Row(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(
                        if (isSelected) {
                            MaterialTheme.colorScheme.onSurface
                        } else {
                            MaterialTheme.colorScheme.surfaceContainerHighest
                        },
                    )
                    .clickable(role = Role.Tab) {
                        haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
                        onSelect(filter)
                    }
                    .semantics { this.selected = isSelected }
                    .padding(horizontal = 12.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                val content = if (isSelected) MaterialTheme.colorScheme.surface else MaterialTheme.colorScheme.onSurface
                if (server != null) Icon(server.type.icon, null, tint = content, modifier = Modifier.size(14.dp))
                Text(label, style = MaterialTheme.typography.labelMedium, color = content, maxLines = 1)
            }
        }
    }
}

/** The poster's corner mark for a title from a server or shared folder. */
@Composable
fun BoxScope.SourceBadge(server: LibraryServer) {
    val description = stringResource(MR.strings.library_source_badge, server.name)
    Icon(
        server.type.icon,
        contentDescription = null,
        tint = Color.White,
        modifier = Modifier
            .align(Alignment.TopStart)
            .padding(5.dp)
            .clip(CircleShape)
            .background(server.type.color.copy(alpha = 0.9f))
            .padding(3.dp)
            .size(12.dp)
            .semantics { contentDescription = description },
    )
}
