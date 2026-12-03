package mihon.feature.browse.modern

import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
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
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import eu.kanade.tachiyomi.util.system.animatorDurationScale
import kotlinx.coroutines.delay
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/** A button on a hero card. */
@Immutable
data class HeroAction(val label: String, val icon: ImageVector)

/**
 * A featured card. With [art] it shows the wide art; without (manga covers have none) the cover blurred behind,
 * with the cover itself at the right.
 */
@Immutable
data class HeroEntry(
    val id: String,
    val eyebrow: String,
    val title: String,
    val subtitle: String? = null,
    val art: Any? = null,
    val cover: Any? = null,
    val progress: Float? = null,
    val primary: HeroAction,
    val secondary: HeroAction? = null,
)

/** The image behind the top of the page: the current hero card's, written by the hero and read by the backdrop. */
@Stable
class HeroBackdropState {
    var model: Any? by mutableStateOf(null)
}

private const val HERO_RATIO = 16f / 11f
private const val AUTO_ADVANCE_MS = 7_000L

/**
 * The featured carousel: 16:11 cards with the neighbours peeking, dots with the current one as a wider capsule.
 * Advances every 7 s while untouched, never with animations off. Its paging recomposes only this item.
 */
@Composable
fun ModernHero(
    entries: List<HeroEntry>,
    accent: Color,
    backdrop: HeroBackdropState,
    onOpen: (HeroEntry) -> Unit,
    onPrimary: (HeroEntry) -> Unit,
    onSecondary: (HeroEntry) -> Unit,
) {
    if (entries.isEmpty()) return
    val pager = rememberPagerState { entries.size }
    val context = LocalContext.current
    val still = remember { context.animatorDurationScale == 0f }
    val dragged by pager.interactionSource.collectIsDraggedAsState()
    LaunchedEffect(dragged, pager.settledPage, still, entries.size) {
        if (dragged || still || entries.size < 2) return@LaunchedEffect
        delay(AUTO_ADVANCE_MS)
        pager.animateScrollToPage((pager.settledPage + 1) % entries.size)
    }
    LaunchedEffect(pager, entries) {
        snapshotFlow { pager.settledPage }.collect { page ->
            val entry = entries.getOrNull(page) ?: return@collect
            backdrop.model = entry.art ?: entry.cover
        }
    }
    Column {
        HorizontalPager(
            state = pager,
            contentPadding = PaddingValues(horizontal = 26.dp),
            pageSpacing = 10.dp,
            key = { entries[it].id },
        ) { page ->
            HeroCard(entries[page], accent, onOpen, onPrimary, onSecondary)
        }
        if (entries.size > 1) HeroDots(pager, entries.size)
    }
}

@Composable
private fun HeroDots(pager: PagerState, count: Int) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(top = 10.dp),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        repeat(count) { index ->
            val current = index == pager.currentPage
            val width by animateDpAsState(if (current) 18.dp else 6.dp, tween(200), label = "dot")
            Box(
                Modifier
                    .padding(horizontal = 3.dp)
                    .height(6.dp)
                    .width(width)
                    .clip(CircleShape)
                    .background(
                        if (current) {
                            MaterialTheme.colorScheme.onSurface
                        } else {
                            MaterialTheme.colorScheme.onSurface.copy(alpha = 0.25f)
                        },
                    ),
            )
        }
    }
}

