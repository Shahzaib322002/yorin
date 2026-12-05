package mihon.feature.media.ui.extensions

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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.zacsweers.metrox.viewmodel.metroViewModel
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.more.settings.screen.SettingsTorBoxScreen
import eu.kanade.presentation.more.settings.screen.SettingsTorrentScreen
import mihon.app.di.appGraph
import mihon.feature.media.servers.ConnectedServersSection
import mihon.feature.media.servers.ServerScope
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Code
import mihon.icons.materialsymbols.rounded.Hub
import mihon.icons.materialsymbols.rounded.Speed
import mihon.icons.materialsymbols.roundedfilled.Extension
import mihon.icons.materialsymbols.roundedfilled.Folder
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.pluralStringResource
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.IosColors
import tachiyomi.presentation.core.theme.SettingsIcon
import tachiyomi.presentation.core.util.collectAsState as collectPreference

/** One hub card: what the section is, what it is for, and how it stands (or how to start when it is empty). */
private class HubCard(
    val section: SourcesSection,
    val icon: ImageVector,
    val color: Color,
    val title: String,
    val about: String,
    val status: String?,
    val empty: String?,
    val canAdd: Boolean,
)

@Composable
fun SourcesHub(onOpen: (SourcesSection, Boolean) -> Unit) {
    val navigator = LocalNavigator.currentOrThrow
    val graph = LocalContext.current.appGraph
    val viewModel = metroViewModel<MediaExtensionsViewModel>()
    val sources by viewModel.state.collectAsStateWithLifecycle()
    val repos by viewModel.repositories.collectAsStateWithLifecycle()
    val addons by graph.stremioAddonManager.addons.collectAsState()
    val plugins by graph.nuvioPlugins.repos.collectAsState()
    val servers by graph.jellyfinServers.servers.collectAsState()
    val shares by graph.shares.shares.collectAsState()
    val suwayomi by graph.suwayomiServers.servers.collectAsState()
    val torrentsOn by remember { graph.torrentPreferences.enabled }.collectPreference()
    val torBoxOn by graph.torBox.connected.collectAsState()
    LaunchedEffect(Unit) {
        graph.stremioAddonManager.start()
        graph.nuvioPlugins.start()
    }

    val installed = sources.sections.installed.size + sources.sections.updates.size
    val updates = sources.sections.updates.size
    val addonCount = addons.orEmpty().size
    val pluginRepos = plugins.orEmpty()
    val providers = pluginRepos.sumOf { it.providers.size }
    val serverKinds = servers.map { it.kind.replaceFirstChar(Char::titlecase) }.distinct() +
        listOfNotNull("Suwayomi".takeIf { suwayomi.isNotEmpty() })
    val cards = listOf(
        HubCard(
            section = SourcesSection.SOURCES,
            icon = MaterialSymbols.RoundedFilled.Extension,
            color = IosColors.Blue,
            title = stringResource(MR.strings.hub_sources),
            about = stringResource(MR.strings.hub_sources_about),
            status = listOfNotNull(
                pluralStringResource(MR.plurals.hub_installed, installed, installed),
                pluralStringResource(MR.plurals.hub_updates, updates, updates).takeIf { updates > 0 },
            ).joinToString(" · ").takeIf { installed > 0 },
            empty = stringResource(MR.strings.hub_sources_empty).takeIf { installed == 0 && repos.isEmpty() },
            canAdd = true,
        ),
        HubCard(
            section = SourcesSection.ADDONS,
            icon = MaterialSymbols.Rounded.Hub,
            color = IosColors.Purple,
            title = stringResource(MR.strings.hub_addons),
            about = stringResource(MR.strings.hub_addons_about),
            status = pluralStringResource(MR.plurals.hub_addons, addonCount, addonCount).takeIf { addonCount > 0 },
            empty = stringResource(MR.strings.hub_addons_empty).takeIf { addons != null && addonCount == 0 },
            canAdd = true,
        ),
        HubCard(
            section = SourcesSection.PLUGINS,
            icon = MaterialSymbols.Rounded.Code,
            color = IosColors.Indigo,
            title = stringResource(MR.strings.hub_plugins),
            about = stringResource(MR.strings.hub_plugins_about),
            status = listOf(
                pluralStringResource(MR.plurals.hub_repositories, pluginRepos.size, pluginRepos.size),
                pluralStringResource(MR.plurals.hub_providers, providers, providers),
            ).joinToString(" · ").takeIf { pluginRepos.isNotEmpty() },
            empty = stringResource(MR.strings.hub_plugins_empty).takeIf { plugins != null && pluginRepos.isEmpty() },
            canAdd = true,
        ),
        HubCard(
            section = SourcesSection.SERVERS,
            icon = MaterialSymbols.RoundedFilled.Folder,
            color = IosColors.Teal,
            title = stringResource(MR.strings.hub_servers),
            about = stringResource(MR.strings.hub_servers_about),
            status = listOfNotNull(
                serverKinds.joinToString(" · ").ifEmpty { null },
                stringResource(MR.strings.hub_signed_in).takeIf { servers.isNotEmpty() },
                pluralStringResource(MR.plurals.hub_folders, shares.size, shares.size).takeIf { shares.isNotEmpty() },
            ).joinToString(" · ").ifEmpty { null },
            empty = stringResource(MR.strings.hub_servers_empty)
                .takeIf { servers.isEmpty() && shares.isEmpty() && suwayomi.isEmpty() },
            canAdd = true,
        ),
        HubCard(
            section = SourcesSection.STREAMING,
            icon = MaterialSymbols.Rounded.Speed,
            color = IosColors.Orange,
            title = stringResource(MR.strings.hub_streaming),
            about = stringResource(MR.strings.hub_streaming_about),
            status = listOf(
                stringResource(if (torrentsOn) MR.strings.hub_torrents_on else MR.strings.hub_torrents_off),
                stringResource(if (torBoxOn) MR.strings.hub_torbox_connected else MR.strings.hub_torbox_off),
            ).joinToString(" · "),
            empty = null,
            canAdd = false,
        ),
    )

    Scaffold(
        topBar = { AppBar(title = stringResource(MR.strings.media_extensions_title), navigateUp = navigator::pop) },
    ) { padding ->
        LazyColumn(
            Modifier.fillMaxSize().padding(padding),
            contentPadding = PaddingValues(top = 8.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            items(cards, key = { it.section.name }) { card ->
                Box(Modifier.padding(horizontal = 16.dp)) {
                    HubCardView(card, onOpen = { onOpen(card.section, false) }, onAdd = { onOpen(card.section, true) })
                }
            }
            // Connected servers open straight from here, not only from the Servers card.
            item(key = "servers") { ConnectedServersSection(ServerScope.ALL) }
        }
    }
}

@Composable
private fun HubCardView(card: HubCard, onOpen: () -> Unit, onAdd: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(MaterialTheme.colorScheme.surfaceContainerHigh)
            .clickable(onClick = onOpen)
            .padding(16.dp),
        verticalAlignment = Alignment.Top,
    ) {
        SettingsIcon(card.icon, card.color, size = 44.dp)
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(card.title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Text(
                card.about,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            when {
                card.empty != null -> Text(
                    card.empty,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(top = 4.dp),
                )
                card.status != null -> Text(
                    card.status,
                    style = MaterialTheme.typography.bodySmall,
                    fontWeight = FontWeight.Medium,
                    color = card.color,
                    modifier = Modifier.padding(top = 4.dp),
                )
            }
        }
        if (card.canAdd) {
            TextButton(onClick = onAdd) { Text(stringResource(MR.strings.action_add)) }
        }
    }
}

/** Streaming setup: torrent streaming and TorBox, each opening its settings. */
@Composable
fun StreamingSetupContent() {
    val navigator = LocalNavigator.currentOrThrow
    val graph = LocalContext.current.appGraph
    val torrentsOn by remember { graph.torrentPreferences.enabled }.collectPreference()
    val torBoxOn by graph.torBox.connected.collectAsState()
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
        item {
            GroupedSection(footer = stringResource(MR.strings.hub_streaming_about)) {
                GroupedRow(
                    title = stringResource(MR.strings.torrent_streaming),
                    value = stringResource(if (torrentsOn) MR.strings.on else MR.strings.off),
                    onClick = { navigator.push(SettingsTorrentScreen) },
                )
                GroupedDivider()
                GroupedRow(
                    title = stringResource(MR.strings.torbox_debrid),
                    value = stringResource(if (torBoxOn) MR.strings.hub_torbox_connected else MR.strings.off),
                    onClick = { navigator.push(SettingsTorBoxScreen) },
                )
            }
        }
    }
}
