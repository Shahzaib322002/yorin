package mihon.feature.media.stremio.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import eu.kanade.presentation.manga.components.MangaCover
import kotlinx.coroutines.delay
import mihon.app.di.appGraph
import mihon.feature.media.stremio.StremioMetaPreview
import mihon.feature.media.stremio.StremioSearchSection
import mihon.feature.media.ui.MediaChips
import mihon.feature.media.ui.detail.MediaDetailScreen
import mihon.feature.media.ui.search.MediaSearchRanking
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Movie
import mihon.icons.materialsymbols.rounded.TravelExplore
import shiori.domain.media.model.MediaSources
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import tachiyomi.presentation.core.screens.LoadingScreen
import tachiyomi.presentation.core.theme.GroupedSectionHeader

/**
 * The Search tab's Movies & TV scope: every add-on catalog that takes a search, asked once typing pauses. The best
 * hit of the first catalog is the top match; then one carousel per catalog ("Movies · Cinemeta").
 */
@Composable
fun StremioSearchResults(query: String, contentPadding: PaddingValues) {
    val navigator = LocalNavigator.currentOrThrow
    val provider = LocalContext.current.appGraph.stremioProvider
    var results by remember { mutableStateOf<List<Pair<StremioSearchSection, List<StremioMetaPreview>>>?>(null) }
    var searchedFor by remember { mutableStateOf("") }

    LaunchedEffect(query) {
        val text = query.trim()
        if (text.isEmpty()) {
            results = null
            searchedFor = ""
            return@LaunchedEffect
        }
        delay(MediaSearchRanking.SEARCH_DEBOUNCE_MS)
        results = null
        searchedFor = text
        results = provider.search(text)
    }
    val open: (StremioMetaPreview) -> Unit = {
        navigator.push(MediaDetailScreen(MediaSources.STREMIO_ID, it.ref.url, it.name, it.poster))
    }
    val list = results
    when {
        searchedFor.isEmpty() -> EmptyScreen(
            message = stringResource(MR.strings.stremio_search_hint),
            icon = MaterialSymbols.Rounded.TravelExplore,
            modifier = Modifier.padding(contentPadding),
        )
        list == null -> LoadingScreen(Modifier.padding(contentPadding))
        list.isEmpty() -> EmptyScreen(
            message = stringResource(MR.strings.no_results_found),
            icon = MaterialSymbols.Rounded.Movie,
            modifier = Modifier.padding(contentPadding),
        )
        else -> LazyColumn(
            contentPadding = PaddingValues(
                top = contentPadding.calculateTopPadding(),
                bottom = contentPadding.calculateBottomPadding() + 16.dp,
            ),
            modifier = Modifier.fillMaxSize(),
        ) {
            val top = list.first().second.first()
            item(key = "top") {
                GroupedSectionHeader(stringResource(MR.strings.media_top_match))
                TopMatch(top) { open(top) }
            }
            items(list, key = { (section, _) -> section.addon.key + section.catalog.key }) { (section, items) ->
                Column(Modifier.padding(top = 8.dp)) {
                    GroupedSectionHeader(
                        listOf(typeLabel(section.catalog.type), section.addon.name).joinToString(" · "),
                    )
                    StremioPosterRow(items, open)
                }
            }
        }
    }
}

@Composable
private fun TopMatch(item: StremioMetaPreview, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .padding(horizontal = 16.dp)
            .fillMaxWidth()
            .clip(MaterialTheme.shapes.large)
            .background(MaterialTheme.colorScheme.surfaceContainerLow)
            .clickable(onClick = onClick)
            .padding(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        MangaCover.Book(data = item.poster, modifier = Modifier.width(84.dp), contentDescription = item.name)
        Column(
            modifier = Modifier
                .padding(start = 14.dp)
                .weight(1f),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                item.name,
                style = MaterialTheme.typography.titleMedium,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                listOfNotNull(
                    when (item.type) {
                        "movie" -> stringResource(MR.strings.stremio_movie)
                        "series" -> stringResource(MR.strings.stremio_show)
                        else -> typeLabel(item.type)
                    },
                    item.releaseInfo,
                    item.imdbRating?.let { "★ %.1f".format(it) },
                ).joinToString(" · "),
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            item.description?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (item.genres.isNotEmpty()) MediaChips(item.genres.take(3))
        }
    }
}
