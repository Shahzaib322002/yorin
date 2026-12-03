package mihon.feature.whatsnew

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.icerock.moko.resources.StringResource
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.icon
import mihon.feature.media.ui.label
import mihon.feature.media.ui.tint
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Check
import mihon.icons.materialsymbols.rounded.ClosedCaption
import mihon.icons.materialsymbols.rounded.Explore
import mihon.icons.materialsymbols.rounded.FastForward
import mihon.icons.materialsymbols.rounded.Hub
import mihon.icons.materialsymbols.rounded.KeyboardArrowDown
import mihon.icons.materialsymbols.rounded.Sync
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedSwitchRow
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.IosColors
import tachiyomi.presentation.core.util.collectAsState

/** The versionCode that brought watching. */
const val MEDIA_SHOWCASE_VERSION = 50

private const val PAGES = 6
internal val ShowcaseHeight = 560.dp

/**
 * The big "Anime, Movies & TV" release: six animated pages, with the feature's switch on the first. [onFinish] runs
 * after the last page (or Skip).
 */
@Composable
fun MediaShowcase(onFinish: () -> Unit, finishLabel: StringResource = MR.strings.whats_new_done) {
    val pager = rememberPagerState { PAGES }
    val haptic = LocalHapticFeedback.current
    LaunchedEffect(pager.currentPage) {
        if (pager.currentPage > 0) haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
    }
    Column(Modifier.padding(bottom = 16.dp)) {
        HorizontalPager(state = pager, modifier = Modifier.fillMaxWidth().height(ShowcaseHeight)) { page ->
            when (page) {
                0 -> IntroPage()
                1 -> ModesPage(active = pager.currentPage == 1)
                2 -> GesturesPage()
                3 -> SkipPage(active = pager.currentPage == 3)
                4 -> SourcesPage(active = pager.currentPage == 4)
                else -> ComingSoonPage(active = pager.currentPage == 5)
            }
        }
        ShowcaseFooter(pager, onFinish, finishLabel)
    }
}

/** The page dots and Skip / Next (or [finishLabel] on the last page) under a showcase's pager. */
@Composable
internal fun ShowcaseFooter(pager: PagerState, onFinish: () -> Unit, finishLabel: StringResource) {
    val scope = rememberCoroutineScope()
    Row(
        Modifier.fillMaxWidth().padding(vertical = 10.dp),
        horizontalArrangement = Arrangement.Center,
    ) {
        repeat(pager.pageCount) { index ->
            val color by animateColorAsState(
                if (index ==
                    pager.currentPage
                ) {
                    MaterialTheme.colorScheme.primary
                } else {
                    MaterialTheme.colorScheme.outlineVariant
                },
                label = "dot",
            )
            Box(
                Modifier
                    .padding(horizontal = 4.dp)
                    .size(if (index == pager.currentPage) 9.dp else 7.dp)
                    .clip(CircleShape)
                    .background(color),
            )
        }
    }
    val last = pager.currentPage == pager.pageCount - 1
    Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) {
        if (!last) {
            TextButton(onClick = onFinish) { Text(stringResource(MR.strings.media_showcase_skip)) }
        }
        Spacer(Modifier.weight(1f))
        Button(
            onClick = {
                if (last) onFinish() else scope.launch { pager.animateScrollToPage(pager.currentPage + 1) }
            },
        ) {
            Text(stringResource(if (last) finishLabel else MR.strings.media_showcase_next))
        }
    }
}

@Composable
internal fun PageText(title: StringResource, body: StringResource) {
    Text(
        text = stringResource(title),
        style = MaterialTheme.typography.headlineSmall,
        fontWeight = FontWeight.Bold,
        textAlign = TextAlign.Center,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 6.dp),
    )
    Text(
        text = stringResource(body),
        style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        textAlign = TextAlign.Center,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 28.dp),
    )
}

/** The stage every page draws its hero on: a rounded, softly glowing gradient. */
@Composable
internal fun Stage(colors: List<Color>, content: @Composable BoxScope.() -> Unit) {
    val transition = rememberInfiniteTransition(label = "stage")
    val shift by transition.animateFloat(
        0f,
        1f,
        infiniteRepeatable(tween(6000, easing = LinearEasing), RepeatMode.Reverse),
        label = "shift",
    )
    Box(
        modifier = Modifier
            .padding(horizontal = 20.dp, vertical = 12.dp)
            .fillMaxWidth()
            .height(280.dp)
            .clip(RoundedCornerShape(28.dp))
            .background(
                Brush.linearGradient(
                    colors,
                    start = Offset(0f, 600f * shift),
                    end = Offset(900f, 600f * (1 - shift)),
                ),
            ),
        contentAlignment = Alignment.Center,
        content = content,
    )
}

