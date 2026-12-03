package mihon.feature.media.discover.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import kotlinx.coroutines.delay
import mihon.feature.media.discover.CatalogMedia
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import mihon.icons.materialsymbols.rounded.Info
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

private const val HERO_RATIO = 16f / 10f
private const val AUTO_ADVANCE_MS = 7_000L

/** The featured carousel: trending titles on their banners, with Watch, Plan to watch and Info. */
@Composable
fun DiscoverHero(
    items: List<CatalogMedia>,
    onWatch: (CatalogMedia) -> Unit,
    onAdd: (CatalogMedia) -> Unit,
    onInfo: (CatalogMedia) -> Unit,
) {
    HeroCarousel(
        items = items.map { media ->
            HeroItem(
                art = media.banner ?: media.cover,
                title = media.title,
                facts = listOfNotNull(
                    media.genres.take(2).joinToString(" · ").ifBlank { null },
                    media.startYear?.toString(),
                ).joinToString(" · "),
            )
        },
        onWatch = { onWatch(items[it]) },
        onAdd = { onAdd(items[it]) },
        onInfo = { onInfo(items[it]) },
        onOpen = { onInfo(items[it]) },
    )
}

/** One hero card: wide [art], a facts line ("Action · Adventure · 2026") and the title. */
data class HeroItem(val art: String?, val title: String, val facts: String)

/**
 * The hero carousel (Anime and Movies & TV Discover): 16:10 cards with a peek of the neighbours, a white Watch
 * capsule and round glass buttons; [onInfo] null leaves the info button out. Advances every 7 s unless dragged.
 */
@Composable
fun HeroCarousel(
    items: List<HeroItem>,
    onWatch: (Int) -> Unit,
    onAdd: (Int) -> Unit,
    onOpen: (Int) -> Unit,
    onInfo: ((Int) -> Unit)? = null,
) {
    if (items.isEmpty()) return
    val pager = rememberPagerState { items.size }
    val dragged by pager.interactionSource.collectIsDraggedAsState()
    LaunchedEffect(dragged, pager.settledPage) {
        if (dragged) return@LaunchedEffect
        delay(AUTO_ADVANCE_MS)
        pager.animateScrollToPage((pager.settledPage + 1) % items.size)
    }
    Column {
        HorizontalPager(
            state = pager,
            contentPadding = PaddingValues(horizontal = 16.dp),
            pageSpacing = 10.dp,
            modifier = Modifier.padding(top = 8.dp),
        ) { page ->
            HeroCard(
                item = items[page],
                onWatch = { onWatch(page) },
                onAdd = { onAdd(page) },
                onOpen = { onOpen(page) },
                onInfo = onInfo?.let { { it(page) } },
            )
        }
        Row(
            Modifier
                .fillMaxWidth()
                .padding(top = 10.dp),
            horizontalArrangement = Arrangement.Center,
        ) {
            repeat(items.size) { index ->
                val color by animateColorAsState(
                    if (index == pager.currentPage) {
                        MaterialTheme.colorScheme.onSurface
                    } else {
                        MaterialTheme.colorScheme.outlineVariant
                    },
                    label = "dot",
                )
                Box(
                    Modifier
                        .padding(horizontal = 3.dp)
                        .size(6.dp)
                        .clip(CircleShape)
                        .background(color),
                )
            }
        }
    }
}

@Composable
private fun HeroCard(
    item: HeroItem,
    onWatch: () -> Unit,
    onAdd: () -> Unit,
    onOpen: () -> Unit,
    onInfo: (() -> Unit)?,
) {
    val shape = RoundedCornerShape(18.dp)
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .aspectRatio(HERO_RATIO)
            .clip(shape)
            .background(MaterialTheme.colorScheme.surfaceContainerHighest)
            .clickable(role = Role.Button, onClick = onOpen),
    ) {
        AsyncImage(
            model = item.art,
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = Modifier.fillMaxSize(),
        )
        Box(
            Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        0.25f to Color.Transparent,
                        1f to Color.Black.copy(alpha = 0.82f),
                    ),
                ),
        )
        Column(
            modifier = Modifier
                .align(Alignment.BottomStart)
                .fillMaxWidth()
                .padding(16.dp),
        ) {
            if (item.facts.isNotEmpty()) {
                Text(
                    text = item.facts,
                    style = MaterialTheme.typography.labelMedium,
                    color = Color.White.copy(alpha = 0.8f),
                    maxLines = 1,
                )
            }
            Text(
                text = item.title,
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.height(10.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(Color.White)
                        .clickable(role = Role.Button, onClick = onWatch)
                        .padding(start = 14.dp, end = 18.dp, top = 8.dp, bottom = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(
                        MaterialSymbols.RoundedFilled.PlayArrow,
                        null,
                        tint = Color.Black,
                        modifier = Modifier.size(20.dp),
                    )
                    Spacer(Modifier.width(4.dp))
                    Text(
                        stringResource(MR.strings.discover_watch),
                        style = MaterialTheme.typography.labelLarge,
                        color = Color.Black,
                    )
                }
                Spacer(Modifier.width(10.dp))
                GlassButton(MaterialSymbols.Rounded.Add, stringResource(MR.strings.discover_plan_to_watch), onAdd)
                if (onInfo != null) {
                    Spacer(Modifier.width(8.dp))
                    GlassButton(MaterialSymbols.Rounded.Info, stringResource(MR.strings.discover_info), onInfo)
                }
            }
        }
    }
}

@Composable
private fun GlassButton(icon: ImageVector, description: String, onClick: () -> Unit) {
    Box(
        modifier = Modifier
            .size(38.dp)
            .clip(CircleShape)
            .background(Color.White.copy(alpha = 0.2f))
            .border(0.5.dp, Color.White.copy(alpha = 0.35f), CircleShape)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = description },
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, null, tint = Color.White, modifier = Modifier.size(22.dp))
    }
}

/** The hero's shape while trending loads. */
@Composable
fun DiscoverHeroSkeleton() {
    Box(
        Modifier
            .padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 16.dp)
            .fillMaxWidth()
            .aspectRatio(HERO_RATIO)
            .clip(RoundedCornerShape(18.dp))
            .alpha(0.7f)
            .background(MaterialTheme.colorScheme.surfaceContainerHighest),
    )
}
