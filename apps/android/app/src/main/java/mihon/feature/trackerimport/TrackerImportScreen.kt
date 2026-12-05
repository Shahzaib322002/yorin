package mihon.feature.trackerimport

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.icerock.moko.resources.StringResource
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.util.Screen
import eu.kanade.tachiyomi.ui.browse.source.globalsearch.GlobalSearchScreen
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.ui.search.LocalSearchScope
import mihon.feature.media.ui.search.MediaSearchScreen
import mihon.feature.media.ui.search.SearchScope
import mihon.feature.media.ui.search.SearchScopeState
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.LoadingScreen

/** Settings › Tracking › Import from trackers: the lists' preview with a switch per status, progress, results. */
class TrackerImportScreen : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val manager = remember { context.appGraph.trackerImportManager }
        val phase by manager.phase.collectAsStateWithLifecycle()
        val scope = rememberCoroutineScope()
        val off = remember { mutableStateOf(setOf<Pair<ImportKind, ImportStatus>>()) }

        LaunchedEffect(Unit) {
            if (manager.phase.value is TrackerImportManager.Phase.Idle) manager.load()
        }

        Scaffold(
            topBar = { scrollBehavior ->
                AppBar(
                    title = stringResource(MR.strings.tracker_import_title),
                    navigateUp = {
                        manager.reset()
                        navigator.pop()
                    },
                    scrollBehavior = scrollBehavior,
                )
            },
        ) { padding ->
            when (val current = phase) {
                TrackerImportManager.Phase.Idle, TrackerImportManager.Phase.Loading -> LoadingScreen(
                    Modifier.padding(padding),
                )
                is TrackerImportManager.Phase.Preview -> LazyColumn(contentPadding = padding) {
                    preview(current, off.value) { key, on -> off.value = if (on) off.value - key else off.value + key }
                    item {
                        val chosen = current.items.filter { (it.kind to it.status) !in off.value }
                        Button(
                            onClick = {
                                if (manager.prepare(chosen)) TrackerImportWorker.start(context)
                            },
                            enabled = chosen.isNotEmpty(),
                            modifier = Modifier.fillMaxWidth().padding(16.dp),
                        ) {
                            Text(stringResource(MR.strings.tracker_import_start, chosen.size))
                        }
                    }
                }
                is TrackerImportManager.Phase.Running -> Column(
                    modifier = Modifier.padding(padding).padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Text(stringResource(MR.strings.tracker_import_running, current.done + 1, current.total))
                    LinearProgressIndicator(
                        progress = { if (current.total == 0) 0f else current.done.toFloat() / current.total },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    current.title?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
                    Text(
                        stringResource(MR.strings.tracker_import_background),
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
                is TrackerImportManager.Phase.Done -> LazyColumn(contentPadding = padding) {
                    results(current.results) { result ->
                        if (result.kind == ImportKind.MANGA) {
                            navigator.push(GlobalSearchScreen(result.title))
                        } else {
                            navigator.push(MediaQueryScreen(result.title, result.kind))
                        }
                    }
                    item {
                        TextButton(
                            onClick = { scope.launch { manager.load() } },
                            modifier = Modifier.padding(horizontal = 8.dp),
                        ) {
                            Text(stringResource(MR.strings.tracker_import_title))
                        }
                    }
                }
            }
        }
    }
}

private fun kindName(kind: ImportKind): StringResource = when (kind) {
    ImportKind.MANGA -> MR.strings.track_library_scope_manga
    ImportKind.ANIME -> MR.strings.track_library_scope_anime
    ImportKind.MOVIES_TV -> MR.strings.track_library_scope_tv
}

private fun statusName(kind: ImportKind, status: ImportStatus): StringResource = if (kind == ImportKind.MANGA) {
    when (status) {
        ImportStatus.CURRENT -> MR.strings.reading
        ImportStatus.PLANNING -> MR.strings.plan_to_read
        ImportStatus.COMPLETED -> MR.strings.completed
        ImportStatus.PAUSED -> MR.strings.paused
        ImportStatus.DROPPED -> MR.strings.dropped
    }
} else {
    when (status) {
        ImportStatus.CURRENT -> MR.strings.media_status_watching
        ImportStatus.PLANNING -> MR.strings.media_status_plan_to_watch
        ImportStatus.COMPLETED -> MR.strings.media_status_completed
        ImportStatus.PAUSED -> MR.strings.media_status_on_hold
        ImportStatus.DROPPED -> MR.strings.media_status_dropped
    }
}

private fun LazyListScope.preview(
    preview: TrackerImportManager.Phase.Preview,
    off: Set<Pair<ImportKind, ImportStatus>>,
    onToggle: (Pair<ImportKind, ImportStatus>, Boolean) -> Unit,
) {
    item {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (preview.items.isEmpty()) Text(stringResource(MR.strings.tracker_import_none))
            Text(stringResource(MR.strings.tracker_import_info), style = MaterialTheme.typography.bodySmall)
            if (preview.failed.isNotEmpty()) {
                Text(
                    stringResource(MR.strings.tracker_import_failed, preview.failed.joinToString()),
                    color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.bodySmall,
                )
            }
        }
    }
    preview.items.groupBy { it.kind }.toSortedMap().forEach { (kind, items) ->
        item(key = kind) {
            Text(
                stringResource(kindName(kind)),
                style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(start = 16.dp, top = 12.dp),
            )
        }
        val counts = TrackerImportRules.counts(items)
        ImportStatus.entries.filter { it in counts }.forEach { status ->
            val key = kind to status
            item(key = "$kind/$status") {
                ListItem(
                    headlineContent = { Text(stringResource(statusName(kind, status))) },
                    supportingContent = { Text(counts.getValue(status).toString()) },
                    trailingContent = { Switch(checked = key !in off, onCheckedChange = { onToggle(key, it) }) },
                )
            }
        }
    }
}