@Composable
private fun HeroCard(
    entry: HeroEntry,
    accent: Color,
    onOpen: (HeroEntry) -> Unit,
    onPrimary: (HeroEntry) -> Unit,
    onSecondary: (HeroEntry) -> Unit,
) {
    val shape = RoundedCornerShape(ModernMetrics.HeroRadius)
    Box(
        Modifier
            .fillMaxWidth()
            .aspectRatio(HERO_RATIO)
            .clip(shape)
            .background(MaterialTheme.colorScheme.surfaceContainerHighest)
            .clickable(role = Role.Button) { onOpen(entry) },
    ) {
        val wide = entry.art != null
        if (wide) {
            ShelfImage(entry.art, Modifier.fillMaxSize())
            Box(
                Modifier
                    .fillMaxSize()
                    .background(
                        Brush.verticalGradient(0.3f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.82f)),
                    ),
            )
        } else {
            ShelfImage(
                entry.cover,
                Modifier
                    .fillMaxSize()
                    .graphicsLayer {
                        scaleX = 1.3f
                        scaleY = 1.3f
                    },
                blurred = true,
            )
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.32f)))
            BoxWithConstraints(Modifier.fillMaxSize()) {
                ShelfImage(
                    entry.cover,
                    Modifier
                        .align(Alignment.CenterEnd)
                        .padding(end = 18.dp)
                        .height(maxHeight * 0.8f)
                        .aspectRatio(2f / 3f)
                        .rotate(2.5f)
                        .clip(RoundedCornerShape(8.dp)),
                )
            }
        }
        Column(
            Modifier
                .align(if (wide) Alignment.BottomStart else Alignment.CenterStart)
                .fillMaxWidth(if (wide) 1f else 0.58f)
                .padding(18.dp),
        ) {
            Column(
                Modifier.semantics(mergeDescendants = true) {
                    contentDescription = listOfNotNull(entry.title, entry.eyebrow, entry.subtitle).joinToString(", ")
                },
            ) {
                Text(
                    entry.eyebrow.uppercase(),
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.Bold,
                    color = Color.White.copy(alpha = 0.82f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    entry.title,
                    style = MaterialTheme.typography.titleLarge,
                    fontWeight = FontWeight.Bold,
                    color = Color.White,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                entry.subtitle?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.bodyMedium,
                        color = Color.White.copy(alpha = 0.8f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            entry.progress?.let { progress ->
                Spacer(Modifier.height(8.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    ProgressLine(progress, Color.White, Modifier.weight(1f), height = 4.dp)
                    Spacer(Modifier.width(8.dp))
                    Text(
                        stringResource(MR.strings.browse_percent, (progress * 100).toInt()),
                        style = MaterialTheme.typography.labelMedium,
                        color = Color.White.copy(alpha = 0.85f),
                    )
                }
            }
            Spacer(Modifier.height(12.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(Color.White)
                        .clickable(role = Role.Button) { onPrimary(entry) }
                        .padding(start = 14.dp, end = 18.dp, top = 8.dp, bottom = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(entry.primary.icon, null, tint = Color.Black, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(
                        entry.primary.label,
                        style = MaterialTheme.typography.labelLarge,
                        fontWeight = FontWeight.SemiBold,
                        color = Color.Black,
                    )
                }
                entry.secondary?.let { action ->
                    Spacer(Modifier.width(10.dp))
                    Box(
                        modifier = Modifier
                            .size(38.dp)
                            .clip(CircleShape)
                            .background(Color.White.copy(alpha = 0.22f))
                            .border(0.5.dp, Color.White.copy(alpha = 0.35f), CircleShape)
                            .clickable(role = Role.Button) { onSecondary(entry) }
                            .semantics { contentDescription = action.label },
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(action.icon, null, tint = Color.White, modifier = Modifier.size(22.dp))
                    }
                }
            }
        }
    }
}

/** The hero's shape while its titles load. */
@Composable
fun ModernHeroSkeleton() {
    Box(
        Modifier
            .padding(horizontal = 26.dp)
            .fillMaxWidth()
            .aspectRatio(HERO_RATIO)
            .clip(RoundedCornerShape(ModernMetrics.HeroRadius))
            .background(MaterialTheme.colorScheme.surfaceContainerHighest),
    )
}

/**
 * The current hero image, blurred and faded into the background over the top ~640 dp of the page. It follows the
 * list in the draw phase only, so scrolling never recomposes it; a new image crossfades in.
 */
@Composable
fun ModernBackdrop(state: HeroBackdropState, listState: LazyListState, modifier: Modifier = Modifier) {
    val background = MaterialTheme.colorScheme.background
    // Heights of the first items, to follow the page once the top item has scrolled away.
    val heights = remember { IntArray(BACKDROP_ITEMS) { -1 } }
    Box(
        modifier
            .fillMaxWidth()
            .height(640.dp)
            .graphicsLayer {
                val visible = listState.layoutInfo.visibleItemsInfo
                visible.forEach { if (it.index < BACKDROP_ITEMS) heights[it.index] = it.size }
                val first = visible.firstOrNull()
                val above = first?.takeIf { it.index < BACKDROP_ITEMS }
                    ?.let {
                        (0 until it.index).sumOf { index -> heights[index].takeIf { h -> h >= 0 } ?: return@let null }
                    }
                if (first == null || above == null) {
                    alpha = if (first == null) 1f else 0f
                    translationY = 0f
                } else {
                    alpha = 1f
                    translationY = -(above + listState.firstVisibleItemScrollOffset).toFloat()
                }
            },
    ) {
        Crossfade(targetState = state.model, animationSpec = tween(450), label = "backdrop") { model ->
            if (model != null) {
                ShelfImage(
                    model,
                    Modifier
                        .fillMaxSize()
                        .graphicsLayer { alpha = 0.55f },
                    blurred = true,
                    placeholder = Color.Transparent,
                )
            }
        }
        Box(
            Modifier
                .fillMaxSize()
                .background(Brush.verticalGradient(0f to background.copy(alpha = 0.15f), 1f to background)),
        )
    }
}

private const val BACKDROP_ITEMS = 4
