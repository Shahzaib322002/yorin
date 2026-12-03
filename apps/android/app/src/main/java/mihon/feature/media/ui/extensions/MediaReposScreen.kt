package mihon.feature.media.ui.extensions

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.zacsweers.metrox.viewmodel.metroViewModel
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.util.Screen
import mihon.feature.jssources.FindRepositoriesButton
import mihon.feature.media.runtime.MediaRepoFormat
import mihon.feature.media.ui.UnverifiedBadge
import mihon.feature.media.ui.library.TextInputDialog
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import mihon.icons.materialsymbols.rounded.Delete
import mihon.icons.materialsymbols.rounded.Storage
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import tachiyomi.presentation.core.screens.EmptyScreenAction
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.IosColors

/** Media repositories: add by URL (the format is detected) and remove. */
class MediaReposScreen : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val viewModel = metroViewModel<MediaExtensionsViewModel>()
        val repos by viewModel.repositories.collectAsStateWithLifecycle()
        val errors by viewModel.repositoryErrors.collectAsStateWithLifecycle()
        var adding by rememberSaveable { mutableStateOf(false) }
        var removing by rememberSaveable { mutableStateOf<String?>(null) }

        Scaffold(
            topBar = {
                AppBar(
                    title = stringResource(MR.strings.media_repositories),
                    navigateUp = navigator::pop,
                    actions = {
                        IconButton(onClick = { adding = true }) {
                            Icon(MaterialSymbols.Rounded.Add, stringResource(MR.strings.media_repo_add))
                        }
                    },
                )
            },
            snackbarHost = { SnackbarHost(viewModel.snackbar) },
        ) { padding ->
            if (repos.isEmpty()) {
                EmptyScreen(
                    message = stringResource(MR.strings.media_repo_empty),
                    icon = MaterialSymbols.Rounded.Storage,
                    modifier = Modifier.padding(padding),
                    actions = listOf(
                        EmptyScreenAction(MR.strings.media_repo_add, MaterialSymbols.Rounded.Add) { adding = true },
                    ),
                    footer = { FindRepositoriesButton() },
                )
                return@Scaffold
            }
            LazyColumn(
                modifier = Modifier.fillMaxSize().padding(padding),
                contentPadding = PaddingValues(bottom = 24.dp),
            ) {
                item {
                    GroupedSection(footer = stringResource(MR.strings.media_repo_footer)) {
                        repos.forEachIndexed { index, repo ->
                            if (index > 0) GroupedDivider()
                            val zangetsu = MediaRepoFormat.fromKind(repo.kind) == MediaRepoFormat.ZANGETSU
                            val format = context.stringResource(
                                MediaExtensionsViewModel.formatLabel(MediaRepoFormat.fromKind(repo.kind)),
                            )
                            val name = repo.name.ifBlank { MediaSourceGroups.repoLabel(repo.url) }
                            GroupedRow(
                                title = name,
                                subtitle = errors[repo.url]?.let { stringResource(MR.strings.media_repo_error, it) }
                                    ?: "$format · ${repo.url}",
                                chevron = false,
                                trailing = {
                                    if (zangetsu) UnverifiedBadge(stringResource(MR.strings.media_unverified))
                                    IconButton(onClick = { removing = repo.url }) {
                                        Icon(
                                            MaterialSymbols.Rounded.Delete,
                                            stringResource(MR.strings.action_delete),
                                            tint = IosColors.Red,
                                        )
                                    }
                                },
                            )
                        }
                    }
                }
                item {
                    Box(Modifier.fillMaxWidth().padding(top = 4.dp), contentAlignment = Alignment.Center) {
                        FindRepositoriesButton()
                    }
                }
            }
        }

        if (adding) {
            TextInputDialog(
                title = stringResource(MR.strings.media_repo_add),
                placeholder = "https://…/media.json",
                onDismissRequest = { adding = false },
                onConfirm = { url -> viewModel.addRepository(url) { added -> if (added) adding = false } },
            )
        }
        removing?.let { url ->
            AlertDialog(
                onDismissRequest = { removing = null },
                title = { Text(stringResource(MR.strings.media_repo_remove_title)) },
                text = { Text(stringResource(MR.strings.media_repo_remove_message)) },
                confirmButton = {
                    TextButton(
                        onClick = {
                            viewModel.removeRepository(url)
                            removing = null
                        },
                    ) { Text(stringResource(MR.strings.action_delete)) }
                },
                dismissButton = {
                    TextButton(onClick = { removing = null }) { Text(stringResource(MR.strings.action_cancel)) }
                },
            )
        }
    }
}
