package mihon.feature.media.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.painter.ColorPainter
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import eu.kanade.presentation.manga.components.MangaCover
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import tachiyomi.presentation.core.components.Badge
import tachiyomi.presentation.core.components.BadgeGroup
import tachiyomi.presentation.core.theme.IosColors

private val Placeholder = ColorPainter(Color(0x1F888888))

/** A thin progress bar in the accent colour on a translucent track. */
@Composable
fun MediaProgressBar(progress: Float, modifier: Modifier = Modifier, height: Dp = 3.dp) {
    if (progress <= 0f) return
    Box(
        modifier = modifier
            .fillMaxWidth()
            .height(height)
            .clip(CircleShape)
            .background(Color.White.copy(alpha = 0.28f)),
    ) {
        Box(
            Modifier
                .fillMaxWidth(progress.coerceIn(0f, 1f))
                .height(height)
                .clip(CircleShape)
                .background(MaterialTheme.colorScheme.primary),
        )
    }
}

/** A 16:9 still with rounded corners, and the play glyph when [showPlay]. */
@Composable
fun MediaStill(
    url: String?,
    modifier: Modifier = Modifier,
    progress: Float = 0f,
    showPlay: Boolean = false,
    corner: Dp = 10.dp,
) {
    val shape = RoundedCornerShape(corner)
    Box(
        modifier = modifier
            .aspectRatio(16f / 9f)
            .shadow(2.dp, shape, clip = false)
            .clip(shape)
            .background(MaterialTheme.colorScheme.surfaceContainerHighest),
    ) {
        AsyncImage(
            model = url,
            placeholder = Placeholder,
            error = Placeholder,
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = Modifier.fillMaxSize(),
        )
        if (progress > 0f || showPlay) {
            Box(
                Modifier
                    .fillMaxSize()
                    .background(
                        Brush.verticalGradient(0.55f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.55f)),
                    ),
            )
        }
        if (showPlay) {
            Box(
                modifier = Modifier
                    .align(Alignment.Center)
                    .size(36.dp)
                    .clip(CircleShape)
                    .background(Color.Black.copy(alpha = 0.45f))
                    .border(0.5.dp, Color.White.copy(alpha = 0.4f), CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Icon(MaterialSymbols.RoundedFilled.PlayArrow, null, tint = Color.White, modifier = Modifier.size(22.dp))
            }
        }
        MediaProgressBar(
            progress = progress,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(horizontal = 8.dp, vertical = 6.dp),
        )
    }
}

/**
 * A library poster: cover with the new-episode count badge, a progress bar under it and the title, the library
 * grid's iOS frame (CommonMangaItem's look).
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun MediaPosterCell(
    title: String,
    cover: String?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    progress: Float = 0f,
    badge: Int = 0,
    badgeDescription: String? = null,
    subtitle: String? = null,
    onLongClick: (() -> Unit)? = null,
    overlay: @Composable BoxScope.() -> Unit = {},
) {
    val haptic = LocalHapticFeedback.current
    val coverShape = RoundedCornerShape(8.dp)
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(10.dp))
            .combinedClickable(
                onClick = onClick,
                onLongClick = onLongClick?.let {
                    {
                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                        it()
                    }
                },
            )
            .padding(4.dp),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(MangaCover.Book.ratio)
                .shadow(3.dp, coverShape, clip = false)
                .clip(coverShape)
                .border(0.5.dp, MaterialTheme.colorScheme.primary.copy(alpha = 0.1f), coverShape),
        ) {
            MangaCover.Book(data = cover, modifier = Modifier.fillMaxWidth(), contentDescription = title)
            overlay()
            if (badge > 0) {
                BadgeGroup(
                    modifier = Modifier
                        .padding(5.dp)
                        .align(Alignment.TopEnd)
                        .semantics { badgeDescription?.let { contentDescription = it } },
                ) {
                    Badge(text = "$badge")
                }
            }
            if (progress > 0f) {
                MediaProgressBar(
                    progress = progress,
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .padding(horizontal = 6.dp, vertical = 6.dp),
                )
            }
        }
        Text(
            text = title,
            fontSize = 12.sp,
            lineHeight = 16.sp,
            minLines = 2,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            style = MaterialTheme.typography.titleSmall,
            modifier = Modifier.padding(top = 6.dp, start = 2.dp, end = 2.dp),
        )
        if (subtitle != null) {
            Text(
                text = subtitle,
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(horizontal = 2.dp),
            )
        }
    }
}

/** The small "Unverified" capsule shown next to sources from repositories that don't pin their scripts. */
@Composable
fun UnverifiedBadge(label: String) {
    Text(
        text = label,
        style = MaterialTheme.typography.labelSmall,
        color = IosColors.Orange,
        modifier = Modifier
            .clip(CircleShape)
            .background(IosColors.Orange.copy(alpha = 0.14f))
            .padding(horizontal = 7.dp, vertical = 2.dp),
    )
}

/** A row of small capsules (types, genres). */
@Composable
fun MediaChips(labels: List<String>, modifier: Modifier = Modifier) {
    if (labels.isEmpty()) return
    Row(modifier = modifier, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
        labels.forEach { label ->
            Text(
                text = label,
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                modifier = Modifier
                    .clip(CircleShape)
                    .background(MaterialTheme.colorScheme.surfaceContainerHighest)
                    .padding(horizontal = 7.dp, vertical = 2.dp),
            )
        }
    }
}

/** A fixed-width poster for horizontal carousels. */
@Composable
fun MediaCarouselPoster(
    title: String,
    cover: String?,
    onClick: () -> Unit,
    subtitle: String? = null,
    onLongClick: (() -> Unit)? = null,
) {
    MediaPosterCell(
        title = title,
        cover = cover,
        onClick = onClick,
        subtitle = subtitle,
        onLongClick = onLongClick,
        modifier = Modifier.width(118.dp),
    )
}