@Composable
private fun IntroPage() {
    val prefs = LocalContext.current.appGraph.mediaPreferences
    val enabled by prefs.enabled.collectAsState()
    val transition = rememberInfiniteTransition(label = "intro")
    val float by transition.animateFloat(
        -1f,
        1f,
        infiniteRepeatable(tween(2600, easing = FastOutSlowInEasing), RepeatMode.Reverse),
        label = "float",
    )
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Stage(listOf(Color(0xFF1B1035), Color(0xFF5B2A86), Color(0xFFFF2D55))) {
            val cards = listOf(
                Triple(MediaMode.MANGA, -96f, -9f),
                Triple(MediaMode.ANIME, 0f, 0f),
                Triple(MediaMode.MOVIES_TV, 96f, 9f),
            )
            cards.forEachIndexed { index, (mode, x, angle) ->
                val lift = if (index == 1) 14f * float else -8f * float
                PosterCard(
                    mode = mode,
                    modifier = Modifier
                        .offset(x = x.dp, y = lift.dp)
                        .rotate(angle + float * (index - 1) * 2)
                        .scale(if (index == 1) 1.12f else 0.92f),
                )
            }
        }
        PageText(MR.strings.media_showcase_intro_title, MR.strings.media_showcase_intro)
        GroupedSection(modifier = Modifier.padding(top = 12.dp)) {
            GroupedSwitchRow(
                title = stringResource(MR.strings.pref_media_enabled),
                subtitle = stringResource(MR.strings.pref_media_enabled_summary),
                checked = enabled,
                onCheckedChange = prefs.enabled::set,
                icon = MediaMode.ANIME.icon,
                iconColor = IosColors.Pink,
            )
        }
    }
}

@Composable
private fun PosterCard(mode: MediaMode, modifier: Modifier = Modifier) {
    Box(
        modifier = modifier
            .width(104.dp)
            .aspectRatio(2f / 3f)
            .clip(RoundedCornerShape(14.dp))
            .background(Brush.verticalGradient(listOf(mode.tint.copy(alpha = 0.95f), Color.Black.copy(alpha = 0.85f))))
            .border(1.dp, Color.White.copy(alpha = 0.25f), RoundedCornerShape(14.dp)),
        contentAlignment = Alignment.Center,
    ) {
        Icon(mode.icon, null, tint = Color.White, modifier = Modifier.size(40.dp))
        Text(
            mode.label(),
            color = Color.White,
            style = MaterialTheme.typography.labelMedium,
            modifier = Modifier.align(Alignment.BottomCenter).padding(8.dp),
        )
    }
}

@Composable
private fun ModesPage(active: Boolean) {
    var index by remember { mutableIntStateOf(0) }
    LaunchedEffect(active) {
        while (active) {
            delay(1700)
            index = (index + 1) % MediaMode.entries.size
        }
    }
    val mode = MediaMode.entries[index]
    val tint by animateColorAsState(mode.tint, tween(500), label = "tint")
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Stage(listOf(Color(0xFF0F172A), tint.copy(alpha = 0.9f))) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(Color.White.copy(alpha = 0.18f))
                        .border(0.5.dp, Color.White.copy(alpha = 0.4f), CircleShape)
                        .padding(horizontal = 14.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    AnimatedContent(
                        targetState = mode,
                        transitionSpec = {
                            (slideInVertically { it } + fadeIn()) togetherWith (slideOutVertically { -it } + fadeOut())
                        },
                        label = "chip",
                    ) { current ->
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(current.icon, null, tint = Color.White, modifier = Modifier.size(20.dp))
                            Spacer(Modifier.width(6.dp))
                            Text(current.label(), color = Color.White, style = MaterialTheme.typography.titleSmall)
                        }
                    }
                    Icon(MaterialSymbols.Rounded.KeyboardArrowDown, null, tint = Color.White)
                }
                Spacer(Modifier.height(18.dp))
                AnimatedContent(targetState = mode, transitionSpec = {
                    fadeIn(tween(400)) togetherWith
                        fadeOut(tween(400))
                }, label = "grid") { current ->
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        repeat(4) { i ->
                            Box(
                                Modifier
                                    .width(56.dp)
                                    .aspectRatio(
                                        if (current ==
                                            MediaMode.MANGA
                                        ) {
                                            2f / 3f
                                        } else if (i == 0) {
                                            16f / 9f * 0.7f
                                        } else {
                                            2f / 3f
                                        },
                                    )
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(Color.White.copy(alpha = 0.22f + i * 0.08f)),
                            )
                        }
                    }
                }
            }
        }
        PageText(MR.strings.media_showcase_modes_title, MR.strings.media_showcase_modes)
    }
}

