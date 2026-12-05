package mihon.feature.library

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.icerock.moko.resources.StringResource
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import dev.zacsweers.metrox.viewmodel.metroViewModel
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.util.Screen
import eu.kanade.tachiyomi.data.download.DownloadManager
import eu.kanade.tachiyomi.data.track.TrackerManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import mihon.icons.materialsymbols.rounded.Close
import mihon.icons.materialsymbols.rounded.Delete
import mihon.icons.materialsymbols.rounded.KeyboardArrowDown
import tachiyomi.domain.category.interactor.GetCategories
import tachiyomi.domain.library.model.LibraryManga
import tachiyomi.domain.manga.interactor.GetLibraryManga
import tachiyomi.domain.source.service.SourceManager
import tachiyomi.domain.track.interactor.GetTracksPerManga
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.SegmentedPicker
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.pluralStringResource
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.GroupedSectionFooter
import tachiyomi.presentation.core.theme.GroupedSectionHeader
import tachiyomi.presentation.core.theme.GroupedSeparator
import tachiyomi.presentation.core.theme.groupedRow
import kotlin.time.Clock

val TrackBadge.title: StringResource
    get() = when (this) {
        TrackBadge.PlanToRead -> MR.strings.plan_to_read
        TrackBadge.Reading -> MR.strings.reading
        TrackBadge.OnHold -> MR.strings.on_hold
        TrackBadge.Dropped -> MR.strings.dropped
        TrackBadge.Completed -> MR.strings.completed
    }

/** One line describing the rules, for lists. */
@Composable
fun smartCategorySummary(category: SmartCategory, sourceNames: Map<Long, String>): String {
    if (category.rules.isEmpty()) return stringResource(MR.strings.smart_summary_no_rules)
    val joiner = stringResource(if (category.matchAll) MR.strings.smart_summary_and else MR.strings.smart_summary_or)
    return category.rules.map { describeSmartRule(it, sourceNames) }.joinToString(" $joiner ")
}

@Composable
private fun describeSmartRule(rule: SmartRule, sourceNames: Map<Long, String>): String = when (rule.kind) {
    SmartRule.Kind.UnreadAtLeast -> stringResource(MR.strings.smart_summary_unread, rule.value.toInt())
    SmartRule.Kind.HasUnread -> stringResource(MR.strings.smart_summary_has_unread)
    SmartRule.Kind.GenreIs -> stringResource(MR.strings.smart_summary_genre_is, rule.text.ifEmpty { "…" })
    SmartRule.Kind.GenreIsNot -> stringResource(MR.strings.smart_summary_genre_is_not, rule.text.ifEmpty { "…" })
    SmartRule.Kind.SourceIs -> stringResource(
        MR.strings.smart_summary_source,
        sourceNames[rule.value] ?: stringResource(MR.strings.smart_summary_a_source),
    )
    SmartRule.Kind.TrackerStatus -> stringResource(
        MR.strings.smart_summary_tracker,
        (
            TrackBadge.entries.getOrNull(rule.value.toInt())?.let { stringResource(it.title) }
                ?: stringResource(MR.strings.smart_summary_any)
            ).lowercase(),
    )
    SmartRule.Kind.SourceStatus -> stringResource(sourceStatusTitle(rule.value)).lowercase()
    SmartRule.Kind.UpdatedWithin -> stringResource(MR.strings.smart_summary_updated, days(rule.value))
    SmartRule.Kind.LastReadWithin -> stringResource(MR.strings.smart_summary_read_within, days(rule.value))
    SmartRule.Kind.LastReadOlderThan -> stringResource(MR.strings.smart_summary_not_read, days(rule.value))
    SmartRule.Kind.Downloaded -> stringResource(MR.strings.smart_summary_downloaded)
    SmartRule.Kind.InCategory -> stringResource(
        MR.strings.smart_summary_in,
        rule.text.ifEmpty { stringResource(MR.strings.smart_summary_a_category) },
    )
}

