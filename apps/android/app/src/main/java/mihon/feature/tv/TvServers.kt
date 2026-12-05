package mihon.feature.tv

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Card
import androidx.tv.material3.CardDefaults
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import mihon.feature.media.servers.ServerStatus
import mihon.feature.media.ui.library.LibraryServer
import mihon.feature.media.ui.library.color
import mihon.feature.media.ui.library.icon
import mihon.feature.media.ui.library.serverStatusText
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.IosColors
import tachiyomi.presentation.core.theme.SettingsIcon

/** TV Library › "Your servers": a focusable card per server and share, then "Add server". */
@Composable
fun TvServersRow(servers: List<LibraryServer>, onOpen: (LibraryServer) -> Unit, onAdd: () -> Unit) {
    val start = LocalTvContentStart.current
    Column(Modifier.padding(top = 10.dp)) {
        Text(
            stringResource(MR.strings.library_your_servers),
            style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.padding(start = start),
        )
        LazyRow(
            modifier = Modifier.focusRestorer(),
            contentPadding = PaddingValues(start = start, end = TvDimens.SafeHorizontal, top = 16.dp, bottom = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(TvDimens.CardGap),
        ) {
            items(servers, key = { it.sourceId }) { server ->
                TvServerCard(
                    icon = server.type.icon,
                    color = server.type.color,
                    title = server.name,
                    subtitle = serverStatusText(server.status),
                    subtitleColor = when (server.status) {
                        is ServerStatus.SignedIn -> MaterialTheme.colorScheme.onSurfaceVariant
                        ServerStatus.SignedOut -> IosColors.Orange
                        ServerStatus.Unreachable -> IosColors.Red
                    },
                    onClick = { onOpen(server) },
                )
            }
            item(key = "add") {
                TvServerCard(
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
private fun TvServerCard(
    icon: ImageVector,
    color: Color,
    title: String,
    subtitle: String?,
    subtitleColor: Color,
    onClick: () -> Unit,
) {
    Card(
        onClick = onClick,
        modifier = Modifier.width(TvDimens.StillWidth).height(84.dp),
        shape = CardDefaults.shape(RoundedCornerShape(12.dp)),
        colors = CardDefaults.colors(containerColor = MaterialTheme.colorScheme.surfaceVariant),
        scale = CardDefaults.scale(focusedScale = 1.06f),
        border = tvFocusBorder(),
        glow = tvFocusGlow(color),
    ) {
        Row(
            Modifier.padding(horizontal = 16.dp).height(84.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            SettingsIcon(icon, color, size = 40.dp)
            Column {
                Text(title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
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
}
