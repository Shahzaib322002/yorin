package mihon.feature.media.tracking.importer

import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import dev.icerock.moko.resources.StringResource
import dev.zacsweers.metrox.viewmodel.metroViewModel
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackerApi
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/** The Anime scope of "Track your library". */
@Composable
fun AnimeImportContent(contentPadding: PaddingValues, header: @Composable () -> Unit, onOpenSettings: () -> Unit) {
    val viewModel = metroViewModel<AnimeImportViewModel>()
    val state by viewModel.state.collectAsStateWithLifecycle()
    ImportContent(
        state = state,
        texts = ImportTexts(
            title = MR.strings.media_import_title,
            summary = MR.strings.media_import_summary,
            noTrackers = MR.strings.media_import_no_trackers,
            unmatched = MR.strings.media_import_unmatched,
            noSources = MR.strings.media_import_no_sources,
        ),
        contentPadding = contentPadding,
        header = header,
        onOpenSettings = onOpenSettings,
        onStart = viewModel::start,
        onStop = viewModel::stop,
    )
}

/** The Movies & TV scope of "Track your library": Trakt / Simkl watchlist and watching. */
@Composable
fun TvImportContent(contentPadding: PaddingValues, header: @Composable () -> Unit, onOpenSettings: () -> Unit) {
    val viewModel = metroViewModel<TvImportViewModel>()
    val state by viewModel.state.collectAsStateWithLifecycle()
    ImportContent(
        state = state,
        texts = ImportTexts(
            title = MR.strings.tv_import_title,
            summary = MR.strings.tv_import_summary,
            noTrackers = MR.strings.tv_import_no_trackers,
            unmatched = MR.strings.tv_import_unmatched,
            noSources = MR.strings.media_import_no_sources,
        ),
        contentPadding = contentPadding,
        header = header,
        onOpenSettings = onOpenSettings,
        onStart = viewModel::start,
        onStop = viewModel::stop,
    )
}

private class ImportTexts(
    val title: StringResource,
    val summary: StringResource,
    val noTrackers: StringResource,
    val unmatched: StringResource,
    val noSources: StringResource,
)

@Composable
private fun ImportContent(
    state: AnimeImportViewModel.State,
    texts: ImportTexts,
    contentPadding: PaddingValues,
    header: @Composable () -> Unit,
    onOpenSettings: () -> Unit,
    onStart: (AnimeTrackerApi) -> Unit,
    onStop: () -> Unit,
) {
    val body = Modifier.padding(horizontal = 16.dp, vertical = 6.dp)
    LazyColumn(contentPadding = contentPadding, modifier = Modifier.fillMaxSize()) {
        item(key = "header") { header() }
        item(key = "intro") {
            Text(
                stringResource(texts.title),
                style = MaterialTheme.typography.titleMedium,
                modifier = body,
            )
            Text(
                stringResource(texts.summary),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = body,
            )
        }
        if (state.trackers.isEmpty()) {
            item(key = "no_trackers") {
                Text(stringResource(texts.noTrackers), modifier = body)
                TextButton(onClick = onOpenSettings, modifier = body) {
                    Text(stringResource(MR.strings.media_track_log_in))
                }
            }
        }
        if (!state.running) {
            items(state.trackers, key = { "t" + it.trackerId }) { api ->
                Button(onClick = { onStart(api) }, modifier = body.fillMaxWidth()) {
                    Text(stringResource(MR.strings.media_import_start, api.name))
                }
            }
        }
        if (state.running || state.finished) {
            item(key = "progress") {
                val text = if (state.running) {
                    stringResource(MR.strings.media_import_progress, state.done, state.total)
                } else {
                    stringResource(MR.strings.media_import_done, state.added, state.total)
                }
                Text(text, style = MaterialTheme.typography.bodyLarge, modifier = body)
                if (state.running) {
                    LinearProgressIndicator(
                        progress = { if (state.total == 0) 0f else state.done.toFloat() / state.total },
                        modifier = body.fillMaxWidth(),
                    )
                    TextButton(onClick = onStop, modifier = body) {
                        Text(stringResource(MR.strings.action_cancel))
                    }
                }
            }
        }
        if (state.noSources) {
            item(key = "no_sources") { Text(stringResource(texts.noSources), modifier = body) }
        }
        state.error?.let { error -> item(key = "error") { Text(error, modifier = body) } }
        if (state.unmatched.isNotEmpty()) {
            item(key = "unmatched_title") {
                Text(
                    stringResource(texts.unmatched),
                    style = MaterialTheme.typography.titleSmall,
                    modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 4.dp),
                )
            }
            items(state.unmatched) { title ->
                Text(
                    title,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 3.dp),
                )
            }
        }
    }
}