@Composable
private fun days(value: Long): String = if (value == 1L) {
    stringResource(MR.strings.smart_summary_day)
} else {
    pluralStringResource(MR.plurals.day, value.toInt(), value.toInt())
}

private fun sourceStatusTitle(value: Long): StringResource =
    SmartRule.sourceStatuses.firstOrNull { it.first == value }?.second ?: MR.strings.unknown

/** What the rule pickers offer: the library's sources and genres and the stored categories. */
@Immutable
data class SmartRuleChoices(
    val sources: List<Pair<Long, String>> = emptyList(),
    val genres: List<String> = emptyList(),
    val categories: List<String> = emptyList(),
)

private data class EditorLibrary(
    val items: List<LibraryManga>,
    val context: SmartRuleContext,
    val choices: SmartRuleChoices,
)

@Inject
@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
class SmartCategoryEditorViewModel(
    private val preferences: SmartCategoryPreferences,
    private val extrasPreferences: LibraryExtrasPreferences,
    getLibraryManga: GetLibraryManga,
    getCategories: GetCategories,
    getTracksPerManga: GetTracksPerManga,
    trackerManager: TrackerManager,
    downloadManager: DownloadManager,
    sourceManager: SourceManager,
) : ViewModel() {

    val draft = MutableStateFlow<SmartCategory?>(null)

    var isNew = false
        private set

    private val library = combine(
        getLibraryManga.subscribe().map { list -> list.distinctBy { it.id } },
        getCategories.subscribe(),
        getTracksPerManga.subscribe(),
    ) { items, categories, tracks ->
        val downloads = downloadManager.getDownloadCounts(items.map { it.manga })
        val context = SmartRuleContext(
            now = Clock.System.now(),
            downloadedIds = downloads.filterValues { it > 0 }.keys,
            trackStatuses = tracks.mapValues { (_, list) -> TrackBadge.all(list, trackerManager) },
            categoryNames = categories.associate { it.id to it.name },
        )
        val sources = items.map { it.manga.source }.distinct()
            .map { it to sourceManager.getOrStub(it).name }
            .sortedBy { it.second.lowercase() }
        val genres = items.flatMap { it.manga.genre.orEmpty() }
            .flatMap { it.split(',') }
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinctBy { it.lowercase() }
            .sortedBy { it.lowercase() }
        val choices = SmartRuleChoices(
            sources = sources,
            genres = genres,
            categories = categories.filterNot { it.isSystemCategory }.map { it.name },
        )
        EditorLibrary(items, context, choices)
    }
        .flowOn(Dispatchers.Default)
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    val choices: StateFlow<SmartRuleChoices> = library.map { it?.choices ?: SmartRuleChoices() }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), SmartRuleChoices())

    /** How many series the draft matches now, or null while the library loads. */
    val matchCount: StateFlow<Int?> = combine(library, draft) { library, draft ->
        if (library == null || draft == null) return@combine null
        library.items.count { SmartCategoryLogic.matches(it, draft, library.context) }
    }
        .flowOn(Dispatchers.Default)
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    fun load(id: String?) {
        if (draft.value != null) return
        val existing = id?.let { preferences.get().find { it.id == id } }
        isNew = existing == null
        draft.value = existing ?: SmartCategory(name = "", rules = emptyList())
    }

    fun update(transform: (SmartCategory) -> SmartCategory) = draft.update { it?.let(transform) }

    fun applyPreset(preset: SmartPreset, name: String) {
        val stalledDays = extrasPreferences.stalledDays.get().takeIf { it > 0 } ?: 30
        update { it.copy(name = name, rules = preset.rules(stalledDays)) }
    }

    fun save() {
        draft.value?.let { preferences.save(it.copy(name = it.name.trim())) }
    }

    fun delete() {
        draft.value?.let { preferences.delete(it.id) }
    }
}

