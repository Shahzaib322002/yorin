package mihon.feature.media.ui.detail

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import mihon.app.di.appGraph
import mihon.feature.media.ui.library.formatNumber
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.automirroredroundedfilled.ViewList
import mihon.icons.materialsymbols.roundedfilled.ViewModule
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.pluralStringResource
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.collectAsState

/** "Season 2", or "Specials" for season 0. */
@Composable
fun seasonLabel(season: Double): String = if (season == 0.0) {
    stringResource(MR.strings.media_season_specials)
} else {
    stringResource(MR.strings.media_season, formatNumber(season))
}

/**
 * A show's seasons, Nuvio style: a row of poster cards (name and episode count under each, the open one outlined),
 * or plain text tabs; the button beside "Seasons" switches between them, remembered app-wide.
 */
@Composable
fun SeasonRow(cards: List<SeasonCard>, selected: Double?, onSelect: (Double) -> Unit) {
    val haptic = LocalHapticFeedback.current
    val preference = LocalContext.current.appGraph.mediaPreferences.seasonCards
    val asCards by preference.collectAsState()
    val listState = rememberLazyListState()
    LaunchedEffect(selected, asCards) {
        val index = cards.indexOfFirst { it.season == selected }
        if (index > 0) listState.scrollToItem((index - 1).coerceAtLeast(0))
    }
    val pick: (Double) -> Unit = {
        haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
        onSelect(it)
    }
    Column(Modifier.padding(top = 10.dp)) {
        Row(Modifier.padding(start = 20.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(
                stringResource(MR.strings.media_seasons),
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier.weight(1f),
            )
            IconButton(onClick = { preference.set(!asCards) }) {
                Icon(
                    if (asCards) {
                        MaterialSymbols.AutoMirroredRoundedFilled.ViewList
                    } else {
                        MaterialSymbols.RoundedFilled.ViewModule
                    },
                    contentDescription = stringResource(
                        if (asCards) MR.strings.media_seasons_as_tabs else MR.strings.media_seasons_as_cards,
                    ),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(20.dp),
                )
            }
        }
        if (asCards) {
            LazyRow(
                state = listState,
                contentPadding = PaddingValues(horizontal = 20.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                itemsIndexed(cards, key = { _, card -> card.season }) { _, card ->
                    SeasonPosterCard(card, card.season == selected) { pick(card.season) }
                }
            }
        } else {
            LazyRow(
                state = listState,
                contentPadding = PaddingValues(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                itemsIndexed(cards, key = { _, card -> card.season }) { index, card ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (index > 0) {
                            Text("·", color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        SeasonTextTab(seasonLabel(card.season), card.season == selected) { pick(card.season) }
                    }
                }
            }
        }
    }
}

@Composable
private fun SeasonPosterCard(card: SeasonCard, selected: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(10.dp)
    Column(
        Modifier
            .width(96.dp)
            .clip(shape)
            .clickable(role = Role.Tab, onClick = onClick)
            .semantics { this.selected = selected },
    ) {
        Box(
            Modifier
                .fillMaxWidth()
                .aspectRatio(2f / 3f)
                .clip(shape)
                .background(ShowFill)
                .then(if (selected) Modifier.border(2.5.dp, colors.primary, shape) else Modifier),
        ) {
            AsyncImage(
                model = card.poster,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        }
        Text(
            seasonLabel(card.season),
            style = MaterialTheme.typography.labelLarge,
            fontWeight = if (selected) FontWeight.Bold else FontWeight.SemiBold,
            color = if (selected) colors.primary else colors.onSurface,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 6.dp),
        )
        Text(
            pluralStringResource(MR.plurals.media_episode_count, card.episodes, card.episodes),
            style = MaterialTheme.typography.labelSmall,
            color = colors.onSurfaceVariant,
            maxLines = 1,
        )
    }
}

@Composable
private fun SeasonTextTab(label: String, selected: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Text(
        label,
        style = MaterialTheme.typography.labelLarge,
        fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
        color = if (selected) colors.primary else colors.onSurfaceVariant,
        modifier = Modifier
            .clip(RoundedCornerShape(8.dp))
            .clickable(role = Role.Tab, onClick = onClick)
            .semantics { this.selected = selected }
            .padding(horizontal = 8.dp, vertical = 8.dp),
    )
}
