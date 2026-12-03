package mihon.feature.media.discover.ui

import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.discover.CatalogSeason
import mihon.feature.media.ui.MediaCarouselPoster
import mihon.feature.titles.aniListTitle
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.ChevronRight
import mihon.icons.materialsymbols.rounded.Refresh
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/** A Discover row's title: bold and sentence case, with an optional caption and a "See all" chevron. */
@Composable
fun DiscoverHeader(title: String, caption: String? = null, onSeeAll: (() -> Unit)? = null) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .let { if (onSeeAll != null) it.clickable(onClick = onSeeAll) else it }
            .padding(start = 20.dp, end = 12.dp, top = 22.dp, bottom = 8.dp)
            .semantics(mergeDescendants = true) { heading() },
        verticalAlignment = Alignment.Bottom,
    ) {
        Column(Modifier.weight(1f)) {
            Text(
                text = title,
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (caption != null) {
                Text(
                    text = caption,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
        if (onSeeAll != null) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = stringResource(MR.strings.media_see_all),
                    style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.primary,
                )
                Icon(
                    MaterialSymbols.Rounded.ChevronRight,
                    null,
                    tint = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.size(20.dp),
                )
            }
        }
    }
}

/** A carousel of AniList posters. */
@Composable
fun CatalogPosterRow(
    items: List<CatalogMedia>,
    onOpen: (CatalogMedia) -> Unit,
    onLongClick: ((CatalogMedia) -> Unit)? = null,
    subtitle: (CatalogMedia) -> String? = ::catalogSubtitle,
) {
    LazyRow(
        contentPadding = PaddingValues(horizontal = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        items(items, key = { it.id }) { media ->
            MediaCarouselPoster(
                title = aniListTitle(media.title, media.english),
                cover = media.cover,
                subtitle = subtitle(media),
                onClick = { onOpen(media) },
                onLongClick = onLongClick?.let { { it(media) } },
            )
        }
    }
}

/** Grey poster shapes that pulse while a row loads. */
@Composable
fun PosterRowSkeleton() {
    val transition = rememberInfiniteTransition(label = "skeleton")
    val alpha by transition.animateFloat(
        initialValue = 0.45f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(850), RepeatMode.Reverse),
        label = "pulse",
    )
    Row(
        modifier = Modifier
            .padding(horizontal = 16.dp)
            .alpha(alpha),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        repeat(4) {
            Column(Modifier.width(110.dp)) {
                Box(
                    Modifier
                        .fillMaxWidth()
                        .aspectRatio(2f / 3f)
                        .clip(RoundedCornerShape(8.dp))
                        .background(MaterialTheme.colorScheme.surfaceContainerHighest),
                )
                Spacer(Modifier.height(8.dp))
                Box(
                    Modifier
                        .width(84.dp)
                        .height(10.dp)
                        .clip(CircleShape)
                        .background(MaterialTheme.colorScheme.surfaceContainerHighest),
                )
            }
        }
    }
}

/** What a row collapses to when it couldn't load: one quiet line with Retry. */
@Composable
fun RowFailedLine(title: String, onRetry: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .padding(start = 20.dp, end = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = stringResource(MR.strings.discover_row_failed, title),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.weight(1f),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        TextButton(onClick = onRetry) {
            Icon(MaterialSymbols.Rounded.Refresh, null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(4.dp))
            Text(stringResource(MR.strings.action_retry))
        }
    }
}

/** "TV · 2024" or "Movie · ★ 84%": two facts at most, so posters stay quiet. */
fun catalogSubtitle(media: CatalogMedia): String? = listOfNotNull(
    media.format?.let(::formatLabel),
    media.averageScore?.let { "★ $it%" } ?: media.startYear?.toString(),
).joinToString(" · ").ifBlank { null }

fun formatLabel(format: String): String = when (format) {
    "TV" -> "TV"
    "TV_SHORT" -> "TV Short"
    "MOVIE" -> "Movie"
    "SPECIAL" -> "Special"
    "OVA" -> "OVA"
    "ONA" -> "ONA"
    "MUSIC" -> "Music"
    else -> format.lowercase().replaceFirstChar(Char::uppercase)
}

@Composable
fun CatalogSeason.label(): String = stringResource(
    when (this) {
        CatalogSeason.WINTER -> MR.strings.discover_season_winter
        CatalogSeason.SPRING -> MR.strings.discover_season_spring
        CatalogSeason.SUMMER -> MR.strings.discover_season_summer
        CatalogSeason.FALL -> MR.strings.discover_season_fall
    },
)

/** "Fall 2026". */
@Composable
fun seasonLabel(season: CatalogSeason, year: Int): String = "${season.label()} $year"
