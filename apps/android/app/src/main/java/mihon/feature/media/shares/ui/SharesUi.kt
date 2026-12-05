package mihon.feature.media.shares.ui

import android.text.format.Formatter
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.util.Screen
import kotlinx.coroutines.CancellationException
import mihon.app.di.appGraph
import mihon.feature.media.shares.ShareEntry
import mihon.feature.media.shares.ShareRecord
import mihon.feature.media.shares.ShareRules
import mihon.feature.media.ui.detail.MediaDetailScreen
import mihon.feature.media.ui.mediaErrorMessage
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Delete
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.IosSearchField
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import tachiyomi.presentation.core.screens.LoadingScreen
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.IosColors

/** Extensions & Add-ons › Servers: the shared folders under the servers; a tap browses one. Nothing when none. */
@Composable
fun MediaSharesSection() {
    val navigator = LocalNavigator.currentOrThrow
    val shares = LocalContext.current.appGraph.shares
    val list by shares.shares.collectAsState()
    var removing by remember { mutableStateOf<ShareRecord?>(null) }
    if (list.isEmpty()) return
    GroupedSection(header = stringResource(MR.strings.shares_title)) {
        list.forEachIndexed { index, share ->
            if (index > 0) GroupedDivider()
            ShareRow(
                share = share,
                ready = shares.hasPassword(share),
                trailing = {
                    IconButton(onClick = { removing = share }) {
                        Icon(
                            MaterialSymbols.Rounded.Delete,
                            contentDescription = stringResource(MR.strings.shares_remove),
                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                },
                onClick = { navigator.push(ShareFolderScreen(share.sourceId, "/")) },
            )
        }
    }
    removing?.let { share ->
        AlertDialog(
            onDismissRequest = { removing = null },
            title = { Text(stringResource(MR.strings.jellyfin_remove_title, share.name)) },
            text = { Text(stringResource(MR.strings.shares_remove_message)) },
            confirmButton = {
                TextButton(
                    onClick = {
                        shares.remove(share.sourceId)
                        removing = null
                    },
                ) { Text(stringResource(MR.strings.shares_remove), color = IosColors.Red) }
            },
            dismissButton = {
                TextButton(onClick = { removing = null }) { Text(stringResource(MR.strings.action_cancel)) }
            },
        )
    }
}

@Composable
private fun ShareRow(
    share: ShareRecord,
    ready: Boolean,
    trailing: (@Composable () -> Unit)? = null,
    onClick: () -> Unit,
) {
    GroupedRow(
        title = share.name,
        subtitle = if (ready) share.subtitle else stringResource(MR.strings.shares_password_missing),
        trailing = trailing,
        chevron = trailing == null,
        onClick = onClick,
    )
}

/**
 * One folder of a share: its folders, then its video files (title, file name, size, subtitles), with a search of this
 * folder. A video opens its page, where Play starts it; it lands in Continue watching as its own title.
 */
class ShareFolderScreen(private val sourceId: Long, private val path: String) : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val shares = context.appGraph.shares
        val record = shares.record(sourceId)
        var query by rememberSaveable { mutableStateOf("") }
        var attempt by remember { mutableIntStateOf(0) }
        var loaded by remember { mutableStateOf<Result<List<ShareEntry>>?>(null) }

        LaunchedEffect(attempt) {
            loaded = try {
                Result.success(shares.browser(sourceId).list(path))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Result.failure(e)
            }
        }

        Scaffold(
            topBar = {
                AppBar(
                    title = if (path == "/") {
                        record?.name ?: stringResource(MR.strings.shares_title)
                    } else {
                        ShareRules.lastSegment(path)
                    },
                    navigateUp = navigator::pop,
                )
            },
        ) { padding ->
            Column(Modifier.padding(padding)) {
                IosSearchField(
                    query = query,
                    onQueryChange = { query = it },
                    placeholder = stringResource(MR.strings.shares_search_placeholder),
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                )
                val current = loaded
                when {
                    current == null -> LoadingScreen()
                    current.isFailure -> EmptyScreen(
                        message = mediaErrorMessage(context, current.exceptionOrNull()!!),
                    )
                    else -> {
                        val shown = ShareRules.search(current.getOrThrow(), query)
                        if (shown.isEmpty()) {
                            EmptyScreen(stringResource(MR.strings.shares_empty_folder))
                        } else {
                            LazyColumn(
                                contentPadding = PaddingValues(bottom = 32.dp),
                                modifier = Modifier.fillMaxSize(),
                            ) {
                                item(key = "entries") {
                                    GroupedSection {
                                        shown.forEachIndexed { index, entry ->
                                            if (index > 0) GroupedDivider()
                                            if (entry.folder) {
                                                GroupedRow(
                                                    title = entry.name,
                                                    chevron = true,
                                                    onClick = {
                                                        navigator.push(ShareFolderScreen(sourceId, entry.path))
                                                    },
                                                )
                                            } else {
                                                GroupedRow(
                                                    title = entry.title,
                                                    subtitle = details(context, entry),
                                                    chevron = true,
                                                    onClick = {
                                                        navigator.push(
                                                            MediaDetailScreen(sourceId, entry.path, entry.title, null),
                                                        )
                                                    },
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private fun details(context: android.content.Context, entry: ShareEntry): String = buildList {
        add(entry.name)
        entry.size?.let { add(Formatter.formatShortFileSize(context, it)) }
        if (entry.subtitles.isNotEmpty()) add("${entry.subtitles.size} sub")
    }.joinToString(" · ")
}
