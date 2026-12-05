package mihon.feature.media.stremio.ui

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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.toMutableStateList
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import coil3.compose.AsyncImage
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.stremio.InstalledAddon
import mihon.feature.media.stremio.StremioAddonManager
import mihon.feature.sourcehealth.SourceHealthLogic
import mihon.feature.sourcehealth.SourceHealthStatus
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import mihon.icons.materialsymbols.rounded.DragHandle
import mihon.icons.materialsymbols.rounded.Hub
import sh.calvin.reorderable.ReorderableItem
import sh.calvin.reorderable.rememberReorderableLazyListState
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.IosSwitch
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.LoadingScreen
import tachiyomi.presentation.core.theme.GroupedSectionFooter
import tachiyomi.presentation.core.theme.GroupedSectionHeader
import tachiyomi.presentation.core.theme.IosColors
import tachiyomi.presentation.core.theme.groupedRow

/**
 * Extensions & Add-ons › Add-ons: "Add add-on" on top, then the installed add-ons in stream priority order (drag
 * handle), each with its switch; a tap opens its details.
 */
@Composable
fun StremioAddonsContent(startAdding: Boolean = false) {
    val navigator = LocalNavigator.currentOrThrow
    val graph = LocalContext.current.appGraph
    val manager = graph.stremioAddonManager
    val scope = rememberCoroutineScope()
    val haptic = LocalHapticFeedback.current
    val addons by manager.addons.collectAsState()
    val records by graph.sourceHealthMonitor.records.collectAsState()
    var adding by rememberSaveable { mutableStateOf(startAdding) }
    LaunchedEffect(Unit) { manager.start() }

    val loaded = addons ?: run {
        LoadingScreen()
        return
    }
    val rows = remember(loaded) { loaded.toMutableStateList() }
    val listState = rememberLazyListState()
    // The add button is item 0 and the header item 1, so list rows start at index 2.
    val reorderable = rememberReorderableLazyListState(listState) { from, to ->
        val fromIndex = from.index - 2
        val toIndex = to.index - 2
        if (fromIndex !in rows.indices || toIndex !in rows.indices) return@rememberReorderableLazyListState
        rows.add(toIndex, rows.removeAt(fromIndex))
        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
    }
    LaunchedEffect(reorderable.isAnyItemDragging) {
        if (!reorderable.isAnyItemDragging && rows.map { it.key } != loaded.map { it.key }) {
            manager.reorder(rows.map { it.key })
        }
    }

    LazyColumn(
        state = listState,
        contentPadding = PaddingValues(bottom = 32.dp),
        modifier = Modifier.fillMaxSize(),
    ) {
        item(key = "add") {
            AddButton { adding = true }
        }
        item(key = "header") {
            GroupedSectionHeader(stringResource(MR.strings.stremio_installed_addons))
        }
        itemsIndexed(rows, key = { _, addon -> addon.key }) { index, addon ->
            ReorderableItem(reorderable, addon.key) {
                AddonRow(
                    addon = addon,
                    status = SourceHealthLogic.status(
                        records[StremioAddonManager.healthId(addon.manifest.id)],
                        System.currentTimeMillis(),
                    ),
                    modifier = Modifier.groupedRow(index, rows.size),
                    handle = {
                        Icon(
                            MaterialSymbols.Rounded.DragHandle,
                            contentDescription = stringResource(MR.strings.discover_reorder),
                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier
                                .draggableHandle()
                                .padding(10.dp),
                        )
                    },
                    onToggle = { enabled -> scope.launch { manager.setEnabled(addon, enabled) } },
                    onClick = { navigator.push(StremioAddonScreen(addon.key)) },
                )
            }
        }
        item(key = "footer") {
            GroupedSectionFooter(stringResource(MR.strings.stremio_addons_footer))
        }
    }

    if (adding) AddAddonSheet(onDismissRequest = { adding = false })
}

@Composable
private fun AddButton(onClick: () -> Unit) {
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
            stringResource(MR.strings.stremio_add_addon),
            style = MaterialTheme.typography.titleSmall,
            color = MaterialTheme.colorScheme.primary,
        )
    }
}

@Composable
private fun AddonRow(
    addon: InstalledAddon,
    status: SourceHealthStatus,
    modifier: Modifier,
    handle: @Composable () -> Unit,
    onToggle: (Boolean) -> Unit,
    onClick: () -> Unit,
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .heightIn(min = 60.dp)
            .padding(end = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        handle()
        AddonLogo(addon.manifest.logo, Modifier.size(36.dp))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f).padding(vertical = 8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    addon.name,
                    style = MaterialTheme.typography.bodyLarge,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                HealthDot(status, Modifier.padding(start = 6.dp))
            }
            Text(
                text = if (addon.needsSetup) {
                    stringResource(MR.strings.stremio_needs_setup)
                } else {
                    resourceSummary(addon)
                },
                style = MaterialTheme.typography.bodySmall,
                color = if (addon.needsSetup) IosColors.Orange else MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        IosSwitch(checked = addon.enabled, onCheckedChange = onToggle)
    }
}

/** "Streams · Subtitles", from the resources it serves. */
@Composable
fun resourceSummary(addon: InstalledAddon): String =
    addon.manifest.resourceNames.distinct().mapNotNull { resourceLabel(it) }.joinToString(" · ")

/** A small dot for an add-on that is failing (red) or flaky (orange); nothing while healthy or unchecked. */
@Composable
fun HealthDot(status: SourceHealthStatus, modifier: Modifier = Modifier) {
    val color = when (status) {
        SourceHealthStatus.Degraded -> IosColors.Orange
        SourceHealthStatus.Failing, SourceHealthStatus.Dead, SourceHealthStatus.NeedsCloudflare -> IosColors.Red
        else -> return
    }
    Box(modifier.size(7.dp).clip(CircleShape).background(color))
}

/** The add-on's logo on a soft tile, or a hub glyph when it has none. */
@Composable
fun AddonLogo(logo: String?, modifier: Modifier = Modifier) {
    Box(
        modifier = modifier
            .clip(RoundedCornerShape(9.dp))
            .background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.07f)),
        contentAlignment = Alignment.Center,
    ) {
        if (logo != null) {
            AsyncImage(model = logo, contentDescription = null, modifier = Modifier.fillMaxSize().padding(4.dp))
        } else {
            Icon(
                MaterialSymbols.Rounded.Hub,
                null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.7f),
            )
        }
    }
}
