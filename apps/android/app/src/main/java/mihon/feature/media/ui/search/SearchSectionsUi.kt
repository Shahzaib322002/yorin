package mihon.feature.media.ui.search

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import mihon.feature.media.ui.MediaCarouselPoster
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.automirroredrounded.ArrowBackIosNew
import mihon.icons.materialsymbols.rounded.Close
import mihon.icons.materialsymbols.rounded.History
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSectionHeader

/** One result card of a type section, whatever provider it came from. */
class SearchCard(
    val key: String,
    val title: String,
    val cover: String?,
    val subtitle: String? = null,
    val onClick: () -> Unit,
)

@Composable
fun SearchSection.label(): String = stringResource(
    when (this) {
        SearchSection.LIBRARY -> MR.strings.search_section_library
        SearchSection.MOVIES -> MR.strings.stremio_type_movies
        SearchSection.TV -> MR.strings.search_section_tv
        SearchSection.ANIME -> MR.strings.media_mode_anime
        SearchSection.MANGA -> MR.strings.media_mode_manga
    },
)

/** A type section: its name with "See all" (a grid of every result), then a row of posters. */
fun LazyListScope.searchSection(
    section: SearchSection,
    cards: List<SearchCard>,
    onSeeAll: (SearchSection) -> Unit,
) {
    if (cards.isEmpty()) return
    item(key = "section-${section.name}") {
        Column(Modifier.padding(top = 8.dp)) {
            GroupedSectionHeader(
                section.label(),
                trailing = {
                    TextButton(onClick = { onSeeAll(section) }) { Text(stringResource(MR.strings.media_see_all)) }
                },
            )
            LazyRow(
                contentPadding = PaddingValues(horizontal = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                items(cards, key = { it.key }) { card ->
                    SearchPoster(card)
                }
            }
        }
    }
}

@Composable
private fun SearchPoster(card: SearchCard) {
    MediaCarouselPoster(title = card.title, cover = card.cover, subtitle = card.subtitle, onClick = card.onClick)
}

/** "See all": every card of one section in a grid, with a way back to all results. */
@Composable
fun SearchSectionGrid(
    section: SearchSection,
    cards: List<SearchCard>,
    contentPadding: PaddingValues,
    onBack: () -> Unit,
) {
    LazyVerticalGrid(
        columns = GridCells.Adaptive(112.dp),
        contentPadding = PaddingValues(
            start = 12.dp,
            end = 12.dp,
            top = contentPadding.calculateTopPadding(),
            bottom = contentPadding.calculateBottomPadding() + 16.dp,
        ),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        item(key = "back", span = { GridItemSpan(maxLineSpan) }) {
            Row(
                Modifier.fillMaxWidth().clickable(onClick = onBack).padding(vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(
                    MaterialSymbols.AutoMirroredRounded.ArrowBackIosNew,
                    null,
                    tint = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.size(16.dp),
                )
                Text(
                    "${section.label()} · ${cards.size}",
                    style = MaterialTheme.typography.titleMedium,
                    modifier = Modifier.padding(start = 8.dp),
                )
            }
        }
        items(cards, key = { it.key }) { card -> SearchPoster(card) }
    }
}

/** Recent searches: tap one to search it again, remove one, or clear them all. */
fun LazyListScope.searchHistory(
    history: List<String>,
    onPick: (String) -> Unit,
    onRemove: (String) -> Unit,
    onClear: () -> Unit,
) {
    if (history.isEmpty()) return
    item(key = "history-header") {
        GroupedSectionHeader(
            stringResource(MR.strings.search_recent),
            Modifier.padding(top = 8.dp),
            trailing = { TextButton(onClick = onClear) { Text(stringResource(MR.strings.search_clear_recent)) } },
        )
    }
    items(history, key = { "history-$it" }) { query ->
        Row(
            Modifier
                .fillMaxWidth()
                .clickable { onPick(query) }
                .padding(start = 16.dp, end = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(
                MaterialSymbols.Rounded.History,
                null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(20.dp),
            )
            Text(
                query,
                style = MaterialTheme.typography.bodyLarge,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f).padding(horizontal = 14.dp, vertical = 12.dp),
            )
            IconButton(onClick = { onRemove(query) }) {
                Icon(
                    MaterialSymbols.Rounded.Close,
                    stringResource(MR.strings.search_remove_recent, query),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(18.dp),
                )
            }
        }
    }
}

/**
 * A row shown before typing (Popular movies, Popular TV shows, Popular anime): its name with "See all", which opens
 * the full paged grid, then posters; a spinner while [cards] is null.
 */
fun LazyListScope.popularRow(section: SearchSection, cards: List<SearchCard>?, onSeeAll: () -> Unit) {
    item(key = "popular-${section.name}") {
        Column(Modifier.padding(top = 8.dp)) {
            GroupedSectionHeader(
                popularLabel(section),
                trailing = { TextButton(onClick = onSeeAll) { Text(stringResource(MR.strings.media_see_all)) } },
            )
            if (cards == null) {
                Box(Modifier.fillMaxWidth().height(80.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
            } else {
                LazyRow(
                    contentPadding = PaddingValues(horizontal = 12.dp),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    items(cards, key = { it.key }) { card -> SearchPoster(card) }
                }
            }
        }
    }
}

@Composable
fun popularLabel(section: SearchSection): String = stringResource(
    when (section) {
        SearchSection.MOVIES -> MR.strings.tv_row_popular_movies
        SearchSection.TV -> MR.strings.search_popular_tv
        else -> MR.strings.search_popular_anime
    },
)
