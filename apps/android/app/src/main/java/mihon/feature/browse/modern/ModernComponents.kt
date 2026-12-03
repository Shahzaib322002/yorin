package mihon.feature.browse.modern

import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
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
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import coil3.request.ImageRequest
import coil3.request.allowHardware
import coil3.request.transformations
import coil3.size.Precision
import mihon.feature.media.discover.Loadable
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.ChevronRight
import mihon.icons.materialsymbols.rounded.MoreHoriz
import mihon.icons.materialsymbols.rounded.Refresh
import mihon.icons.materialsymbols.rounded.Tune
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.IosColors
import tachiyomi.presentation.core.theme.card

/** One title on a Modern shelf. [cover] and [art] are Coil models: a URL, or a manga's cover data. */
@Immutable
data class ShelfItem(
    val id: String,
    val title: String,
    val subtitle: String? = null,
    val cover: Any? = null,
    /** Wide art (a banner or background); the blurred cover stands in without it. */
    val art: Any? = null,
    val inLibrary: Boolean = false,
    /** Progress through the title, 0 to 1 (Continue). */
    val progress: Float? = null,
    /** A time on the cover (Schedule). */
    val badge: ScheduleBadge? = null,
)

/** Spacing and radii of Modern Browse, as on iOS. */
object ModernMetrics {
    val Gutter = 16.dp
    val SectionSpacing = 28.dp
    val CoverRadius = 10.dp
    val CardRadius = 16.dp
    val HeroRadius = 22.dp
    val ItemSpacing = 12.dp
}

/** One look for every shelf on the page. */
@Immutable
data class ShelfLook(val style: BrowseCardStyle, val size: BrowseCoverSize, val accent: Color)

/**
 * An image for a shelf. Requests are sized by the layout (Coil reads the constraints), so a 96 dp cover never
 * decodes a full page. [blurred] decodes a tiny copy and blurs it once on Coil's worker, for card backdrops.
 */
@Composable
fun ShelfImage(
    model: Any?,
    modifier: Modifier = Modifier,
    blurred: Boolean = false,
    contentScale: ContentScale = ContentScale.Crop,
    placeholder: Color = MaterialTheme.colorScheme.surfaceContainerHighest,
) {
    val context = LocalContext.current
    val request = remember(model, blurred) {
        if (model == null) {
            null
        } else if (blurred) {
            ImageRequest.Builder(context)
                .data(model)
                .size(BlurTransformation.SAMPLE_SIZE)
                .precision(Precision.INEXACT)
                .allowHardware(false)
                .transformations(BlurTransformation())
                .build()
        } else {
            model
        }
    }
    Box(modifier.background(placeholder)) {
        if (request != null) {
            AsyncImage(
                model = request,
                contentDescription = null,
                contentScale = contentScale,
                modifier = Modifier.fillMaxSize(),
            )
        }
    }
}