/** Creates ([id] null) or edits a smart category: presets, name, all or any, and the rules with a live count. */
class SmartCategoryEditorScreen(private val id: String? = null) : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val viewModel = metroViewModel<SmartCategoryEditorViewModel>()
        LaunchedEffect(Unit) { viewModel.load(id) }
        val draft by viewModel.draft.collectAsStateWithLifecycle()
        val choices by viewModel.choices.collectAsStateWithLifecycle()
        val matchCount by viewModel.matchCount.collectAsStateWithLifecycle()
        var confirmDelete by remember { mutableStateOf(false) }
        val category = draft

        Scaffold(
            topBar = { scrollBehavior ->
                AppBar(
                    title = stringResource(
                        if (viewModel.isNew) MR.strings.smart_category_add else MR.strings.smart_category_edit,
                    ),
                    navigateUp = navigator::pop,
                    actions = {
                        if (!viewModel.isNew) {
                            IconButton(onClick = { confirmDelete = true }) {
                                Icon(MaterialSymbols.Rounded.Delete, stringResource(MR.strings.action_delete))
                            }
                        }
                        TextButton(
                            enabled = category != null && category.name.isNotBlank(),
                            onClick = {
                                viewModel.save()
                                navigator.pop()
                            },
                        ) {
                            Text(stringResource(MR.strings.action_save))
                        }
                    },
                    scrollBehavior = scrollBehavior,
                )
            },
        ) { padding ->
            if (category == null) return@Scaffold
            SmartCategoryEditor(
                category = category,
                isNew = viewModel.isNew,
                choices = choices,
                matchCount = matchCount,
                onChange = viewModel::update,
                onPreset = viewModel::applyPreset,
                contentPadding = padding,
            )
        }

        if (confirmDelete && category != null) {
            AlertDialog(
                onDismissRequest = { confirmDelete = false },
                title = { Text(stringResource(MR.strings.smart_category_delete)) },
                text = { Text(stringResource(MR.strings.smart_category_delete_message, category.name)) },
                confirmButton = {
                    TextButton(
                        onClick = {
                            confirmDelete = false
                            viewModel.delete()
                            navigator.pop()
                        },
                    ) {
                        Text(stringResource(MR.strings.action_delete))
                    }
                },
                dismissButton = {
                    TextButton(onClick = { confirmDelete = false }) { Text(stringResource(MR.strings.action_cancel)) }
                },
            )
        }
    }
}

