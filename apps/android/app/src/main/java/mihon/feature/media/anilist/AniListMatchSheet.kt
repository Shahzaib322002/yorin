package mihon.feature.media.anilist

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
import androidx.compose.foundation.lazy.itemsIndexed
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
import mihon.feature.media.discover.CatalogMatchScoring
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.discover.ui.formatLabel
import mihon.feature.tracklibrary.TitleMatcher
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.IosSearchField
import tachiyomi.presentation.core.i18n.stringResource

/** AniList's results for the source's title, the confident match first. */
object AniListMatchRanking {

    fun score(media: CatalogMedia, titles: List<String>): Int = TitleMatcher.score(titles, media.titles)

    /** Best title score first; AniList's own order breaks ties. */
    fun ranked(results: List<CatalogMedia>, titles: List<String>): List<Pair<CatalogMedia, Int>> =
        results.map { it to score(it, titles) }.sortedByDescending { it.second }

    fun isConfident(score: Int) = score >= CatalogMatchScoring.ACCEPT
}

/** "Match with AniList": searches AniList for the title and lets the user pick the entry. */
@Composable
fun AniListMatchSheet(
    title: String,
    altTitle: String?,
    onDismissRequest: () -> Unit,
    onPick: (CatalogMedia) -> Unit,
) {
    val graph = LocalContext.current.appGraph
    val english = remember { graph.aniListAnimeProvider.englishTitles() }
    var query by rememberSaveable { mutableStateOf(title) }
    var results by remember { mutableStateOf<List<Pair<CatalogMedia, Int>>?>(null) }
    LaunchedEffect(query) {
        if (query.isBlank()) return@LaunchedEffect
        delay(SEARCH_DEBOUNCE_MS)
        results = null
        val found = try {
            graph.aniListCatalogClient.search(query.trim(), adult = false)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            emptyList()
        }
        results = AniListMatchRanking.ranked(found, listOfNotNull(title, altTitle, query.trim()).distinct())
    }

    AdaptiveSheet(onDismissRequest = onDismissRequest) {
        Column(Modifier.padding(top = 16.dp)) {
            Text(
                stringResource(MR.strings.media_match_anilist),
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
                        itemsIndexed(current, key = { _, it -> it.first.id }) { index, (media, score) ->
                            ResultRow(
                                media = media,
                                english = english,
                                best = index == 0 && AniListMatchRanking.isConfident(score),
                            ) { onPick(media) }
                        }
                        item { Spacer(Modifier.height(16.dp)) }
                    }
                }
            }
        }
    }
}

@Composable
private fun ResultRow(media: CatalogMedia, english: Boolean, best: Boolean, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 20.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        MangaCover.Book(data = media.cover, modifier = Modifier.width(44.dp), contentDescription = "")
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            if (best) {
                Text(
                    stringResource(MR.strings.media_match_anilist_best),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.primary,
                )
            }
            Text(
                AniListAnimeProvider.displayTitle(media, english),
                style = MaterialTheme.typography.bodyLarge,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                catalogFacts(media),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

/** "TV · 2023 · 28 eps". */
@Composable
fun catalogFacts(media: CatalogMedia): String = listOfNotNull(
    media.format?.let(::formatLabel),
    media.startYear?.toString(),
    media.episodes?.let { stringResource(MR.strings.discover_episodes_count, it) },
).joinToString(" · ")

private const val SEARCH_DEBOUNCE_MS = 400L