/** A shelf's header: bold title, optional source icon and caption, a "…" menu and See all. */
@Composable
fun ModernSectionHeader(
    title: String,
    accent: Color,
    modifier: Modifier = Modifier,
    caption: String? = null,
    icon: (@Composable () -> Unit)? = null,
    menu: (@Composable (dismiss: () -> Unit) -> Unit)? = null,
    onSeeAll: (() -> Unit)? = null,
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(start = ModernMetrics.Gutter, end = 4.dp, bottom = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            Box(Modifier.size(30.dp).clip(RoundedCornerShape(7.dp))) { icon() }
            Spacer(Modifier.width(10.dp))
        }
        Column(
            Modifier
                .weight(1f)
                .semantics(mergeDescendants = true) { heading() },
        ) {
            Text(
                text = title,
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Bold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (caption != null) {
                Text(
                    text = caption,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (menu != null) {
            var open by remember { mutableStateOf(false) }
            Box {
                IconButton(onClick = { open = true }) {
                    Icon(
                        MaterialSymbols.Rounded.MoreHoriz,
                        contentDescription = stringResource(MR.strings.browse_options),
                        tint = accent,
                    )
                }
                DropdownMenu(expanded = open, onDismissRequest = { open = false }) { menu { open = false } }
            }
        }
        if (onSeeAll != null) {
            TextButton(onClick = onSeeAll) {
                Text(
                    stringResource(MR.strings.media_see_all),
                    color = accent,
                    style = MaterialTheme.typography.bodyLarge,
                )
                Icon(MaterialSymbols.Rounded.ChevronRight, null, tint = accent, modifier = Modifier.size(20.dp))
            }
        }
    }
}

/**
 * A shelf's row of cards for [state]: pulsing skeletons while it loads, a quiet card with Retry when it failed, and
 * nothing (or [emptyText]) when it came back empty.
 */
@Composable
fun ShelfRow(
    state: Loadable<List<ShelfItem>>,
    look: ShelfLook,
    title: String,
    onRetry: () -> Unit,
    onOpen: (ShelfItem) -> Unit,
    modifier: Modifier = Modifier,
    onLongClick: ((ShelfItem) -> Unit)? = null,
    emptyText: String? = null,
) {
    when (state) {
        Loadable.Loading -> ShelfSkeleton(look, modifier)
        is Loadable.Failed -> ShelfFailedCard(title, state.error, onRetry, modifier)
        is Loadable.Ready -> if (state.value.isEmpty()) {
            if (emptyText != null) {
                Text(
                    emptyText,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = modifier.padding(horizontal = ModernMetrics.Gutter),
                )
            }
        } else {
            ShelfItems(state.value, look, onOpen, modifier, onLongClick)
        }
    }
}

@Composable
fun ShelfItems(
    items: List<ShelfItem>,
    look: ShelfLook,
    onOpen: (ShelfItem) -> Unit,
    modifier: Modifier = Modifier,
    onLongClick: ((ShelfItem) -> Unit)? = null,
) {
    LazyRow(
        modifier = modifier,
        contentPadding = PaddingValues(horizontal = ModernMetrics.Gutter),
        horizontalArrangement = Arrangement.spacedBy(ModernMetrics.ItemSpacing),
    ) {
        items(items, key = { it.id }, contentType = { look.style }) { item ->
            ShelfCard(
                item = item,
                look = look,
                onClick = { onOpen(item) },
                onLongClick = onLongClick?.let { { it(item) } },
            )
        }
    }
}

/** A card in [look]'s style: the cover, the cover with its title, or a wide card. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun ShelfCard(item: ShelfItem, look: ShelfLook, onClick: () -> Unit, onLongClick: (() -> Unit)? = null) {
    val description = cardDescription(item)
    val click = Modifier
        .clip(RoundedCornerShape(ModernMetrics.CoverRadius))
        .combinedClickable(onClick = onClick, onLongClick = onLongClick)
        .clearAndSetSemantics { contentDescription = description }
    if (look.style == BrowseCardStyle.WIDE) {
        WideCard(item, look.size.wideWidth.dp, click)
        return
    }
    Column(Modifier.width(look.size.posterWidth.dp).then(click)) {
        Box(
            Modifier
                .fillMaxWidth()
                .aspectRatio(2f / 3f)
                .clip(RoundedCornerShape(ModernMetrics.CoverRadius)),
        ) {
            ShelfImage(item.cover, Modifier.fillMaxSize())
            CoverOverlays(item, look.accent)
        }
        if (look.style == BrowseCardStyle.COVER_TITLE) {
            Spacer(Modifier.height(6.dp))
            Text(
                item.title,
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.Medium,
                maxLines = 2,
                minLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                item.subtitle.orEmpty(),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun CoverOverlays(item: ShelfItem, accent: Color) {
    Box(Modifier.fillMaxSize()) {
        if (item.inLibrary) {
            Text(
                stringResource(MR.strings.in_library),
                style = MaterialTheme.typography.labelSmall,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                modifier = Modifier
                    .padding(6.dp)
                    .clip(CircleShape)
                    .background(accent)
                    .padding(horizontal = 7.dp, vertical = 2.dp),
            )
        }
        item.badge?.let { badge ->
            TimeBadge(badge, Modifier.align(Alignment.BottomStart))
        }
        item.progress?.let { progress ->
            ProgressLine(
                progress,
                accent,
                Modifier
                    .align(Alignment.BottomCenter)
                    .padding(horizontal = 8.dp, vertical = 8.dp),
            )
        }
    }
}

/** A time on a cover: white on a dark capsule, red while live. */
@Composable
fun TimeBadge(badge: ScheduleBadge, modifier: Modifier = Modifier) {
    Text(
        scheduleBadgeText(badge),
        style = MaterialTheme.typography.labelSmall,
        fontWeight = FontWeight.Bold,
        color = Color.White,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = modifier
            .padding(5.dp)
            .clip(CircleShape)
            .background(if (badge == ScheduleBadge.Live) IosColors.Red else Color.Black.copy(alpha = 0.62f))
            .padding(horizontal = 6.dp, vertical = 3.dp),
    )
}

@Composable
fun scheduleBadgeText(badge: ScheduleBadge): String = when (badge) {
    ScheduleBadge.Live -> stringResource(MR.strings.schedule_live)
    is ScheduleBadge.In -> stringResource(MR.strings.schedule_in, badge.countdown)
    is ScheduleBadge.Tomorrow -> stringResource(MR.strings.browse_schedule_tomorrow, badge.time)
    is ScheduleBadge.Day -> "${badge.day} ${badge.time}"
}

@Composable
fun ProgressLine(progress: Float, accent: Color, modifier: Modifier = Modifier, height: Dp = 4.dp) {
    Box(
        modifier
            .fillMaxWidth()
            .height(height)
            .clip(CircleShape)
            .background(Color.White.copy(alpha = 0.35f)),
    ) {
        Box(
            Modifier
                .fillMaxHeight()
                .fillMaxWidth(progress.coerceIn(0f, 1f))
                .background(accent),
        )
    }
}

/** A 16:10 card: the wide art, or the blurred cover with the cover at the right; the title over a gradient. */
@Composable
private fun WideCard(item: ShelfItem, width: Dp, modifier: Modifier) {
    Box(
        modifier
            .width(width)
            .aspectRatio(16f / 10f)
            .clip(RoundedCornerShape(ModernMetrics.CardRadius)),
    ) {
        if (item.art != null) {
            ShelfImage(item.art, Modifier.fillMaxSize())
        } else {
            ShelfImage(
                item.cover,
                Modifier.fillMaxSize().graphicsLayer {
                    scaleX = 1.3f
                    scaleY = 1.3f
                },
                blurred = true,
            )
            BoxWithConstraints(Modifier.fillMaxSize()) {
                val coverHeight = maxHeight * 0.8f
                ShelfImage(
                    item.cover,
                    Modifier
                        .align(Alignment.CenterEnd)
                        .padding(end = 14.dp)
                        .height(coverHeight)
                        .aspectRatio(2f / 3f)
                        .rotate(2.5f)
                        .clip(RoundedCornerShape(6.dp)),
                )
            }
        }
        Box(
            Modifier
                .fillMaxSize()
                .background(Brush.verticalGradient(0.35f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.78f))),
        )
        Column(
            Modifier
                .align(Alignment.BottomStart)
                .padding(12.dp)
                .fillMaxWidth(if (item.art == null) 0.6f else 1f),
        ) {
            Text(
                item.title,
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            item.subtitle?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodySmall,
                    color = Color.White.copy(alpha = 0.8f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        item.badge?.let { TimeBadge(it, Modifier.align(Alignment.TopStart)) }
    }
}

/** "Title, caption, In library, 40 percent". */
@Composable
private fun cardDescription(item: ShelfItem): String {
    val parts = listOfNotNull(
        item.title,
        item.badge?.let { scheduleBadgeText(it) },
        item.subtitle,
        if (item.inLibrary) stringResource(MR.strings.in_library) else null,
        item.progress?.let { stringResource(MR.strings.browse_percent_spoken, (it * 100).toInt()) },
    )
    return parts.joinToString(", ")
}

/** Card-shaped placeholders that pulse while a shelf loads; the pulse only redraws, it never recomposes. */
@Composable
fun ShelfSkeleton(look: ShelfLook, modifier: Modifier = Modifier) {
    val transition = rememberInfiniteTransition(label = "skeleton")
    val alpha = transition.animateFloat(
        initialValue = 0.45f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(850), RepeatMode.Reverse),
        label = "pulse",
    )
    val loading = stringResource(MR.strings.loading)
    val fill = MaterialTheme.colorScheme.surfaceContainerHighest
    Row(
        modifier = modifier
            .padding(horizontal = ModernMetrics.Gutter)
            .graphicsLayer { this.alpha = alpha.value }
            .clearAndSetSemantics { contentDescription = loading },
        horizontalArrangement = Arrangement.spacedBy(ModernMetrics.ItemSpacing),
    ) {
        repeat(4) {
            if (look.style == BrowseCardStyle.WIDE) {
                Box(
                    Modifier
                        .width(look.size.wideWidth.dp)
                        .aspectRatio(16f / 10f)
                        .clip(RoundedCornerShape(ModernMetrics.CardRadius))
                        .background(fill),
                )
            } else {
                Column(Modifier.width(look.size.posterWidth.dp)) {
                    Box(
                        Modifier
                            .fillMaxWidth()
                            .aspectRatio(2f / 3f)
                            .clip(RoundedCornerShape(ModernMetrics.CoverRadius))
                            .background(fill),
                    )
                    if (look.style == BrowseCardStyle.COVER_TITLE) {
                        Spacer(Modifier.height(8.dp))
                        Box(Modifier.fillMaxWidth(0.8f).height(10.dp).clip(CircleShape).background(fill))
                    }
                }
            }
        }
    }
}

/** What a shelf shows when it couldn't load: a quiet card with the reason and Retry, never the whole page. */
@Composable
fun ShelfFailedCard(title: String, error: Throwable, onRetry: () -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = ModernMetrics.Gutter)
            .clip(RoundedCornerShape(ModernMetrics.CardRadius))
            .background(MaterialTheme.colorScheme.card)
            .heightIn(min = 64.dp)
            .padding(start = 16.dp, end = 4.dp, top = 10.dp, bottom = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(
                stringResource(MR.strings.discover_row_failed, title),
                style = MaterialTheme.typography.bodyLarge,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            val reason = error.message?.takeIf { it.isNotBlank() } ?: error::class.simpleName.orEmpty()
            if (reason.isNotEmpty()) {
                Text(
                    reason,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        TextButton(onClick = onRetry) {
            Icon(MaterialSymbols.Rounded.Refresh, null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(4.dp))
            Text(stringResource(MR.strings.action_retry))
        }
    }
}

/** The Customize Browse button at the bottom of the page. */
@Composable
fun CustomizeBrowseButton(accent: Color, onClick: () -> Unit) {
    Box(Modifier.fillMaxWidth().padding(top = 8.dp), contentAlignment = Alignment.Center) {
        TextButton(
            onClick = onClick,
            modifier = Modifier
                .clip(CircleShape)
                .background(accent.copy(alpha = 0.14f)),
            contentPadding = PaddingValues(horizontal = 20.dp, vertical = 10.dp),
        ) {
            Icon(MaterialSymbols.Rounded.Tune, null, tint = accent, modifier = Modifier.size(20.dp))
            Spacer(Modifier.width(8.dp))
            Text(
                stringResource(MR.strings.browse_customize),
                color = accent,
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.SemiBold,
            )
        }
    }
}

/** A menu entry of a shelf's "…" menu. */
@Composable
fun ShelfMenuItem(text: String, onClick: () -> Unit) {
    DropdownMenuItem(text = { Text(text) }, onClick = onClick)
}
