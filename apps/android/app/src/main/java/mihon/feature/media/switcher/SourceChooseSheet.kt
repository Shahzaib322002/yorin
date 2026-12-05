package mihon.feature.media.switcher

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
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import mihon.app.di.appGraph
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.runtime.MediaItem
import mihon.feature.media.ui.browse.itemSubtitle
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.IosSearchField
import tachiyomi.presentation.core.i18n.stringResource

/** What the choose sheet opens with: the source, what it searches, AniList's title when known and why it opened. */
data class EntryChoice(
    val sourceId: Long,
    val sourceName: String,
    val query: String,
    val identity: CatalogMedia?,
    /** Null for "Not right? Choose another" after a match. */
    val reason: Fallback?,
)

/** The line above the results: why the source's own search is shown. */
@Composable
fun fallbackLabel(choice: EntryChoice): String? = when (choice.reason) {
    Fallback.ANILIST_UNAVAILABLE -> stringResource(MR.strings.media_match_anilist_unavailable, choice.sourceName)
    Fallback.ANILIST_UNKNOWN -> stringResource(MR.strings.media_match_anilist_unknown, choice.sourceName)
    Fallback.NO_MATCH -> stringResource(MR.strings.media_match_not_found, choice.query, choice.sourceName)
    null -> null
}

/** One source's search results for the title (best match first when AniList knew it); a pick moves the title there. */
@Composable
fun SourceChooseSheet(
    choice: EntryChoice,
    onDismissRequest: () -> Unit,
    onPick: (MediaItem) -> Unit,
) {
    val matcher = LocalContext.current.appGraph.catalogMatcher
    var query by rememberSaveable { mutableStateOf(choice.query) }
    var results by remember { mutableStateOf<List<MediaItem>?>(null) }
    LaunchedEffect(query) {
        if (query.isBlank()) return@LaunchedEffect
        delay(SEARCH_DEBOUNCE_MS)
        results = null
        results = try {
            matcher.searchOn(choice.identity, choice.sourceId, query.trim())
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            emptyList()
        }
    }

    AdaptiveSheet(onDismissRequest = onDismissRequest) {
        Column(Modifier.padding(top = 16.dp)) {
            Text(
                stringResource(MR.strings.media_match_choose_on, choice.sourceName),
                style = MaterialTheme.typography.titleLarge,
                modifier = Modifier.padding(horizontal = 20.dp),
            )
            fallbackLabel(choice)?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 20.dp, vertical = 4.dp),
                )
            }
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
                        items(current, key = { it.url }) { item -> ResultRow(item) { onPick(item) } }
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

private const val SEARCH_DEBOUNCE_MS = 400L
