package mihon.feature.media.discover.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.toMutableStateList
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import eu.kanade.presentation.components.AdaptiveSheet
import mihon.app.di.appGraph
import mihon.feature.media.discover.DiscoverLayout
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.DragHandle
import sh.calvin.reorderable.ReorderableItem
import sh.calvin.reorderable.rememberReorderableLazyListState
import tachiyomi.core.common.preference.Preference
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.IosSwitch
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSectionFooter
import tachiyomi.presentation.core.theme.groupedRow
import tachiyomi.presentation.core.util.collectAsState

/** Edit Discover: drag rows into order and switch off the ones you don't want. Saved as you go. */
@Composable
fun EditDiscoverSheet(
    available: List<String>,
    titles: Map<String, String>,
    onDismissRequest: () -> Unit,
    layout: DiscoverLayoutPreferences = LocalContext.current.appGraph.discoverPreferences.let {
        DiscoverLayoutPreferences(it.order, it.hidden, it::resetLayout)
    },
) {
    val hiddenPreference = layout.hidden
    val hidden by hiddenPreference.collectAsState()
    val rows = remember { available.toMutableStateList() }
    LaunchedEffect(available) {
        if (rows.toList() != available) {
            rows.clear()
            rows.addAll(available)
        }
    }
    val listState = rememberLazyListState()
    val reorderable = rememberReorderableLazyListState(listState) { from, to ->
        rows.add(to.index, rows.removeAt(from.index))
        layout.order.set(DiscoverLayout.encode(rows.toList()))
    }

    AdaptiveSheet(onDismissRequest = onDismissRequest) {
        Column(Modifier.padding(top = 16.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    stringResource(MR.strings.discover_edit),
                    style = MaterialTheme.typography.titleLarge,
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = layout.reset) { Text(stringResource(MR.strings.action_reset)) }
            }
            LazyColumn(
                state = listState,
                contentPadding = PaddingValues(top = 12.dp, bottom = 8.dp),
                modifier = Modifier.heightIn(max = 560.dp),
            ) {
                itemsIndexed(rows, key = { _, id -> id }) { index, id ->
                    ReorderableItem(reorderable, id) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            modifier = Modifier
                                .fillMaxWidth()
                                .groupedRow(index, rows.size)
                                .heightIn(min = 52.dp)
                                .padding(start = 4.dp, end = 16.dp),
                        ) {
                            Icon(
                                MaterialSymbols.Rounded.DragHandle,
                                contentDescription = stringResource(MR.strings.discover_reorder),
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier
                                    .draggableHandle()
                                    .padding(12.dp),
                            )
                            Text(
                                titles[id] ?: id,
                                style = MaterialTheme.typography.bodyLarge,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            IosSwitch(
                                checked = id !in hidden,
                                onCheckedChange = { hiddenPreference.set(DiscoverLayout.toggle(hidden, id)) },
                            )
                        }
                    }
                }
                item { GroupedSectionFooter(stringResource(MR.strings.discover_edit_footer)) }
            }
        }
    }
}

/** Where a Discover's row order and hidden rows are stored (Anime and Movies & TV keep their own). */
class DiscoverLayoutPreferences(
    val order: Preference<String>,
    val hidden: Preference<Set<String>>,
    val reset: () -> Unit,
)
