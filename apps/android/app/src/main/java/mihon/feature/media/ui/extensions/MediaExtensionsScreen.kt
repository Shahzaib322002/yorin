package mihon.feature.media.ui.extensions

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.zacsweers.metrox.viewmodel.metroViewModel
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.util.Screen
import mihon.feature.jssources.FindRepositoriesButton
import mihon.feature.media.runtime.MediaRepoEntry
import mihon.feature.media.runtime.MediaSourceManager
import mihon.feature.media.stremio.ui.StremioAddonsContent
import mihon.feature.media.ui.MediaChips
import mihon.feature.media.ui.UnverifiedBadge
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import mihon.icons.materialsymbols.rounded.Hub
import mihon.icons.materialsymbols.rounded.Refresh
import mihon.icons.materialsymbols.rounded.Storage
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.IosSearchField
import tachiyomi.presentation.core.components.SegmentedPicker
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import tachiyomi.presentation.core.screens.EmptyScreenAction
import tachiyomi.presentation.core.screens.LoadingScreen
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.GroupedSectionHeader
import tachiyomi.presentation.core.theme.IosColors
import java.util.Locale

/** Extensions & Add-ons: media sources from every repository, and Stremio add-ons. */
class MediaExtensionsScreen(private val initialSegment: Int = 0) : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val viewModel = metroViewModel<MediaExtensionsViewModel>()
        val state by viewModel.state.collectAsStateWithLifecycle()
        val refreshing by viewModel.refreshing.collectAsStateWithLifecycle()
        val repos by viewModel.repositories.collectAsStateWithLifecycle()
        var segment by rememberSaveable { mutableIntStateOf(initialSegment) }

        Scaffold(
            topBar = {
                AppBar(
                    title = stringResource(MR.strings.media_extensions_title),
                    navigateUp = navigator::pop,
                    actions = {
                        if (segment == 0) {
                            IconButton(onClick = { navigator.push(MediaReposScreen()) }) {
                                Icon(MaterialSymbols.Rounded.Storage, stringResource(MR.strings.media_repositories))
                            }
                            IconButton(onClick = viewModel::refresh, enabled = !refreshing) {
                                Icon(MaterialSymbols.Rounded.Refresh, stringResource(MR.strings.action_webview_refresh))
                            }
                        }
                    },
                )
            },
            snackbarHost = { SnackbarHost(viewModel.snackbar) },
        ) { padding ->
            Column(Modifier.padding(padding)) {
                SegmentedPicker(
                    options = listOf(
                        stringResource(MR.strings.media_segment_sources),
                        stringResource(MR.strings.media_segment_addons),
                    ),
                    selectedIndex = segment,
                    onSelect = { segment = it },
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
                )
                if (segment == 1) {
                    StremioAddonsContent()
                    return@Column
                }
                IosSearchField(
                    query = state.query,
                    onQueryChange = viewModel::search,
                    placeholder = stringResource(MR.strings.action_search),
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                )
                when {
                    !state.loaded -> LoadingScreen()
                    state.sections.isEmpty && state.query.isBlank() -> EmptyScreen(
                        message = stringResource(MR.strings.media_extensions_empty),
                        icon = MaterialSymbols.Rounded.Storage,
                        actions = listOfNotNull(
                            // No repositories: add one (the apps ship none). Otherwise refresh ones that haven't
                            // loaded yet, so the screen is never a dead end, least of all with a remote.
                            if (repos.isEmpty()) {
                                null
                            } else {
                                EmptyScreenAction(MR.strings.action_webview_refresh, MaterialSymbols.Rounded.Refresh) {
                                    viewModel.refresh()
                                }
                            },
                            EmptyScreenAction(MR.strings.media_repositories, MaterialSymbols.Rounded.Storage) {
                                navigator.push(MediaReposScreen())
                            },
                        ),
                        footer = if (repos.isEmpty()) {
                            { FindRepositoriesButton() }
                        } else {
                            null
                        },
                    )
                    else -> SourcesList(
                        state = state,
                        onInstall = viewModel::install,
                        onUpdate = viewModel::update,
                        onUpdateAll = { viewModel.updateAll(state.sections.updates) },
                        onOpen = { navigator.push(MediaSourceSettingsScreen(it.sourceId)) },
                    )
                }
            }
        }
    }
}

@Composable
private fun SourcesList(
    state: MediaExtensionsViewModel.State,
    onInstall: (MediaRepoEntry) -> Unit,
    onUpdate: (MediaRepoEntry) -> Unit,
    onUpdateAll: () -> Unit,
    onOpen: (MediaRepoEntry) -> Unit,
) {
    val sections = state.sections
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
        if (state.broken.isNotEmpty()) {
            item(key = "broken") {
                GroupedSection(header = stringResource(MR.strings.media_broken_sources)) {
                    state.broken.forEachIndexed { index, broken ->
                        if (index > 0) GroupedDivider()
                        GroupedRow(
                            title = broken.name,
                            subtitle = broken.reason,
                            titleColor = IosColors.Red,
                            chevron = false,
                        )
                    }
                }
            }
        }
        if (sections.updates.isNotEmpty()) {
            item(key = "updates") {
                Column {
                    GroupedSectionHeader(
                        title = stringResource(MR.strings.ext_updates_pending),
                        trailing = {
                            TextButton(onClick = onUpdateAll) { Text(stringResource(MR.strings.media_update_all)) }
                        },
                    )
                    GroupedSection {
                        sections.updates.forEachIndexed { index, entry ->
                            if (index > 0) GroupedDivider()
                            EntryRow(entry, entry.sourceId in state.busy, stringResource(MR.strings.ext_update)) {
                                onUpdate(entry)
                            }
                        }
                    }
                }
            }
        }
        if (sections.installed.isNotEmpty()) {
            item(key = "installed") {
                GroupedSection(header = stringResource(MR.strings.ext_installed)) {
                    sections.installed.forEachIndexed { index, entry ->
                        if (index > 0) GroupedDivider()
                        EntryRow(entry, entry.sourceId in state.busy, null) { onOpen(entry) }
                    }
                }
            }
        }
        sections.available.forEach { (lang, entries) ->
            item(key = "lang-$lang") {
                GroupedSection(header = languageName(lang)) {
                    entries.forEachIndexed { index, entry ->
                        if (index > 0) GroupedDivider()
                        EntryRow(entry, entry.sourceId in state.busy, stringResource(MR.strings.action_install)) {
                            onInstall(entry)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun EntryRow(entry: MediaRepoEntry, busy: Boolean, action: String?, onClick: () -> Unit) {
    val haptic = LocalHapticFeedback.current
    GroupedRow(
        title = entry.name,
        subtitle = listOfNotNull(entry.version, entry.lang.uppercase().ifBlank { null }).joinToString(" · "),
        chevron = action == null,
        trailing = {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                MediaChips(entry.type)
                if (!entry.verified) UnverifiedBadge(stringResource(MR.strings.media_unverified))
                when {
                    busy -> CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                    action != null -> TextButton(
                        onClick = {
                            haptic.performHapticFeedback(HapticFeedbackType.Confirm)
                            onClick()
                        },
                    ) { Text(action) }
                }
            }
        },
        onClick = if (action == null) onClick else null,
    )
}

@Composable
private fun languageName(code: String): String = when (code) {
    "all" -> stringResource(MR.strings.all)
    "multi" -> stringResource(MR.strings.media_multi_language)
    else -> Locale.forLanguageTag(code).getDisplayName(Locale.getDefault()).ifBlank { code }
        .replaceFirstChar { it.titlecase(Locale.getDefault()) }
}