@Composable
private fun GesturesPage() {
    val transition = rememberInfiniteTransition(label = "gestures")
    val tap by transition.animateFloat(0f, 1f, infiniteRepeatable(tween(1400), RepeatMode.Restart), label = "tap")
    val swipe by transition.animateFloat(
        0f,
        1f,
        infiniteRepeatable(tween(2000, easing = FastOutSlowInEasing), RepeatMode.Reverse),
        label = "swipe",
    )
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Stage(listOf(Color(0xFF000000), Color(0xFF1C1C1E), Color(0xFF3A0CA3))) {
            Box(
                Modifier
                    .fillMaxWidth(0.86f)
                    .aspectRatio(16f / 9f)
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color.White.copy(alpha = 0.06f))
                    .border(0.5.dp, Color.White.copy(alpha = 0.3f), RoundedCornerShape(16.dp)),
            ) {
                Canvas(Modifier.fillMaxSize()) {
                    val radius = size.height * 0.35f * tap
                    drawCircle(
                        Color.White.copy(alpha = 0.35f * (1 - tap)),
                        radius,
                        Offset(
                            size.width * 0.8f,
                            size.height / 2,
                        ),
                    )
                    val y = size.height * (0.8f - 0.6f * swipe)
                    drawCircle(Color.White.copy(alpha = 0.6f), 10.dp.toPx(), Offset(size.width * 0.12f, y))
                    drawLine(
                        Color.White.copy(alpha = 0.25f),
                        Offset(size.width * 0.12f, size.height * 0.2f),
                        Offset(size.width * 0.12f, size.height * 0.8f),
                        strokeWidth = 3.dp.toPx(),
                    )
                }
                GesturePill(
                    "+10s",
                    MaterialSymbols.Rounded.FastForward,
                    Modifier.align(Alignment.CenterEnd).padding(end = 18.dp),
                )
                GesturePill(
                    "2×",
                    MaterialSymbols.Rounded.FastForward,
                    Modifier.align(Alignment.TopCenter).padding(top = 10.dp),
                )
                Icon(
                    MaterialSymbols.RoundedFilled.PlayArrow,
                    null,
                    tint = Color.White,
                    modifier = Modifier.align(Alignment.Center).size(44.dp),
                )
            }
        }
        PageText(MR.strings.media_showcase_player_title, MR.strings.media_showcase_player)
    }
}

@Composable
private fun GesturePill(text: String, icon: ImageVector, modifier: Modifier) {
    Row(
        modifier = modifier
            .clip(CircleShape)
            .background(Color.Black.copy(alpha = 0.55f))
            .padding(horizontal = 10.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = Color.White, modifier = Modifier.size(14.dp))
        Spacer(Modifier.width(4.dp))
        Text(text, color = Color.White, fontSize = 12.sp)
    }
}

@Composable
private fun SkipPage(active: Boolean) {
    val transition = rememberInfiniteTransition(label = "skip")
    val progress by transition.animateFloat(
        0f,
        1f,
        infiniteRepeatable(tween(4200, easing = LinearEasing)),
        label = "progress",
    )
    val showSkip = active && progress in 0.08f..0.42f
    val showNext = active && progress > 0.78f
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Stage(listOf(Color(0xFF111111), Color(0xFF2B2D42), Color(0xFFEF476F))) {
            SkipStage(progress, showSkip, showNext)
        }
        PageText(MR.strings.media_showcase_skip_title, MR.strings.media_showcase_skip_body)
    }
}

@Composable
private fun SkipStage(progress: Float, showSkip: Boolean, showNext: Boolean) {
    Box(Modifier.fillMaxSize().padding(22.dp)) {
        AnimatedVisibility(
            visible = showSkip,
            enter = slideInHorizontally { it } + fadeIn(),
            exit = fadeOut(),
            modifier = Modifier.align(Alignment.BottomEnd).padding(bottom = 36.dp),
        ) {
            ShowcasePill(stringResource(MR.strings.media_showcase_skip_intro), MaterialSymbols.Rounded.FastForward)
        }
        AnimatedVisibility(
            visible = showNext,
            enter = scaleIn() + fadeIn(),
            exit = fadeOut(),
            modifier = Modifier.align(Alignment.TopEnd),
        ) {
            ShowcasePill(stringResource(MR.strings.media_showcase_up_next), MaterialSymbols.RoundedFilled.PlayArrow)
        }
        Canvas(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(14.dp)) {
            val y = size.height / 2
            drawLine(Color.White.copy(alpha = 0.25f), Offset(0f, y), Offset(size.width, y), 4.dp.toPx())
            // Intro and ending notches on the bar, as the player draws them.
            drawLine(IosColors.Yellow, Offset(size.width * 0.08f, y), Offset(size.width * 0.42f, y), 4.dp.toPx())
            drawLine(IosColors.Yellow, Offset(size.width * 0.86f, y), Offset(size.width, y), 4.dp.toPx())
            drawLine(Color.White, Offset(0f, y), Offset(size.width * progress, y), 4.dp.toPx())
            drawCircle(Color.White, 7.dp.toPx(), Offset(size.width * progress, y))
        }
    }
}

