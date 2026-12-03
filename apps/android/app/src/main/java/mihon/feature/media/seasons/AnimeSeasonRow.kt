package mihon.feature.media.seasons

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import mihon.app.di.appGraph
import mihon.feature.media.ui.detail.ShowFill
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import mihon.icons.materialsymbols.rounded.KeyboardArrowLeft
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.collectAsState

/** What the anime season row draws (docs/anime-seasons.md, section 3); the page's view model keeps it. */
class AnimeSeasonRowModel(
    val list: AnimeSeasonList,
    val current: Long?,
    /** The season being looked up on the page's source. */
    val searching: Long?,
    /** The season the source doesn't have, for the "Not on <source>" card. */
    val missing: AnimeSeason?,
    val sourceName: String,
    val searchingOthers: Boolean,
)

class AnimeSeasonRowActions(
    val onSelect: (AnimeSeason) -> Unit,
    val onSearchOthers: (AnimeSeason) -> Unit,
)

/** The row and its "Not on <source>" card, as list items above the episodes or under a film's Play. */
fun LazyListScope.animeSeasonItems(model: AnimeSeasonRowModel?, actions: AnimeSeasonRowActions) {
    if (model == null) return
    item(key = "animeSeasons") { AnimeSeasonRow(model, actions.onSelect) }
    item(key = "animeSeasonMissing") {
        AnimatedVisibility(
            visible = model.missing != null,
            enter = fadeIn() + expandVertically(),
            exit = fadeOut() + shrinkVertically(),
        ) {
            model.missing?.let { season ->
                MissingCard(season, model.sourceName, model.searchingOthers) { actions.onSearchOthers(season) }
            }
        }
    }
}

/**
 * `S1  S2  S3`, the open season filled with the accent, like the TV season chips. Movies, specials and OVAs follow
 * behind a "Movies & more" chip, remembered app-wide; they always show when the open title is one of them.
 */
@Composable
private fun AnimeSeasonRow(model: AnimeSeasonRowModel, onSelect: (AnimeSeason) -> Unit) {
    val haptic = LocalHapticFeedback.current
    val preference = LocalContext.current.appGraph.mediaPreferences.animeSeasonExtras
    val showExtras by preference.collectAsState()
    val list = model.list
    val currentIsExtra = list.extras.any { it.id == model.current }
    val extrasShown = showExtras || currentIsExtra
    val state = rememberLazyListState()
    LaunchedEffect(list, model.current) {
        val index = list.seasons.indexOfFirst { it.id == model.current }.takeIf { it >= 0 }
            ?: list.extras.indexOfFirst {
                it.id == model.current
            }.takeIf { it >= 0 }?.let { list.seasons.size + 1 + it }
            ?: return@LaunchedEffect
        state.scrollToItem((index - 1).coerceAtLeast(0))
    }
    LazyRow(
        state = state,
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 14.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        items(list.seasons, key = { it.id }) { SeasonChip(it, model, onSelect) }
        if (list.extras.isNotEmpty()) {
            if (extrasShown) {
                item(key = "gap") {
                    Box(
                        Modifier
                            .padding(horizontal = 2.dp)
                            .width(1.dp)
                            .height(20.dp)
                            .background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.15f)),
                    )
                }
                items(list.extras, key = { it.id }) { SeasonChip(it, model, onSelect) }
            }
            if (!currentIsExtra) {
                item(key = "toggle") {
                    ExtrasToggle(shown = extrasShown, count = list.extras.size) {
                        haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
                        preference.set(!showExtras)
                    }
                }
            }
        }
    }
}

@Composable
private fun SeasonChip(season: AnimeSeason, model: AnimeSeasonRowModel, onSelect: (AnimeSeason) -> Unit) {
    val haptic = LocalHapticFeedback.current
    val colors = MaterialTheme.colorScheme
    val selected = season.id == model.current
    val name = season.number?.let { number ->
        season.part?.let { stringResource(MR.strings.media_anime_season_and_part, number, it) }
            ?: stringResource(MR.strings.media_season, number.toString())
    } ?: season.label
    val searching = model.searching == season.id
    val searchingText = stringResource(MR.strings.media_anime_season_searching, name)
    val hint = season.englishTitle ?: season.title
    Row(
        modifier = Modifier
            .clip(CircleShape)
            .background(if (selected) colors.primary else ShowFill)
            .clickable(role = Role.Tab) {
                haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
                onSelect(season)
            }
            .semantics {
                contentDescription = "$name, $hint"
                this.selected = selected
                if (searching) stateDescription = searchingText
            }
            .padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (searching) {
            CircularProgressIndicator(
                modifier = Modifier.padding(end = 6.dp).size(12.dp),
                strokeWidth = 1.5.dp,
                color = if (selected) colors.onPrimary else colors.primary,
            )
        }
        Text(
            text = season.label,
            style = MaterialTheme.typography.labelLarge,
            fontWeight = FontWeight.SemiBold,
            color = if (selected) colors.onPrimary else colors.onSurface,
        )
    }
}

@Composable
private fun ExtrasToggle(shown: Boolean, count: Int, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val description = if (shown) {
        stringResource(MR.strings.media_anime_seasons_hide_extras)
    } else {
        stringResource(MR.strings.media_anime_seasons_show_extras, count)
    }
    Row(
        modifier = Modifier
            .clip(CircleShape)
            .border(1.dp, colors.onSurface.copy(alpha = 0.15f), CircleShape)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = description }
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            if (shown) MaterialSymbols.Rounded.KeyboardArrowLeft else MaterialSymbols.Rounded.Add,
            null,
            tint = colors.onSurfaceVariant,
            modifier = Modifier.size(16.dp),
        )
        Spacer(Modifier.width(4.dp))
        Text(
            text = stringResource(if (shown) MR.strings.media_show_less else MR.strings.media_anime_seasons_more),
            style = MaterialTheme.typography.labelLarge,
            color = colors.onSurfaceVariant,
        )
    }
}

/** "Not on <source>" under the row, with a search across every installed anime source. */
@Composable
private fun MissingCard(season: AnimeSeason, sourceName: String, searching: Boolean, onSearch: () -> Unit) {
    val haptic = LocalHapticFeedback.current
    val colors = MaterialTheme.colorScheme
    Row(
        modifier = Modifier
            .padding(start = 20.dp, end = 20.dp, top = 10.dp)
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(ShowFill)
            .padding(14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f).padding(end = 8.dp)) {
            Text(
                stringResource(MR.strings.media_anime_season_not_on, sourceName),
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.SemiBold,
            )
            Text(
                season.englishTitle ?: season.title,
                style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant,
                maxLines = 2,
                modifier = Modifier.padding(top = 3.dp),
            )
        }
        Row(
            modifier = Modifier
                .clip(CircleShape)
                .background(colors.primary)
                .clickable(enabled = !searching, role = Role.Button) {
                    haptic.performHapticFeedback(HapticFeedbackType.Confirm)
                    onSearch()
                }
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (searching) {
                CircularProgressIndicator(
                    modifier = Modifier.padding(end = 6.dp).size(12.dp),
                    strokeWidth = 1.5.dp,
                    color = colors.onPrimary,
                )
            }
            Text(
                stringResource(MR.strings.media_anime_season_search_other),
                style = MaterialTheme.typography.labelLarge,
                fontWeight = FontWeight.SemiBold,
                color = colors.onPrimary,
            )
        }
    }
}