@Composable
private fun SmartCategoryEditor(
    category: SmartCategory,
    isNew: Boolean,
    choices: SmartRuleChoices,
    matchCount: Int?,
    onChange: ((SmartCategory) -> SmartCategory) -> Unit,
    onPreset: (SmartPreset, String) -> Unit,
    contentPadding: PaddingValues,
) {
    LazyColumn(
        contentPadding = PaddingValues(bottom = contentPadding.calculateBottomPadding() + 24.dp),
        modifier = Modifier.fillMaxSize().padding(top = contentPadding.calculateTopPadding()),
    ) {
        if (isNew && category.rules.isEmpty()) {
            item { GroupedSectionHeader(stringResource(MR.strings.smart_category_start_from)) }
            itemsIndexed(SmartPreset.entries) { index, preset ->
                val name = stringResource(preset.title)
                GroupedRow(
                    title = name,
                    subtitle = stringResource(preset.description),
                    chevron = false,
                    onClick = { onPreset(preset, name) },
                    modifier = Modifier.groupedRow(index, SmartPreset.entries.size),
                )
            }
        }
        item {
            GroupedSection(header = stringResource(MR.strings.name)) {
                OutlinedTextField(
                    value = category.name,
                    onValueChange = { name -> onChange { it.copy(name = name) } },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth().padding(12.dp),
                )
            }
            GroupedSection(header = stringResource(MR.strings.smart_category_match)) {
                SegmentedPicker(
                    options = listOf(
                        stringResource(MR.strings.smart_category_match_all),
                        stringResource(MR.strings.smart_category_match_any),
                    ),
                    selectedIndex = if (category.matchAll) 0 else 1,
                    onSelect = { index -> onChange { it.copy(matchAll = index == 0) } },
                    modifier = Modifier.padding(12.dp),
                )
            }
            GroupedSectionHeader(stringResource(MR.strings.smart_category_rules))
        }
        itemsIndexed(category.rules) { index, rule ->
            if (index > 0) GroupedSeparator()
            SmartRuleRow(
                rule = rule,
                choices = choices,
                onChange = { updated ->
                    onChange { it.copy(rules = it.rules.toMutableList().apply { set(index, updated) }) }
                },
                onRemove = {
                    onChange { it.copy(rules = it.rules.toMutableList().apply { removeAt(index) }) }
                },
                modifier = Modifier.groupedRow(index, category.rules.size + 1),
            )
        }
        item {
            if (category.rules.isNotEmpty()) GroupedSeparator()
            Box(Modifier.groupedRow(category.rules.size, category.rules.size + 1)) {
                var adding by remember { mutableStateOf(false) }
                GroupedRow(
                    title = stringResource(MR.strings.smart_category_add_rule),
                    titleColor = MaterialTheme.colorScheme.primary,
                    chevron = false,
                    trailing = {
                        Icon(MaterialSymbols.Rounded.Add, null, tint = MaterialTheme.colorScheme.primary)
                    },
                    onClick = { adding = true },
                )
                DropdownMenu(expanded = adding, onDismissRequest = { adding = false }) {
                    SmartRule.Kind.entries.forEach { kind ->
                        DropdownMenuItem(
                            text = { Text(stringResource(kind.title)) },
                            onClick = {
                                adding = false
                                onChange { it.copy(rules = it.rules + SmartRule(kind)) }
                            },
                        )
                    }
                }
            }
            GroupedSectionFooter(
                if (category.rules.isEmpty() || matchCount == null) {
                    stringResource(MR.strings.smart_category_rules_footer)
                } else {
                    pluralStringResource(MR.plurals.smart_category_matches, matchCount, matchCount)
                },
            )
            Spacer(Modifier.height(8.dp))
        }
    }
}

