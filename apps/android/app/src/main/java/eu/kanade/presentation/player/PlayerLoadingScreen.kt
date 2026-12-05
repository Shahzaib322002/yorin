package eu.kanade.presentation.player

import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.keyframes
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import coil3.request.ImageRequest
import eu.kanade.tachiyomi.ui.player.LoadingStatus
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/**
 * The screen while a stream is found and opened, after desktop's `IntroScreen` (and Stremio's): the title's logo
 * breathing and filling with its colour left to right over its dimmed, softened backdrop, then the episode, the
 * source and a status line that follows the real state. Without a logo, or while it loads or after it fails, the
 * title stands in, set large and filled the same way. [tv] sizes it for the 10-foot screen.
 */
@Composable
fun PlayerLoadingScreen(
    title: String,
    logoUrl: String?,
    backdropUrl: String?,
    episodeLine: String?,
    source: String?,
    status: LoadingStatus?,
    tv: Boolean,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val motion = rememberInfiniteTransition(label = "loading")
    val breathe by motion.animateFloat(
        initialValue = 0.985f,
        targetValue = 1.015f,
        animationSpec = infiniteRepeatable(tween(1_400, easing = FastOutSlowInEasing), RepeatMode.Reverse),
        label = "breathe",
    )
    val drift by motion.animateFloat(
        initialValue = 1.04f,
        targetValue = 1.1f,
        animationSpec = infiniteRepeatable(tween(22_000, easing = LinearEasing), RepeatMode.Reverse),
        label = "drift",
    )
    // The colour sweeps in, holds, fades, and starts again (desktop's 2.8 s `fill`).
    val sweep by motion.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            keyframes {
                durationMillis = FILL_MS
                0f at 0
                1f at (FILL_MS * 0.62f).toInt() using FastOutSlowInEasing
                1f at FILL_MS
            },
        ),
        label = "sweep",
    )
    val fillAlpha by motion.animateFloat(
        initialValue = 1f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            keyframes {
                durationMillis = FILL_MS
                1f at (FILL_MS * 0.84f).toInt()
                0f at FILL_MS
            },
        ),
        label = "fillAlpha",
    )
    val glow by motion.animateFloat(
        initialValue = 0.2f,
        targetValue = 0.34f,
        animationSpec = infiniteRepeatable(tween(1_400, easing = FastOutSlowInEasing), RepeatMode.Reverse),
        label = "glow",
    )

    BoxWithConstraints(
        modifier
            .fillMaxSize()
            .background(Color.Black)
            .semantics { contentDescription = title },
        contentAlignment = Alignment.Center,
    ) {
        if (backdropUrl != null) {
            // Decoded tiny and stretched, which reads as a blur on every Android version without blurring live.
            val request = remember(backdropUrl) {
                ImageRequest.Builder(context).data(backdropUrl).size(64, 36)
                    .memoryCacheKey("player-loading-backdrop:$backdropUrl").build()
            }
            AsyncImage(
                model = request,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                alpha = 0.5f,
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer {
                        scaleX = drift
                        scaleY = drift
                    },
            )
        }
        Box(
            Modifier.fillMaxSize().background(
                Brush.radialGradient(
                    0f to Color.Black.copy(alpha = 0.1f),
                    1f to Color.Black.copy(alpha = 0.75f),
                    radius = maxOf(constraints.maxWidth, constraints.maxHeight) * 0.75f,
                ),
            ),
        )

        val logoWidth = minOf(maxWidth * 0.44f, if (tv) 440.dp else 360.dp)
        val logoHeight = maxHeight * 0.24f
        val titleWidth = maxWidth * 0.72f
        var loaded by remember(logoUrl) { mutableStateOf(false) }
        var failed by remember(logoUrl) { mutableStateOf(false) }
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(if (tv) 18.dp else 14.dp),
            modifier = Modifier
                .padding(horizontal = 24.dp)
                .graphicsLayer {
                    scaleX = breathe
                    scaleY = breathe
                },
        ) {
            Box(contentAlignment = Alignment.Center) {
                @Composable
                fun Layers(content: @Composable (base: Boolean) -> Unit) {
                    Box(Modifier.graphicsLayer { alpha = glow }) { content(true) }
                    Box(Modifier.sweepFill(sweep, fillAlpha)) { content(false) }
                }
                if (logoUrl != null && !failed) {
                    // Loads hidden; the pair takes over once it has.
                    AsyncImage(
                        model = logoUrl,
                        contentDescription = null,
                        onSuccess = { loaded = true },
                        onError = { failed = true },
                        modifier = Modifier.width(1.dp).graphicsLayer { alpha = 0f },
                    )
                }
                if (loaded && !failed) {
                    Layers { base ->
                        AsyncImage(
                            model = logoUrl,
                            contentDescription = null,
                            contentScale = ContentScale.Fit,
                            colorFilter = if (base) Greyscale else null,
                            modifier = Modifier.widthIn(max = logoWidth).heightIn(max = logoHeight),
                        )
                    }
                } else if (title.isNotBlank()) {
                    Layers {
                        Text(
                            title,
                            color = Color.White,
                            fontSize = if (tv) 54.sp else 38.sp,
                            lineHeight = if (tv) 58.sp else 41.sp,
                            fontWeight = FontWeight.ExtraBold,
                            letterSpacing = (-1).sp,
                            textAlign = TextAlign.Center,
                            maxLines = 3,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.widthIn(max = titleWidth),
                        )
                    }
                }
            }
            val meta = listOfNotNull(episodeLine?.ifBlank { null }, source?.ifBlank { null }).joinToString("  ·  ")
            if (meta.isNotEmpty()) {
                Text(
                    meta,
                    color = Color.White.copy(alpha = 0.85f),
                    fontSize = if (tv) 20.sp else 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    textAlign = TextAlign.Center,
                )
            }
            status?.let {
                Text(
                    loadingText(it),
                    color = Color.White.copy(alpha = 0.6f),
                    fontSize = if (tv) 17.sp else 13.sp,
                    fontWeight = FontWeight.SemiBold,
                    letterSpacing = 0.3.sp,
                    maxLines = 1,
                )
            }
        }
    }
}

@Composable
fun loadingText(status: LoadingStatus): String = when (status) {
    LoadingStatus.Searching -> stringResource(MR.strings.player_loading_searching)
    LoadingStatus.TorrentInfo -> stringResource(MR.strings.player_loading_torrent_info)
    is LoadingStatus.FindingPeers -> stringResource(MR.strings.player_loading_peers, status.peers)
    is LoadingStatus.Connecting -> status.source?.let { stringResource(MR.strings.player_loading_connecting, it) }
        ?: stringResource(MR.strings.player_loading_connecting_plain)
    is LoadingStatus.Buffering -> stringResource(MR.strings.player_loading_buffering, status.percent)
}

/** Reveals the content left to right up to [progress] behind a soft edge, faded by [alpha]. */
private fun Modifier.sweepFill(progress: Float, alpha: Float) = this
    .graphicsLayer {
        compositingStrategy = CompositingStrategy.Offscreen
        this.alpha = alpha
    }
    .drawWithContent {
        drawContent()
        val width = size.width
        val edge = -0.2f * width + progress * 1.4f * width
        drawRect(
            Brush.horizontalGradient(
                0f to Color.Black,
                1f to Color.Transparent,
                startX = edge - 0.12f * width,
                endX = edge + 0.12f * width,
            ),
            blendMode = BlendMode.DstIn,
        )
    }

private val Greyscale = ColorFilter.colorMatrix(ColorMatrix().apply { setToSaturation(0f) })

private const val FILL_MS = 2_800
