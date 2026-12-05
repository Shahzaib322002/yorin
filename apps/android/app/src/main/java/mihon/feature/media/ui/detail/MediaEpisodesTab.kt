package mihon.feature.media.ui.detail

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import eu.kanade.presentation.components.AdaptiveSheet
import eu.kanade.presentation.components.DropdownMenu
import mihon.feature.media.download.DownloadAction
import mihon.feature.media.download.MediaDownloadItem
import mihon.feature.media.ui.MediaProgressBar
import mihon.feature.media.ui.library.episodeLabel
import mihon.feature.media.ui.library.formatNumber
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Close
import mihon.icons.materialsymbols.rounded.Download
import mihon.icons.materialsymbols.rounded.RadioButtonUnchecked
import mihon.icons.materialsymbols.rounded.Search
import mihon.icons.materialsymbols.rounded.SelectAll
import mihon.icons.materialsymbols.rounded.Tune
import mihon.icons.materialsymbols.roundedfilled.CheckCircle
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedSwitchRow
import tachiyomi.presentation.core.components.IosSearchField
import tachiyomi.presentation.core.components.SegmentedPicker
import tachiyomi.presentation.core.i18n.pluralStringResource
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.GroupedSectionFooter
import tachiyomi.presentation.core.theme.IosColors

/** Grid tiles per row. */
private const val GRID_COLUMNS = 5

/** What the Episodes tab draws and reports back; the screen keeps the state. */
class EpisodesTabModel(
    val rows: List<EpisodeRow>,
    val total: Int,
    val seasons: List<SeasonCard>,
    val season: Double?,
    val dubAvailable: Boolean,
    val dub: Boolean,
    val loading: Boolean,
    val display: EpisodeDisplay,
    val query: String,
    val searchOpen: Boolean,
    val fallbackStill: String?,
    /** Downloads by stored episode id. */
    val downloads: Map<Long, MediaDownloadItem> = emptyMap(),
    /** The selected episodes' URLs while selecting, else null. */
    val selection: Set<String>? = null,
)

class EpisodesTabActions(
    val onSeason: (Double) -> Unit,
    val onDub: (Boolean) -> Unit,
    val onQuery: (String) -> Unit,
    val onToggleSearch: () -> Unit,
    val onOptions: () -> Unit,
    val onPlay: (EpisodeRow) -> Unit,
    val onPicker: (EpisodeRow) -> Unit,
    val onWatched: (EpisodeRow, Boolean) -> Unit,
    val onPrevious: (EpisodeRow) -> Unit,
    val onDownload: (EpisodeRow) -> Unit,
    val onDownloadAction: (EpisodeRow, DownloadAction) -> Unit,
    /** "Download from…" for an episode, to pick another source. */
    val onChooseDownload: (EpisodeRow) -> Unit = {},
    /** "Download…": next 5 or 10, all unwatched, all. */
    val onBulkDownload: ((BulkDownload) -> Unit)? = null,
    /** Starts selecting with this episode (or, from the header, none). */
    val onSelect: ((EpisodeRow?) -> Unit)? = null,
    val onToggleSelected: (EpisodeRow) -> Unit = {},
    val onToggleSelectAll: () -> Unit = {},
    val onEndSelection: () -> Unit = {},
)

