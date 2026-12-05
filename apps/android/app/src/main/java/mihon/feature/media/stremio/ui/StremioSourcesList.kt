package mihon.feature.media.stremio.ui

import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import mihon.app.di.appGraph
import mihon.feature.media.servers.ConnectedServersSection
import mihon.feature.media.servers.ServerScope
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Hub
import mihon.icons.materialsymbols.roundedfilled.Extension
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import tachiyomi.presentation.core.screens.EmptyScreenAction
import tachiyomi.presentation.core.screens.LoadingScreen
import tachiyomi.presentation.core.theme.GroupedSection

/** Browse › Sources in Movies & TV: your servers and folders, then the installed add-ons; the last row manages them. */
@Composable
fun StremioSourcesList(modifier: Modifier, onManage: () -> Unit) {
    val navigator = LocalNavigator.currentOrThrow
    val manager = LocalContext.current.appGraph.stremioAddonManager
    val addons by manager.addons.collectAsState()
    LaunchedEffect(Unit) { manager.start() }
    val servers by LocalContext.current.appGraph.jellyfinServers.servers.collectAsState()
    val shares by LocalContext.current.appGraph.shares.shares.collectAsState()
    val loaded = addons ?: run {
        LoadingScreen(modifier)
        return
    }
    if (loaded.isEmpty() && servers.isEmpty() && shares.isEmpty()) {
        EmptyScreen(
            message = stringResource(MR.strings.stremio_no_addons),
            description = stringResource(MR.strings.stremio_no_addons_description),
            icon = MaterialSymbols.Rounded.Hub,
            modifier = modifier,
            actions = listOf(
                EmptyScreenAction(MR.strings.stremio_add_addon, MaterialSymbols.RoundedFilled.Extension, onManage),
            ),
        )
        return
    }
    LazyColumn(modifier = modifier.fillMaxSize()) {
        item(key = "servers") { ConnectedServersSection(ServerScope.VIDEO) }
        if (loaded.isNotEmpty()) {
            item(key = "addons") {
                GroupedSection(header = stringResource(MR.strings.media_segment_addons)) {
                    loaded.forEachIndexed { index, addon ->
                        if (index > 0) GroupedDivider()
                        GroupedRow(
                            title = addon.name,
                            subtitle = resourceSummary(addon),
                            value = if (addon.enabled) null else stringResource(MR.strings.stremio_off),
                            onClick = { navigator.push(StremioAddonScreen(addon.key)) },
                        )
                    }
                }
            }
        }
        item(key = "manage") {
            GroupedSection {
                GroupedRow(
                    title = stringResource(MR.strings.stremio_manage_addons),
                    icon = MaterialSymbols.RoundedFilled.Extension,
                    onClick = onManage,
                )
            }
        }
        item { Spacer(Modifier.padding(bottom = 24.dp)) }
    }
}
