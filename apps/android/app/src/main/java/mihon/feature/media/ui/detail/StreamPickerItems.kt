package mihon.feature.media.ui.detail

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamKind
import mihon.feature.media.ui.detail.StreamPicker.Quality
import mihon.feature.media.ui.detail.StreamPicker.Type
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/** The picker's filters, expanded groups and group searches; kept while the list grows. */
@Stable
class StreamPickerState {
    var selection by mutableStateOf(StreamPicker.Selection())
    val expanded = mutableStateMapOf<String, Boolean>()
    val queries = mutableStateMapOf<String, String>()
}

@Composable
fun rememberStreamPickerState() = remember { StreamPickerState() }

/** One chip of the filter row. */
private data class Chip(val key: String, val label: String, val selected: Boolean, val toggle: () -> Unit)

/** The filter chips, one scrolling row (focusable chips on TV); nothing when no facet has two values. */
@Composable
fun StreamFilterChips(
    facets: StreamPicker.Facets,
    state: StreamPickerState,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(horizontal = 16.dp),
    labelColor: Color = Color.Unspecified,
) {
    if (facets.isEmpty) return
    val selection = state.selection
    val chips = buildList {
        facets.qualities.forEach { q ->
            add(Chip("q$q", qualityLabel(q), q in selection.qualities) { state.selection = selection.toggle(q) })
        }
        facets.kinds.forEach { k ->
            val label = stringResource(
                if (k ==
                    StreamKind.DUB
                ) {
                    MR.strings.stream_filter_dub
                } else {
                    MR.strings.stream_filter_sub
                },
            )
            add(Chip("k$k", label, k in selection.kinds) { state.selection = selection.toggle(k) })
        }
        facets.types.forEach { t ->
            add(Chip("t$t", typeLabel(t), t in selection.types) { state.selection = selection.toggle(t) })
        }
        facets.languages.forEach { l ->
            add(Chip("l$l", l, l in selection.languages) { state.selection = selection.toggle(l) })
        }
    }
    LazyRow(
        modifier = modifier.fillMaxWidth(),
        contentPadding = contentPadding,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        items(chips, key = { it.key }) { chip ->
            FilterChip(
                selected = chip.selected,
                onClick = chip.toggle,
                label = { Text(chip.label) },
                colors = if (labelColor == Color.Unspecified) {
                    FilterChipDefaults.filterChipColors()
                } else {
                    FilterChipDefaults.filterChipColors(labelColor = labelColor)
                },
            )
        }
    }
}

@Composable
private fun qualityLabel(quality: Quality) = stringResource(
    when (quality) {
        Quality.UHD -> MR.strings.stream_filter_4k
        Quality.FHD -> MR.strings.stream_filter_1080p
        Quality.HD -> MR.strings.stream_filter_720p
        Quality.OTHER -> MR.strings.stream_filter_other
    },
)

@Composable
private fun typeLabel(type: Type) = stringResource(
    when (type) {
        Type.WEB -> MR.strings.stream_filter_web
        Type.DEBRID -> MR.strings.stream_filter_debrid
        Type.P2P -> MR.strings.stream_filter_p2p
    },
)

/** A group's search field (groups of more than [StreamPicker.SEARCH_FROM] streams, when expanded). */
@Composable
fun StreamGroupSearch(name: String, query: String, onQuery: (String) -> Unit, modifier: Modifier = Modifier) {
    OutlinedTextField(
        value = query,
        onValueChange = onQuery,
        singleLine = true,
        placeholder = { Text(stringResource(MR.strings.stream_picker_search, name)) },
        modifier = modifier.fillMaxWidth(),
    )
}

/**
 * The picker's rows over [groups] (which may grow while providers answer): Best match, then each group collapsed to
 * its best [StreamPicker.PREVIEW] streams with "Show all N", a search field in big expanded groups, and a note for a
 * group the filters empty. Rows are lazy items, so a group with thousands of streams draws only what is on screen.
 * The surface draws each part in its own style through the slots.
 */
fun LazyListScope.streamPickerItems(
    groups: List<StreamGroups.Server>,
    state: StreamPickerState,
    best: MediaStream?,
    bestProvider: String?,
    keyPrefix: String = "pick",
    sidePadding: Dp = 0.dp,
    bestRow: @Composable (stream: MediaStream, provider: String) -> Unit,
    header: @Composable (server: StreamGroups.Server) -> Unit,
    row: @Composable (server: StreamGroups.Server, stream: MediaStream) -> Unit,
    toggle: @Composable (label: String, onClick: () -> Unit) -> Unit,
    note: @Composable (text: String) -> Unit,
) {
    if (best != null && bestProvider != null) {
        item(key = "$keyPrefix:best") { bestRow(best, bestProvider) }
    }
    groups.forEachIndexed { groupIndex, server ->
        val expanded = state.expanded[server.name] == true
        val query = state.queries[server.name].orEmpty()
        val visible = StreamPicker.visible(server.streams, state.selection, expanded, query)
        item(key = "$keyPrefix:h:$groupIndex:${server.name}") { header(server) }
        if (visible.searchable && expanded) {
            item(key = "$keyPrefix:q:$groupIndex") {
                StreamGroupSearch(
                    server.name,
                    query,
                    { state.queries[server.name] = it },
                    Modifier.padding(horizontal = sidePadding, vertical = 4.dp),
                )
            }
        }
        if (visible.count == 0 && query.isEmpty()) {
            item(key = "$keyPrefix:n:$groupIndex") {
                note(stringResource(MR.strings.stream_picker_none_match, server.streams.size))
            }
        }
        visible.rows.forEachIndexed { index, stream ->
            item(key = "$keyPrefix:s:$groupIndex:$index:${stream.url}") { row(server, stream) }
        }
        if (visible.expandable) {
            item(key = "$keyPrefix:t:$groupIndex") {
                val label = if (expanded) {
                    stringResource(MR.strings.stream_picker_show_fewer)
                } else {
                    stringResource(MR.strings.stream_picker_show_all, visible.count)
                }
                toggle(label) { state.expanded[server.name] = !expanded }
            }
        }
    }
}

/** The Best match and the provider it came from, for [streamPickerItems]. */
fun bestOf(groups: List<StreamGroups.Server>, state: StreamPickerState, kind: StreamKind?): Pair<MediaStream, String>? {
    val best = StreamPicker.bestMatch(groups.map { it.streams }, state.selection, kind) ?: return null
    val provider = groups.firstOrNull { group -> group.streams.any { it === best } }?.name ?: return null
    return best to provider
}
