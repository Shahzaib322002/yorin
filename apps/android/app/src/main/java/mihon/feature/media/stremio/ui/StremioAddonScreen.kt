package mihon.feature.media.stremio.ui

import android.content.Intent
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.AlertDialog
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
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.util.Screen
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.stremio.InstalledAddon
import mihon.feature.media.stremio.StremioAddonManager
import mihon.feature.media.stremio.StremioCatalog
import mihon.feature.media.stremio.StremioRoutes
import mihon.feature.media.stremio.StremioSecrets
import mihon.feature.media.stremio.StremioSelection
import mihon.feature.media.stremio.TvDiscoverRows
import mihon.feature.media.stremio.TvRow
import mihon.feature.sourcehealth.SourceHealthLogic
import mihon.feature.sourcehealth.SourceHealthStatus
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Settings
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.IosSwitch
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.IosColors
import tachiyomi.presentation.core.util.collectAsState as collectPreferenceAsState

/** One add-on: what it serves, its catalogs' "Show on Discover" switches, Configure, health and Remove. */
class StremioAddonScreen(private val addonKey: String) : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val graph = context.appGraph
        val manager = graph.stremioAddonManager
        val scope = rememberCoroutineScope()
        val addons by manager.addons.collectAsState()
        val records by graph.sourceHealthMonitor.records.collectAsState()
        val hidden by graph.stremioPreferences.discoverHidden.collectPreferenceAsState()
        var removing by remember { mutableStateOf(false) }
        var reconfiguring by remember { mutableStateOf(false) }
        LaunchedEffect(Unit) { manager.start() }
        val addon = addons?.firstOrNull { it.key == addonKey }
        // A pasted link with a new key replaces this add-on's row (and Remove deletes it): back to the list, where
        // the add-on shows under its new link, instead of an empty page.
        val gone = addons != null && addon == null
        LaunchedEffect(gone) { if (gone) navigator.pop() }

        Scaffold(
            topBar = { AppBar(title = addon?.name.orEmpty(), navigateUp = navigator::pop) },
        ) { padding ->
            if (addon == null) return@Scaffold
            val record = records[StremioAddonManager.healthId(addon.manifest.id)]
            val status = SourceHealthLogic.status(record, System.currentTimeMillis())
            val catalogs = StremioSelection.discoverCatalogs(addon)
            LazyColumn(
                contentPadding = PaddingValues(top = padding.calculateTopPadding(), bottom = 32.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                item(key = "header") { Header(addon) }
                item(key = "actions") {
                    GroupedSection {
                        GroupedRow(
                            title = stringResource(MR.strings.stremio_enabled),
                            chevron = false,
                            trailing = {
                                IosSwitch(
                                    checked = addon.enabled,
                                    onCheckedChange = { scope.launch { manager.setEnabled(addon, it) } },
                                )
                            },
                        )
                        if (addon.manifest.configurable || addon.manifest.configurationRequired || addon.needsSetup) {
                            GroupedDivider()
                            GroupedRow(
                                title = stringResource(MR.strings.stremio_configure),
                                subtitle = stringResource(MR.strings.stremio_configure_hint),
                                icon = MaterialSymbols.Rounded.Settings,
                                onClick = {
                                    val base = if (addon.needsSetup) {
                                        "https://" + StremioSecrets.host(addon.url)
                                    } else {
                                        StremioRoutes.baseUrl(addon.url)
                                    }
                                    runCatching {
                                        context.startActivity(Intent(Intent.ACTION_VIEW, "$base/configure".toUri()))
                                    }
                                },
                            )
                            GroupedDivider()
                            GroupedRow(
                                title = stringResource(MR.strings.stremio_paste_new_url),
                                onClick = { reconfiguring = true },
                            )
                        }
                    }
                }
                if (addon.needsSetup) {
                    item(key = "setup") {
                        Text(
                            stringResource(MR.strings.stremio_needs_setup_long),
                            style = MaterialTheme.typography.bodySmall,
                            color = IosColors.Orange,
                            modifier = Modifier.padding(horizontal = 32.dp, vertical = 8.dp),
                        )
                    }
                }
                if (catalogs.isNotEmpty()) {
                    item(key = "catalogs") {
                        GroupedSection(
                            header = stringResource(MR.strings.stremio_show_on_discover),
                            footer = stringResource(MR.strings.stremio_show_on_discover_footer),
                        ) {
                            catalogs.forEachIndexed { index, catalog ->
                                if (index > 0) GroupedDivider()
                                val rowId = discoverRowId(addon, catalog)
                                GroupedRow(
                                    title = discoverTitle(rowId) ?: catalog.name,
                                    subtitle = typeLabel(catalog.type),
                                    chevron = false,
                                    trailing = {
                                        IosSwitch(
                                            checked = rowId !in hidden,
                                            onCheckedChange = { show ->
                                                graph.stremioPreferences.discoverHidden.set(
                                                    if (show) hidden - rowId else hidden + rowId,
                                                )
                                            },
                                        )
                                    },
                                )
                            }
                        }
                    }
                }
                item(key = "about") {
                    GroupedSection(header = stringResource(MR.strings.stremio_about)) {
                        GroupedRow(
                            title = stringResource(MR.strings.stremio_types),
                            value = addon.manifest.types.map { typeLabel(it) }.joinToString(", "),
                            chevron = false,
                        )
                        GroupedDivider()
                        GroupedRow(
                            title = stringResource(MR.strings.stremio_provides),
                            value = resourceSummary(addon),
                            chevron = false,
                        )
                        GroupedDivider()
                        GroupedRow(
                            title = stringResource(MR.strings.stremio_health),
                            value = healthText(status),
                            subtitle = record?.lastFailure?.message?.takeIf { status != SourceHealthStatus.Healthy },
                            chevron = false,
                        )
                    }
                }
                item(key = "remove") {
                    Box(
                        Modifier
                            .padding(top = 24.dp)
                            .fillMaxWidth()
                            .clickable { removing = true }
                            .heightIn(min = 48.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(stringResource(MR.strings.stremio_remove), color = IosColors.Red)
                    }
                }
            }
        }

        if (removing && addon != null) {
            AlertDialog(
                onDismissRequest = { removing = false },
                title = { Text(stringResource(MR.strings.stremio_remove_title, addon.name)) },
                text = { Text(stringResource(MR.strings.stremio_remove_message)) },
                confirmButton = {
                    TextButton(
                        onClick = {
                            removing = false
                            scope.launch { manager.remove(addon) }
                        },
                    ) { Text(stringResource(MR.strings.stremio_remove), color = IosColors.Red) }
                },
                dismissButton = {
                    TextButton(onClick = { removing = false }) { Text(stringResource(MR.strings.action_cancel)) }
                },
            )
        }
        if (reconfiguring) AddAddonSheet(onDismissRequest = { reconfiguring = false })
    }
}