/** The season row and sub/dub, then "28 episodes" with search and options, then rows or a number grid. */
fun LazyListScope.episodeItems(model: EpisodesTabModel, actions: EpisodesTabActions) {
    if (model.seasons.size > 1) {
        item(key = "seasons") { SeasonRow(model.seasons, model.season, actions.onSeason) }
    }
    item(key = "episodesHeader") {
        val selection = model.selection
        Row(
            Modifier.padding(start = 20.dp, end = 12.dp, top = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = if (selection != null) {
                    stringResource(MR.strings.media_selection_count, selection.size)
                } else {
                    pluralStringResource(MR.plurals.media_episode_count, model.total, model.total)
                },
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier.weight(1f),
            )
            if (selection != null) {
                HeaderButton(
                    MaterialSymbols.Rounded.SelectAll,
                    stringResource(MR.strings.action_select_all),
                    actions.onToggleSelectAll,
                )
                HeaderButton(
                    MaterialSymbols.Rounded.Close,
                    stringResource(MR.strings.action_cancel),
                    actions.onEndSelection,
                )
            } else {
                if (model.loading) {
                    CircularProgressIndicator(
                        Modifier.padding(end = 8.dp).size(16.dp),
                        strokeWidth = 2.dp,
                    )
                }
                HeaderButton(
                    if (model.searchOpen) MaterialSymbols.Rounded.Close else MaterialSymbols.Rounded.Search,
                    stringResource(MR.strings.action_search),
                    actions.onToggleSearch,
                )
                if (actions.onBulkDownload != null && model.rows.isNotEmpty()) {
                    BulkDownloadButton(actions.onBulkDownload, actions.onSelect?.let { select -> { select(null) } })
                }
                HeaderButton(
                    MaterialSymbols.Rounded.Tune,
                    stringResource(MR.strings.media_display_options),
                    actions.onOptions,
                )
            }
        }
    }
    item(key = "episodeSearch") {
        AnimatedVisibility(model.searchOpen) {
            IosSearchField(
                query = model.query,
                onQueryChange = actions.onQuery,
                placeholder = stringResource(MR.strings.media_search_episodes),
                modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 4.dp, bottom = 4.dp),
            )
        }
    }
    if (model.rows.isEmpty() && model.total > 0) {
        item(key = "noMatch") {
            Text(
                stringResource(MR.strings.media_no_matching_episodes),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().padding(vertical = 40.dp),
            )
        }
    }
    item(key = "episodesGap") { Spacer(Modifier.size(4.dp)) }
    if (model.display.grid) {
        val chunks = model.rows.chunked(GRID_COLUMNS)
        items(chunks.size, key = { "g" + chunks[it].first().url }) { index ->
            Row(
                Modifier.padding(horizontal = 20.dp, vertical = 5.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                chunks[index].forEach { row ->
                    val selected = model.selection?.let { row.url in it }
                    EpisodeTile(
                        row = row,
                        selected = selected,
                        onClick = { if (selected != null) actions.onToggleSelected(row) else actions.onPlay(row) },
                        onLongClick = { if (selected == null) actions.onPicker(row) },
                        modifier = Modifier.weight(1f),
                    )
                }
                repeat(GRID_COLUMNS - chunks[index].size) { Spacer(Modifier.weight(1f)) }
            }
        }
    } else {
        items(model.rows, key = { "e" + it.url }) { row ->
            EpisodeRowItem(
                row = row,
                fallbackStill = model.fallbackStill,
                onClick = { actions.onPlay(row) },
                onPicker = { actions.onPicker(row) },
                onWatched = { actions.onWatched(row, it) },
                onPrevious = { actions.onPrevious(row) },
                onDownload = { actions.onDownload(row) },
                download = row.id?.let { model.downloads[it] },
                onDownloadAction = { actions.onDownloadAction(row, it) },
                showAirDate = model.display.showAirDates,
                showRating = model.display.showRatings,
                onChooseDownload = { actions.onChooseDownload(row) },
                selected = model.selection?.let { row.url in it },
                onSelect = actions.onSelect?.let { select -> { select(row) } },
                onToggleSelected = { actions.onToggleSelected(row) },
            )
        }
    }
}

@Composable
private fun HeaderButton(icon: ImageVector, label: String, onClick: () -> Unit) {
    Box(
        modifier = Modifier
            .size(40.dp)
            .clip(CircleShape)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, null, tint = MaterialTheme.colorScheme.onSurface, modifier = Modifier.size(21.dp))
    }
}

/** A numbered square: dimmed with a check once watched, an orange dot for filler, progress along its foot. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun EpisodeTile(
    row: EpisodeRow,
    selected: Boolean?,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
    modifier: Modifier,
) {
    val haptic = LocalHapticFeedback.current
    val label = listOfNotNull(episodeLabel(row.season, row.number), row.title).joinToString(", ")
    Box(
        modifier = modifier
            .aspectRatio(1f)
            .clip(RoundedCornerShape(12.dp))
            .background(ShowFill)
            .combinedClickable(
                onClick = onClick,
                onLongClick = {
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    onLongClick()
                },
            )
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Text(
            formatNumber(row.number),
            style = MaterialTheme.typography.titleMedium,
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier.alpha(if (row.seen) 0.4f else 1f),
        )
        if (row.seen) {
            Icon(
                MaterialSymbols.RoundedFilled.CheckCircle,
                null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.align(Alignment.TopEnd).padding(5.dp).size(13.dp),
            )
        } else if (row.filler) {
            Box(
                Modifier
                    .align(Alignment.TopEnd)
                    .padding(7.dp)
                    .size(6.dp)
                    .clip(CircleShape)
                    .background(IosColors.Orange),
            )
        }
        MediaProgressBar(
            row.progress,
            Modifier.align(Alignment.BottomCenter).padding(horizontal = 8.dp, vertical = 7.dp),
        )
        if (selected != null) SelectionMark(selected, Modifier.align(Alignment.TopStart).padding(5.dp).size(16.dp))
    }
}

/** A filled check when [selected], an empty ring when not. */
@Composable
fun SelectionMark(selected: Boolean, modifier: Modifier = Modifier) {
    Icon(
        if (selected) MaterialSymbols.RoundedFilled.CheckCircle else MaterialSymbols.Rounded.RadioButtonUnchecked,
        stringResource(if (selected) MR.strings.selected else MR.strings.not_selected),
        tint = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = modifier,
    )
}

