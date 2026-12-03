package mihon.feature.media.ui.library

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TriStateCheckbox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import eu.kanade.presentation.components.AdaptiveSheet
import mihon.feature.media.ui.MediaLibrarySort
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import mihon.icons.materialsymbols.rounded.Check
import mihon.icons.materialsymbols.rounded.Edit
import shiori.domain.media.model.MediaCategory
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.GroupedSwitchRow
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.GroupedSectionFooter

/**
 * Set categories on the selected titles: a category every title has is checked, one only some have shows a dash and
 * stays as each title had it unless tapped. Applied when the sheet closes.
 */
@Composable
fun MediaCategorySheet(
    entries: List<MediaLibraryEntry>,
    categories: List<MediaCategory>,
    onDismissRequest: () -> Unit,
    onApply: (checked: Set<Long>, unchecked: Set<Long>) -> Unit,
    onAddCategory: (String) -> Unit,
    onEditCategories: () -> Unit,
) {
    val initial = remember(entries, categories) {
        categories.associate { category ->
            val count = entries.count { category.id in it.categoryIds }
            category.id to when (count) {
                0 -> ToggleableState.Off
                entries.size -> ToggleableState.On
                else -> ToggleableState.Indeterminate
            }
        }
    }
    var states by remember(initial) { mutableStateOf(initial) }
    var adding by remember { mutableStateOf(false) }
    val close = {
        val changed = states.filter { (id, state) -> initial[id] != state }
        if (changed.isNotEmpty()) {
            onApply(
                changed.filterValues { it == ToggleableState.On }.keys,
                changed.filterValues { it == ToggleableState.Off }.keys,
            )
        }
        onDismissRequest()
    }
    AdaptiveSheet(onDismissRequest = close) {
        Column(
            Modifier
                .verticalScroll(rememberScrollState())
                .padding(vertical = 16.dp),
        ) {
            Text(
                text =
                entries.singleOrNull()?.media?.title
                    ?: stringResource(MR.strings.media_selection_count, entries.size),
                style = MaterialTheme.typography.titleLarge,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
            )
            GroupedSection(header = stringResource(MR.strings.action_move_category)) {
                categories.sortedBy { it.order }.forEachIndexed { index, category ->
                    if (index > 0) GroupedDivider()
                    val state = states[category.id] ?: ToggleableState.Off
                    GroupedRow(
                        title = category.name,
                        chevron = false,
                        trailing = { TriStateCheckbox(state = state, onClick = null) },
                        onClick = {
                            val next = if (state == ToggleableState.On) ToggleableState.Off else ToggleableState.On
                            states = states + (category.id to next)
                        },
                    )
                }
                if (categories.isNotEmpty()) GroupedDivider()
                GroupedRow(
                    title = stringResource(MR.strings.media_new_category),
                    icon = MaterialSymbols.Rounded.Add,
                    chevron = false,
                    onClick = { adding = true },
                )
            }
            GroupedSection {
                GroupedRow(
                    title = stringResource(MR.strings.action_edit_categories),
                    icon = MaterialSymbols.Rounded.Edit,
                    onClick = {
                        close()
                        onEditCategories()
                    },
                )
            }
        }
    }
    if (adding) {
        TextInputDialog(
            title = stringResource(MR.strings.media_new_category),
            onDismissRequest = { adding = false },
            onConfirm = {
                onAddCategory(it)
                adding = false
            },
        )
    }
}

/** Library display: how categories sort their titles and what the page shows; editing categories lives here too. */
@Composable
fun MediaLibraryDisplaySheet(
    sort: MediaLibrarySort,
    descending: Boolean,
    showCounts: Boolean,
    showContinue: Boolean,
    /** "Group anime seasons"; null hides it (Movies & TV). */
    groupSeasons: Boolean?,
    onSort: (MediaLibrarySort) -> Unit,
    onDescending: (Boolean) -> Unit,
    onShowCounts: (Boolean) -> Unit,
    onShowContinue: (Boolean) -> Unit,
    onGroupSeasons: (Boolean) -> Unit,
    onEditCategories: () -> Unit,
    onDismissRequest: () -> Unit,
) {
    AdaptiveSheet(onDismissRequest = onDismissRequest) {
        Column(
            Modifier
                .verticalScroll(rememberScrollState())
                .padding(vertical = 16.dp),
        ) {
            Text(
                stringResource(MR.strings.action_display),
                style = MaterialTheme.typography.titleLarge,
                modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp),
            )
            GroupedSection(header = stringResource(MR.strings.action_sort)) {
                val options = listOf(
                    MediaLibrarySort.TITLE to MR.strings.media_library_sort_title,
                    MediaLibrarySort.LAST_WATCHED to MR.strings.media_library_sort_last_watched,
                    MediaLibrarySort.DATE_ADDED to MR.strings.media_library_sort_date_added,
                    MediaLibrarySort.NEW_EPISODES to MR.strings.media_library_sort_new_episodes,
                )
                options.forEachIndexed { index, (value, label) ->
                    if (index > 0) GroupedDivider(startInset = 16.dp)
                    GroupedRow(
                        title = stringResource(label),
                        chevron = false,
                        trailing = {
                            if (value == sort) {
                                Icon(MaterialSymbols.Rounded.Check, null, tint = MaterialTheme.colorScheme.primary)
                            }
                        },
                        onClick = { onSort(value) },
                    )
                }
                GroupedDivider(startInset = 16.dp)
                GroupedSwitchRow(
                    title = stringResource(MR.strings.media_library_descending),
                    checked = descending,
                    onCheckedChange = onDescending,
                )
            }
            GroupedSection(header = stringResource(MR.strings.media_display_show)) {
                GroupedSwitchRow(
                    title = stringResource(MR.strings.media_library_show_continue),
                    checked = showContinue,
                    onCheckedChange = onShowContinue,
                )
                GroupedDivider(startInset = 16.dp)
                GroupedSwitchRow(
                    title = stringResource(MR.strings.media_library_show_counts),
                    checked = showCounts,
                    onCheckedChange = onShowCounts,
                )
            }
            if (groupSeasons != null) {
                GroupedSection {
                    GroupedSwitchRow(
                        title = stringResource(MR.strings.media_library_group_seasons),
                        checked = groupSeasons,
                        onCheckedChange = onGroupSeasons,
                    )
                }
                GroupedSectionFooter(stringResource(MR.strings.media_library_group_seasons_footer))
            }
            GroupedSection {
                GroupedRow(
                    title = stringResource(MR.strings.action_edit_categories),
                    icon = MaterialSymbols.Rounded.Edit,
                    onClick = {
                        onDismissRequest()
                        onEditCategories()
                    },
                )
            }
        }
    }
}

/** A one-field dialog. */
@Composable
fun TextInputDialog(
    title: String,
    onDismissRequest: () -> Unit,
    onConfirm: (String) -> Unit,
    placeholder: String? = null,
    initial: String = "",
) {
    var text by remember { mutableStateOf(initial) }
    AlertDialog(
        onDismissRequest = onDismissRequest,
        title = { Text(title) },
        text = {
            OutlinedTextField(
                value = text,
                onValueChange = { text = it },
                singleLine = true,
                placeholder = placeholder?.let { { Text(it) } },
                modifier = Modifier.fillMaxWidth(),
            )
        },
        confirmButton = {
            TextButton(enabled = text.isNotBlank(), onClick = { onConfirm(text.trim()) }) {
                Text(stringResource(MR.strings.action_ok))
            }
        },
        dismissButton = {
            TextButton(onClick = onDismissRequest) { Text(stringResource(MR.strings.action_cancel)) }
        },
    )
}