@Composable
private fun Header(addon: InstalledAddon) {
    Column(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp, vertical = 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        AddonLogo(addon.manifest.logo, Modifier.size(72.dp))
        Spacer(Modifier.height(12.dp))
        Text(addon.name, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
        Text(
            listOfNotNull("v${addon.manifest.version}", StremioSecrets.host(addon.url))
                .joinToString(" · "),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        if (addon.builtIn) {
            Spacer(Modifier.height(6.dp))
            Capsule(stringResource(MR.strings.stremio_built_in), tinted = true)
        }
        addon.manifest.description?.let {
            Spacer(Modifier.height(10.dp))
            Text(
                it,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
            )
        }
    }
}

/** Cinemeta's catalogs are the fixed rows; any other catalog is its own row. */
private fun discoverRowId(addon: InstalledAddon, catalog: StremioCatalog): String {
    if (addon.manifest.id == TvDiscoverRows.CINEMETA_ID) {
        TvRow.entries.firstOrNull { it.type == catalog.type && it.catalogId == catalog.id }?.let { return it.id }
    }
    return TvDiscoverRows.catalogRowId(addon.manifest.id, catalog)
}

@Composable
private fun healthText(status: SourceHealthStatus): String = stringResource(
    when (status) {
        SourceHealthStatus.Healthy -> MR.strings.stremio_health_ok
        SourceHealthStatus.Unknown -> MR.strings.stremio_health_unknown
        SourceHealthStatus.Degraded -> MR.strings.stremio_health_degraded
        else -> MR.strings.stremio_health_failing
    },
)

/** Cinemeta's catalogs are named "Popular" / "Featured"; Discover calls them by our row titles. */
@Composable
private fun discoverTitle(rowId: String): String? = when (rowId) {
    TvRow.POPULAR_MOVIES.id -> stringResource(MR.strings.tv_row_popular_movies)
    TvRow.POPULAR_SERIES.id -> stringResource(MR.strings.tv_row_popular_series)
    TvRow.TOP_MOVIES.id -> stringResource(MR.strings.tv_row_top_movies)
    TvRow.TOP_SERIES.id -> stringResource(MR.strings.tv_row_top_series)
    else -> null
}