/** "Download…" beside search: next 5 or 10, all unwatched, all, and selecting episodes, as manga offers chapters. */
@Composable
private fun BulkDownloadButton(onPick: (BulkDownload) -> Unit, onSelect: (() -> Unit)?) {
    var open by remember { mutableStateOf(false) }
    Box {
        HeaderButton(MaterialSymbols.Rounded.Download, stringResource(MR.strings.media_download_bulk)) { open = true }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            listOf(
                BulkDownload.NEXT_5 to stringResource(MR.strings.media_download_next, 5),
                BulkDownload.NEXT_10 to stringResource(MR.strings.media_download_next, 10),
                BulkDownload.UNWATCHED to stringResource(MR.strings.media_download_unwatched),
                BulkDownload.ALL to stringResource(MR.strings.media_download_all),
            ).forEach { (option, label) ->
                DropdownMenuItem(
                    text = { Text(label) },
                    leadingIcon = { Icon(MaterialSymbols.Rounded.Download, null) },
                    onClick = {
                        open = false
                        onPick(option)
                    },
                )
            }
            if (onSelect != null) {
                DropdownMenuItem(
                    text = { Text(stringResource(MR.strings.media_select_episodes)) },
                    leadingIcon = { Icon(MaterialSymbols.Rounded.SelectAll, null) },
                    onClick = {
                        open = false
                        onSelect()
                    },
                )
            }
        }
    }
}

/** Sort, layout, what rows show and what they hide; saved for this title, with "Use for all titles". */
@Composable
fun EpisodeDisplaySheet(
    display: EpisodeDisplay,
    isOwn: Boolean,
    onChange: (EpisodeDisplay) -> Unit,
    onUseForAll: () -> Unit,
    onDismissRequest: () -> Unit,
) {
    AdaptiveSheet(onDismissRequest = onDismissRequest) {
        Column(
            Modifier
                .verticalScroll(rememberScrollState())
                .padding(vertical = 16.dp),
        ) {
            Text(
                stringResource(MR.strings.media_display_options),
                style = MaterialTheme.typography.titleLarge,
                modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp),
            )
            GroupedSection(header = stringResource(MR.strings.action_sort)) {
                SegmentedPicker(
                    options = listOf(
                        stringResource(MR.strings.media_sort_ascending),
                        stringResource(MR.strings.media_sort_descending),
                    ),
                    selectedIndex = if (display.descending) 1 else 0,
                    onSelect = { onChange(display.copy(descending = it == 1)) },
                    modifier = Modifier.padding(12.dp),
                )
            }
            GroupedSection(header = stringResource(MR.strings.media_layout)) {
                SegmentedPicker(
                    options = listOf(
                        stringResource(MR.strings.media_layout_list),
                        stringResource(MR.strings.media_layout_grid),
                    ),
                    selectedIndex = if (display.grid) 1 else 0,
                    onSelect = { onChange(display.copy(grid = it == 1)) },
                    modifier = Modifier.padding(12.dp),
                )
            }
            GroupedSection(header = stringResource(MR.strings.media_display_show)) {
                GroupedSwitchRow(
                    title = stringResource(MR.strings.media_show_air_dates),
                    checked = display.showAirDates,
                    onCheckedChange = { onChange(display.copy(showAirDates = it)) },
                )
                GroupedDivider(startInset = 16.dp)
                GroupedSwitchRow(
                    title = stringResource(MR.strings.media_show_ratings),
                    checked = display.showRatings,
                    onCheckedChange = { onChange(display.copy(showRatings = it)) },
                )
            }
            GroupedSection(header = stringResource(MR.strings.action_filter)) {
                GroupedSwitchRow(
                    title = stringResource(MR.strings.media_hide_watched),
                    checked = display.hideWatched,
                    onCheckedChange = { onChange(display.copy(hideWatched = it)) },
                )
                GroupedDivider(startInset = 16.dp)
                GroupedSwitchRow(
                    title = stringResource(MR.strings.media_hide_filler),
                    checked = display.hideFiller,
                    onCheckedChange = { onChange(display.copy(hideFiller = it)) },
                )
            }
            GroupedSectionFooter(
                stringResource(if (isOwn) MR.strings.media_display_own_hint else MR.strings.media_display_default_hint),
            )
            if (isOwn) {
                TextButton(onClick = onUseForAll, modifier = Modifier.padding(horizontal = 20.dp)) {
                    Text(stringResource(MR.strings.media_display_use_default))
                }
            }
        }
    }
}