private fun LazyListScope.results(results: List<ImportResult>, onSearch: (ImportResult) -> Unit) {
    item {
        Text(
            stringResource(
                MR.strings.tracker_import_summary,
                results.count { it.outcome == ImportOutcome.ADDED },
                results.count { it.outcome == ImportOutcome.LINKED },
                results.count { it.outcome == ImportOutcome.NOT_FOUND },
            ),
            modifier = Modifier.padding(16.dp),
        )
    }
    listOf(
        ImportOutcome.ADDED to MR.strings.tracker_import_added,
        ImportOutcome.LINKED to MR.strings.tracker_import_linked,
        ImportOutcome.NOT_FOUND to MR.strings.tracker_import_not_found,
    ).forEach { (outcome, label) ->
        val rows = results.filter { it.outcome == outcome }
        if (rows.isEmpty()) return@forEach
        item(key = outcome) {
            Text(
                "${stringResource(label)} (${rows.size})",
                style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(start = 16.dp, top = 12.dp),
            )
        }
        items(rows, key = { "$outcome/${it.kind}/${it.title}" }) { result ->
            ListItem(
                headlineContent = { Text(result.title) },
                supportingContent = { Text(stringResource(kindName(result.kind))) },
                trailingContent = if (outcome == ImportOutcome.NOT_FOUND) {
                    { TextButton(onClick = { onSearch(result) }) { Text(stringResource(MR.strings.action_search)) } }
                } else {
                    null
                },
            )
        }
    }
}

/** The anime or Movies & TV search with [query] already run, for a title the import didn't find. */
private class MediaQueryScreen(private val query: String, private val kind: ImportKind) : Screen() {

    @Composable
    override fun Content() {
        val state = remember {
            val scope = if (kind == ImportKind.ANIME) SearchScope.ANIME else SearchScope.MOVIES_TV
            SearchScopeState(mutableStateOf(scope), mutableStateOf(query))
        }
        CompositionLocalProvider(LocalSearchScope provides state) {
            MediaSearchScreen(state)
        }
    }
}