@Composable
private fun SmartRuleRow(
    rule: SmartRule,
    choices: SmartRuleChoices,
    onChange: (SmartRule) -> Unit,
    onRemove: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(modifier = modifier) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth().padding(start = 4.dp, end = 4.dp, top = 4.dp),
        ) {
            ChoiceButton(
                label = stringResource(rule.kind.title),
                options = SmartRule.Kind.entries.map { stringResource(it.title) },
                onSelect = { index ->
                    val kind = SmartRule.Kind.entries[index]
                    if (kind != rule.kind) onChange(SmartRule(kind))
                },
                modifier = Modifier.weight(1f),
            )
            IconButton(onClick = onRemove) {
                Icon(
                    MaterialSymbols.Rounded.Close,
                    contentDescription = stringResource(MR.strings.action_remove),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
        Box(Modifier.padding(start = 4.dp, end = 16.dp, bottom = 8.dp)) {
            RuleValue(rule, choices, onChange)
        }
    }
}

@Composable
private fun RuleValue(rule: SmartRule, choices: SmartRuleChoices, onChange: (SmartRule) -> Unit) {
    when (rule.kind) {
        SmartRule.Kind.HasUnread, SmartRule.Kind.Downloaded -> {}
        SmartRule.Kind.UnreadAtLeast -> Stepper(rule.value.toString(), rule.value) { onChange(rule.copy(value = it)) }
        SmartRule.Kind.UpdatedWithin, SmartRule.Kind.LastReadWithin, SmartRule.Kind.LastReadOlderThan ->
            Stepper(pluralStringResource(MR.plurals.day, rule.value.toInt(), rule.value.toInt()), rule.value) {
                onChange(rule.copy(value = it))
            }
        SmartRule.Kind.GenreIs, SmartRule.Kind.GenreIsNot -> {
            var picking by remember { mutableStateOf(false) }
            OutlinedTextField(
                value = rule.text,
                onValueChange = { onChange(rule.copy(text = it)) },
                singleLine = true,
                placeholder = { Text(stringResource(MR.strings.smart_category_genre)) },
                trailingIcon = if (choices.genres.isEmpty()) {
                    null
                } else {
                    {
                        Box {
                            IconButton(onClick = { picking = true }) {
                                Icon(
                                    MaterialSymbols.Rounded.KeyboardArrowDown,
                                    stringResource(MR.strings.smart_category_pick),
                                )
                            }
                            DropdownMenu(expanded = picking, onDismissRequest = { picking = false }) {
                                choices.genres.forEach { genre ->
                                    DropdownMenuItem(
                                        text = { Text(genre) },
                                        onClick = {
                                            picking = false
                                            onChange(rule.copy(text = genre))
                                        },
                                    )
                                }
                            }
                        }
                    }
                },
                modifier = Modifier.fillMaxWidth().padding(start = 12.dp),
            )
        }
        SmartRule.Kind.SourceIs -> ChoiceButton(
            label = choices.sources.firstOrNull { it.first == rule.value }?.second
                ?: stringResource(MR.strings.smart_category_pick),
            options = choices.sources.map { it.second },
            onSelect = { onChange(rule.copy(value = choices.sources[it].first)) },
        )
        SmartRule.Kind.TrackerStatus -> ChoiceButton(
            label = TrackBadge.entries.getOrNull(rule.value.toInt())?.let { stringResource(it.title) }
                ?: stringResource(MR.strings.smart_category_pick),
            options = TrackBadge.entries.map { stringResource(it.title) },
            onSelect = { onChange(rule.copy(value = it.toLong())) },
        )
        SmartRule.Kind.SourceStatus -> ChoiceButton(
            label = stringResource(sourceStatusTitle(rule.value)),
            options = SmartRule.sourceStatuses.map { stringResource(it.second) },
            onSelect = { onChange(rule.copy(value = SmartRule.sourceStatuses[it].first)) },
        )
        SmartRule.Kind.InCategory -> ChoiceButton(
            label = rule.text.ifEmpty { stringResource(MR.strings.smart_category_pick) },
            options = choices.categories,
            onSelect = { onChange(rule.copy(text = choices.categories[it])) },
        )
    }
}

@Composable
private fun ChoiceButton(
    label: String,
    options: List<String>,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    var expanded by remember { mutableStateOf(false) }
    Box(modifier) {
        TextButton(onClick = { expanded = true }, enabled = options.isNotEmpty()) {
            Text(label, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
            Icon(MaterialSymbols.Rounded.KeyboardArrowDown, null, modifier = Modifier.size(20.dp))
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            options.forEachIndexed { index, option ->
                DropdownMenuItem(
                    text = { Text(option) },
                    onClick = {
                        expanded = false
                        onSelect(index)
                    },
                )
            }
        }
    }
}

@Composable
private fun Stepper(label: String, value: Long, onChange: (Long) -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        modifier = Modifier.padding(start = 4.dp),
    ) {
        TextButton(onClick = { onChange((value - 1).coerceAtLeast(1)) }, enabled = value > 1) { Text("−") }
        Text(label, style = MaterialTheme.typography.bodyLarge)
        TextButton(onClick = { onChange(value + 1) }) { Text("+") }
    }
}

/** A smart category's row on the categories screen: its rules and whether the library shows it. */
@Composable
fun SmartCategoryRowContent(
    category: SmartCategory,
    sourceNames: Map<Long, String>,
    modifier: Modifier = Modifier,
) {
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(1.dp)) {
        Text(category.displayName, style = MaterialTheme.typography.bodyLarge)
        Text(
            smartCategorySummary(category, sourceNames),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
    }
}
