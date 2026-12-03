package mihon.feature.media.discover.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import eu.kanade.presentation.components.AdaptiveSheet
import eu.kanade.presentation.manga.components.MangaCover
import kotlinx.coroutines.delay
import mihon.app.di.appGraph
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.runtime.InstalledMediaSource
import mihon.feature.media.runtime.MediaItem
import mihon.feature.media.ui.browse.itemSubtitle
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.IosSearchField
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSectionHeader

/** "Find on sources" / "Change": searches every anime source for the title and lets the user pick the entry. */
@Composable
fun MatchSearchSheet(
    media: CatalogMedia,
    onDismissRequest: () -> Unit,
    onPick: (InstalledMediaSource, MediaItem) -> Unit,
) {
    val matcher = LocalContext.current.appGraph.catalogMatcher
    var query by rememberSaveable { mutableStateOf(media.romaji ?: media.title) }
    var results by remember { mutableStateOf<List<Pair<InstalledMediaSource, List<MediaItem>>>?>(null) }
    LaunchedEffect(query) {
        if (query.isBlank()) return@LaunchedEffect
        delay(SEARCH_DEBOUNCE_MS)
        results = null
        results = matcher.searchAll(media, query.trim())
    }

    AdaptiveSheet(onDismissRequest = onDismissRequest) {
        Column(Modifier.padding(top = 16.dp)) {
            Text(
                stringResource(MR.strings.discover_find_on_sources),
                style = MaterialTheme.typography.titleLarge,
                modifier = Modifier.padding(horizontal = 20.dp),
            )
            IosSearchField(
                query = query,
                onQueryChange = { query = it },
                placeholder = stringResource(MR.strings.media_search_anime),
                onSearch = { query = it },
            )
            val current = results
            Box(Modifier.fillMaxWidth().heightIn(min = 160.dp, max = 520.dp)) {
                when {
                    current == null -> CircularProgressIndicator(Modifier.align(Alignment.Center))
                    current.isEmpty() -> Text(
                        stringResource(MR.strings.no_results_found),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.align(Alignment.Center),
                    )
                    else -> LazyColumn {
                        current.forEach { (source, items) ->
                            item(key = "h${source.id}") { GroupedSectionHeader(source.entry.name) }
                            items(items.take(6), key = { "${source.id}|${it.url}" }) { item ->
                                ResultRow(item) { onPick(source, item) }
                            }
                        }
                        item { Spacer(Modifier.height(16.dp)) }
                    }
                }
            }
        }
    }
}

@Composable
private fun ResultRow(item: MediaItem, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 20.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        MangaCover.Book(data = item.cover, modifier = Modifier.width(44.dp), contentDescription = "")
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(item.title, style = MaterialTheme.typography.bodyLarge, maxLines = 2, overflow = TextOverflow.Ellipsis)
            itemSubtitle(item)?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

private const val SEARCH_DEBOUNCE_MS = 500L
