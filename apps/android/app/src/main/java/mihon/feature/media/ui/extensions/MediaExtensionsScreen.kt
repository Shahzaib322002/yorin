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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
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
import eu.kanade.tachiyomi.animesource.ConfigurableAnimeSource
import mihon.feature.jssources.FindRepositoriesButton
import mihon.feature.media.aniyomi.AniyomiExtensionActions
import mihon.feature.media.aniyomi.AniyomiSourcePreferencesScreen
import mihon.feature.media.aniyomi.aniyomiExtensionItems
import mihon.feature.media.jellyfin.ui.MediaServersContent
import mihon.feature.media.nuvio.ui.NuvioPluginsContent
import mihon.feature.media.runtime.MediaRepoEntry
import mihon.feature.media.runtime.MediaSourceManager
import mihon.feature.media.stremio.ui.StremioAddonsContent
import mihon.feature.media.ui.MediaChips
import mihon.feature.media.ui.UnverifiedBadge
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Refresh
import mihon.icons.materialsymbols.rounded.Storage
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.IosSearchField
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.pluralStringResource
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import tachiyomi.presentation.core.screens.EmptyScreenAction
import tachiyomi.presentation.core.screens.LoadingScreen
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.GroupedSectionHeader
import tachiyomi.presentation.core.theme.IosColors
import java.util.Locale

/** The sections of the Sources hub, in its order. */
enum class SourcesSection { SOURCES, ADDONS, SERVERS, PLUGINS, STREAMING }

/**
 * Sources: a hub of big cards (anime and manga sources, Stremio add-ons, plugins, your servers and folders, streaming
 * setup), each saying what it is for and how it stands; a card opens its section. [section] opens one directly, with
 * its Add sheet when [startAdding].
 */
class MediaExtensionsScreen(
    private val section: SourcesSection? = null,
    private val startAdding: Boolean = false,
) : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        when (val shown = section) {
            null -> SourcesHub(onOpen = { open, add -> navigator.push(MediaExtensionsScreen(open, add)) })
            SourcesSection.SOURCES -> SourcesSectionPage()
            else -> Scaffold(
                topBar = { AppBar(title = sectionTitle(shown), navigateUp = navigator::pop) },
            ) { padding ->
                Column(Modifier.padding(padding)) {
                    when (shown) {
                        SourcesSection.ADDONS -> StremioAddonsContent(startAdding)
                        SourcesSection.SERVERS -> MediaServersContent(startAdding)
                        SourcesSection.PLUGINS -> NuvioPluginsContent(startAdding)
                        else -> StreamingSetupContent()
                    }
                }
            }
        }
    }

    @Composable
    private fun SourcesSectionPage() {
        val navigator = LocalNavigator.currentOrThrow
        val viewModel = metroViewModel<MediaExtensionsViewModel>()
        val state by viewModel.state.collectAsStateWithLifecycle()
        val refreshing by viewModel.refreshing.collectAsStateWithLifecycle()
        val repos by viewModel.repositories.collectAsStateWithLifecycle()
        LaunchedEffect(Unit) { if (startAdding) navigator.push(MediaReposScreen()) }

        Scaffold(
            topBar = {
                AppBar(
                    title = stringResource(MR.strings.hub_sources),
                    navigateUp = navigator::pop,
                    actions = {
                        IconButton(onClick = viewModel::refresh, enabled = !refreshing) {
                            Icon(MaterialSymbols.Rounded.Refresh, stringResource(MR.strings.action_webview_refresh))
                        }
                    },
                )
            },
            snackbarHost = { SnackbarHost(viewModel.snackbar) },
        ) { padding ->
            Column(Modifier.padding(padding)) {
                IosSearchField(
                    query = state.query,
                    onQueryChange = viewModel::search,
                    placeholder = stringResource(MR.strings.action_search),
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                )
                when {
                    !state.loaded -> LoadingScreen()
                    state.sections.isEmpty && state.anime.isEmpty && state.query.isBlank() -> EmptyScreen(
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
                            EmptyScreenAction(MR.strings.hub_manage_repositories, MaterialSymbols.Rounded.Storage) {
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
                        repositories = repos.size,
                        onRepositories = { navigator.push(MediaReposScreen()) },
                        onInstall = viewModel::install,
                        onUpdate = viewModel::update,
                        onUpdateAll = { viewModel.updateAll(state.sections.updates) },
                        onOpen = { navigator.push(MediaSourceSettingsScreen(it.sourceId)) },
                        animeActions = AniyomiExtensionActions(
                            install = viewModel::installAnime,
                            updateAll = viewModel::updateAllAnime,
                            uninstall = viewModel::uninstallAnime,
                            trust = viewModel::trustAnime,
                            open = { extension ->
                                extension.sources.firstOrNull { it is ConfigurableAnimeSource }
                                    ?.let { navigator.push(AniyomiSourcePreferencesScreen(it.id)) }
                            },
                        ),
                    )
                }
            }
        }
    }
}

@Composable
private fun sectionTitle(section: SourcesSection): String = stringResource(
    when (section) {
        SourcesSection.SOURCES -> MR.strings.hub_sources
        SourcesSection.ADDONS -> MR.strings.hub_addons
        SourcesSection.SERVERS -> MR.strings.hub_servers
        SourcesSection.PLUGINS -> MR.strings.hub_plugins
        SourcesSection.STREAMING -> MR.strings.hub_streaming
    },
)

@Composable
private fun SourcesList(
    state: MediaExtensionsViewModel.State,
    repositories: Int,
    onRepositories: () -> Unit,
    onInstall: (MediaRepoEntry) -> Unit,
    onUpdate: (MediaRepoEntry) -> Unit,
    onUpdateAll: () -> Unit,
    onOpen: (MediaRepoEntry) -> Unit,
    animeActions: AniyomiExtensionActions,
) {
    val sections = state.sections
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
        item(key = "repositories") {
            GroupedSection {
                GroupedRow(
                    title = stringResource(MR.strings.hub_manage_repositories),
                    icon = MaterialSymbols.Rounded.Storage,
                    value = pluralStringResource(MR.plurals.hub_repositories, repositories, repositories),
                    onClick = onRepositories,
                )
            }
        }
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
        aniyomiExtensionItems(state.anime, state.animeSteps, animeActions)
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