@Composable
private fun ShowcasePill(text: String, icon: ImageVector) {
    Row(
        modifier = Modifier
            .clip(CircleShape)
            .background(Color.White.copy(alpha = 0.2f))
            .border(0.5.dp, Color.White.copy(alpha = 0.45f), CircleShape)
            .padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = Color.White, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(6.dp))
        Text(text, color = Color.White, style = MaterialTheme.typography.labelLarge)
    }
}

@Composable
private fun SourcesPage(active: Boolean) {
    var shown by remember { mutableIntStateOf(0) }
    LaunchedEffect(active) {
        shown = 0
        while (active && shown < 3) {
            delay(450)
            shown++
        }
    }
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Stage(listOf(Color(0xFF052E2B), Color(0xFF0E7C66), Color(0xFF34C759))) {
            Column(Modifier.fillMaxWidth(0.8f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                listOf("Anime source", "Another source", "Community source").forEachIndexed { index, name ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(Color.White.copy(alpha = 0.16f))
                            .padding(horizontal = 14.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(MediaMode.ANIME.icon, null, tint = Color.White, modifier = Modifier.size(20.dp))
                        Spacer(Modifier.width(10.dp))
                        Text(
                            name,
                            color = Color.White,
                            style = MaterialTheme.typography.titleSmall,
                            modifier = Modifier.weight(1f),
                        )
                        AnimatedVisibility(visible = shown > index, enter = scaleIn() + fadeIn()) {
                            Icon(MaterialSymbols.Rounded.Check, null, tint = Color.White)
                        }
                    }
                }
            }
        }
        PageText(MR.strings.media_showcase_sources_title, MR.strings.media_showcase_sources)
    }
}

@Composable
private fun ComingSoonPage(active: Boolean) {
    val items = listOf(
        Triple(MaterialSymbols.Rounded.Sync, IosColors.Blue, MR.strings.media_showcase_soon_tracking),
        Triple(MaterialSymbols.Rounded.Explore, IosColors.Purple, MR.strings.media_showcase_soon_discover),
        Triple(MaterialSymbols.Rounded.Hub, IosColors.Indigo, MR.strings.media_showcase_soon_stremio),
        Triple(MaterialSymbols.Rounded.ClosedCaption, IosColors.Orange, MR.strings.media_showcase_soon_subtitles),
    )
    var shown by remember { mutableIntStateOf(0) }
    LaunchedEffect(active) {
        shown = 0
        while (active && shown < items.size) {
            delay(300)
            shown++
        }
    }
    val soon = stringResource(MR.strings.media_showcase_coming_soon)
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Stage(listOf(Color(0xFF1E1B4B), Color(0xFF4338CA), Color(0xFF7C3AED))) {
            Column(Modifier.fillMaxWidth(0.84f), verticalArrangement = Arrangement.spacedBy(9.dp)) {
                items.forEachIndexed { index, (icon, color, title) ->
                    AnimatedVisibility(visible = shown > index, enter = slideInHorizontally { it / 2 } + fadeIn()) {
                        val label = stringResource(title)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(14.dp))
                                .background(Color.White.copy(alpha = 0.14f))
                                .padding(horizontal = 12.dp, vertical = 9.dp)
                                .semantics(mergeDescendants = true) { contentDescription = "$label, $soon" },
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Box(
                                Modifier.size(28.dp).clip(RoundedCornerShape(8.dp)).background(color),
                                contentAlignment = Alignment.Center,
                            ) { Icon(icon, null, tint = Color.White, modifier = Modifier.size(18.dp)) }
                            Spacer(Modifier.width(10.dp))
                            Text(
                                label,
                                color = Color.White,
                                style = MaterialTheme.typography.titleSmall,
                                modifier = Modifier.weight(1f),
                            )
                            Text(
                                soon,
                                color = Color.White,
                                style = MaterialTheme.typography.labelSmall,
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(Color.White.copy(alpha = 0.2f))
                                    .padding(horizontal = 7.dp, vertical = 2.dp),
                            )
                        }
                    }
                }
            }
        }
        PageText(MR.strings.media_showcase_soon_title, MR.strings.media_showcase_soon)
    }
}
