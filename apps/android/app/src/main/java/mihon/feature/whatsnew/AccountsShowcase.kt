package mihon.feature.whatsnew

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.icerock.moko.resources.StringResource
import kotlinx.coroutines.delay
import mihon.feature.friends.ui.rememberReducedMotion
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Check
import mihon.icons.materialsymbols.rounded.ChevronRight
import mihon.icons.materialsymbols.rounded.Favorite
import mihon.icons.materialsymbols.rounded.Group
import mihon.icons.materialsymbols.rounded.KeyboardArrowLeft
import mihon.icons.materialsymbols.rounded.Person
import mihon.icons.materialsymbols.rounded.Search
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.IosSwitch
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.IosColors

/** The versionCode that brings Yorin accounts to the What's new sheet (accounts shipped quietly in 64). */
const val ACCOUNTS_SHOWCASE_VERSION = 65

private const val PAGES = 4

/**
 * "Yorin account (beta)", as the desktop app shows it: sync across devices, signing in with the phone, friends, and
 * where the switch is. The last page's Set up runs [onSetUp]; [onFinish] runs after the last page (or Skip).
 */
@Composable
fun AccountsShowcase(
    onFinish: () -> Unit,
    finishLabel: StringResource = MR.strings.whats_new_done,
    onSetUp: () -> Unit,
) {
    val pager = rememberPagerState { PAGES }
    val haptic = LocalHapticFeedback.current
    LaunchedEffect(pager.currentPage) {
        if (pager.currentPage > 0) haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
    }
    Column(Modifier.padding(bottom = 16.dp)) {
        HorizontalPager(state = pager, modifier = Modifier.fillMaxWidth().height(ShowcaseHeight)) { page ->
            val active = pager.currentPage == page
            when (page) {
                0 -> SyncPage(active)
                1 -> ApprovePage(active)
                2 -> FriendsPage(active)
                else -> WherePage(active, onSetUp)
            }
        }
        ShowcaseFooter(pager, onFinish, finishLabel)
    }
}

/** Counts 0 until [count] every [stepMs] while [active], then starts over; stays at [still] with reduced motion. */
@Composable
private fun rememberTicker(active: Boolean, count: Int, stepMs: Long, still: Int): Int {
    val reduced = rememberReducedMotion()
    var tick by remember { mutableIntStateOf(if (reduced) still else 0) }
    LaunchedEffect(active, reduced) {
        if (reduced) {
            tick = still
            return@LaunchedEffect
        }
        tick = 0
        while (active) {
            delay(stepMs)
            tick = (tick + 1) % count
        }
    }
    return tick
}

/** A looping 0..1 phase, or [still] with reduced motion. */
@Composable
private fun rememberPhase(durationMs: Int, reverse: Boolean = false, still: Float = 0.5f): Float {
    if (rememberReducedMotion()) return still
    val transition = rememberInfiniteTransition(label = "phase")
    val value by transition.animateFloat(
        0f,
        1f,
        infiniteRepeatable(
            tween(durationMs, easing = if (reverse) FastOutSlowInEasing else LinearEasing),
            if (reverse) RepeatMode.Reverse else RepeatMode.Restart,
        ),
        label = "phase",
    )
    return value
}

// Page 1: the library on every device

private enum class Gadget { Phone, Tv, Computer }

@Composable
private fun SyncPage(active: Boolean) {
    val lit = rememberTicker(active, count = 3, stepMs = 900, still = -1)
    val flow = rememberPhase(1800, still = 0f)
    val progress = rememberPhase(3600, reverse = true, still = 0.62f)
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Stage(listOf(Color(0xFF0F1030), Color(0xFF2B2A7A), Color(0xFF0A84FF))) {
            Box(Modifier.fillMaxWidth(0.9f).height(170.dp).clearAndSetSemantics {}) {
                // The sync line: dashes that flow from device to device.
                Canvas(Modifier.fillMaxSize()) {
                    val y = size.height * 0.42f
                    val dash = 8.dp.toPx()
                    drawLine(
                        Color.White.copy(alpha = 0.45f),
                        Offset(size.width * 0.14f, y),
                        Offset(size.width * 0.86f, y),
                        strokeWidth = 2.dp.toPx(),
                        cap = StrokeCap.Round,
                        pathEffect = PathEffect.dashPathEffect(floatArrayOf(dash, dash), -flow * dash * 4),
                    )
                    listOf(0.14f to 0.5f, 0.5f to 0.86f).forEachIndexed { i, (from, to) ->
                        val t = (flow + i * 0.5f) % 1f
                        val x = size.width * (from + (to - from) * t)
                        drawCircle(IosColors.Yellow.copy(alpha = 0.25f), 9.dp.toPx(), Offset(x, y))
                        drawCircle(IosColors.Yellow, 4.dp.toPx(), Offset(x, y))
                    }
                }
                Row(
                    Modifier.fillMaxSize(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Gadget.entries.forEach { gadget ->
                        DeviceWithLabel(gadget, lit = lit == gadget.ordinal, progress = progress)
                    }
                }
            }
        }
        Text(
            stringResource(MR.strings.accounts_showcase_eyebrow).uppercase(),
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.primary,
            fontWeight = FontWeight.SemiBold,
            letterSpacing = 1.sp,
            modifier = Modifier.padding(top = 4.dp),
        )
        PageText(MR.strings.accounts_showcase_sync_title, MR.strings.accounts_showcase_sync)
    }
}

@Composable
private fun DeviceWithLabel(gadget: Gadget, lit: Boolean, progress: Float) {
    val reduced = rememberReducedMotion()
    val scale by animateFloatAsState(
        if (lit) 1.08f else 1f,
        if (reduced) snap() else spring(dampingRatio = 0.5f),
        label = "lit",
    )
    val glow by animateColorAsState(
        if (lit) Color.White else Color.White.copy(alpha = 0.7f),
        if (reduced) snap() else tween(300),
        label = "glow",
    )
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.height(92.dp).scale(scale), contentAlignment = Alignment.Center) {
            when (gadget) {
                Gadget.Phone -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    MiniScreen(42.dp, 76.dp, 10.dp, glow, progress, columns = 2)
                }
                Gadget.Tv -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    MiniScreen(96.dp, 58.dp, 6.dp, glow, progress, columns = 4)
                    Box(Modifier.width(4.dp).height(6.dp).background(glow))
                    Box(Modifier.width(30.dp).height(3.dp).clip(CircleShape).background(glow))
                }
                Gadget.Computer -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    MiniScreen(74.dp, 48.dp, 5.dp, glow, progress, columns = 3)
                    Box(
                        Modifier
                            .width(92.dp)
                            .height(6.dp)
                            .clip(RoundedCornerShape(bottomStart = 4.dp, bottomEnd = 4.dp))
                            .background(glow),
                    )
                }
            }
        }
        Spacer(Modifier.height(8.dp))
        Text(
            stringResource(
                when (gadget) {
                    Gadget.Phone -> MR.strings.accounts_showcase_phone
                    Gadget.Tv -> MR.strings.accounts_showcase_tv
                    Gadget.Computer -> MR.strings.accounts_showcase_computer
                },
            ),
            color = Color.White,
            style = MaterialTheme.typography.labelMedium,
        )
    }
}

/** A device's screen: a few covers and the same reading progress on every device. */
@Composable
private fun MiniScreen(width: Dp, height: Dp, corner: Dp, frame: Color, progress: Float, columns: Int) {
    Box(
        Modifier
            .size(width, height)
            .clip(RoundedCornerShape(corner))
            .background(Color(0xFF15163A))
            .border(2.dp, frame, RoundedCornerShape(corner))
            .padding(5.dp),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
            val tints = listOf(IosColors.Pink, IosColors.Indigo, IosColors.Orange, IosColors.Teal)
            repeat(columns) { i ->
                Box(
                    Modifier
                        .weight(1f)
                        .height(height * 0.42f)
                        .clip(RoundedCornerShape(2.dp))
                        .background(tints[i % tints.size].copy(alpha = 0.85f)),
                )
            }
        }
        Canvas(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(4.dp)) {
            val r = CornerRadius(size.height / 2)
            drawRoundRect(Color.White.copy(alpha = 0.25f), cornerRadius = r)
            drawRoundRect(IosColors.Yellow, size = Size(size.width * progress, size.height), cornerRadius = r)
        }
    }
}

// Page 2: QR sign-in with the pair code

/** A fixed QR-like pattern: three finder squares and scattered modules. */
private val QrModules: List<Pair<Int, Int>> = run {
    val n = 21
    fun finder(r: Int, c: Int) = (0 until 7).flatMap { y -> (0 until 7).map { x -> y to x } }
        .filter { (y, x) -> y == 0 || y == 6 || x == 0 || x == 6 || (y in 2..4 && x in 2..4) }
        .map { (y, x) -> r + y to c + x }
    val reserved = { r: Int, c: Int -> (r < 8 && c < 8) || (r < 8 && c >= n - 8) || (r >= n - 8 && c < 8) }
    var seed = 0x5EED1234L
    val random = (0 until n).flatMap { r -> (0 until n).map { c -> r to c } }.filter { (r, c) ->
        seed = (seed * 1103515245 + 12345) and 0x7FFFFFFF
        !reserved(r, c) && (seed shr 16) % 5 < 2
    }
    finder(0, 0) + finder(0, n - 7) + finder(n - 7, 0) + random
}

@Composable
private fun ApprovePage(active: Boolean) {
    val scan = rememberPhase(1600, reverse = true, still = 0.5f)
    // 0 nothing, 1..4 digits, 5 approved; then it starts again.
    val shown = rememberTicker(active, count = 7, stepMs = 520, still = 5)
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Stage(listOf(Color(0xFF07151F), Color(0xFF0E4D64), Color(0xFF30B0C7))) {
            Row(
                Modifier.clearAndSetSemantics {},
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(22.dp),
            ) {
                Box(
                    Modifier
                        .size(136.dp)
                        .clip(RoundedCornerShape(18.dp))
                        .background(Color.White)
                        .padding(12.dp),
                ) {
                    Canvas(Modifier.fillMaxSize()) {
                        val cell = size.width / 21f
                        QrModules.forEach { (r, c) ->
                            drawRect(
                                Color(0xFF111111),
                                topLeft = Offset(c * cell, r * cell),
                                size = Size(cell + 0.5f, cell + 0.5f),
                            )
                        }
                        val y = size.height * scan
                        drawRect(
                            Brush.verticalGradient(
                                listOf(Color.Transparent, IosColors.Green.copy(alpha = 0.35f)),
                                startY = y - 28.dp.toPx(),
                                endY = y,
                            ),
                            topLeft = Offset(0f, y - 28.dp.toPx()),
                            size = Size(size.width, 28.dp.toPx()),
                        )
                        drawLine(IosColors.Green, Offset(0f, y), Offset(size.width, y), 3.dp.toPx(), StrokeCap.Round)
                    }
                }
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(
                        stringResource(MR.strings.accounts_showcase_same_code),
                        color = Color.White.copy(alpha = 0.8f),
                        style = MaterialTheme.typography.labelMedium,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.width(120.dp),
                    )
                    Spacer(Modifier.height(10.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        "4143".forEachIndexed { i, digit ->
                            Box(
                                Modifier
                                    .size(26.dp, 36.dp)
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(Color.White.copy(alpha = 0.16f)),
                                contentAlignment = Alignment.Center,
                            ) {
                                Appear(
                                    visible = shown > i,
                                    enter = scaleIn(spring(dampingRatio = 0.45f)) + fadeIn(),
                                    exit = fadeOut(),
                                ) {
                                    Text(
                                        digit.toString(),
                                        color = Color.White,
                                        fontSize = 22.sp,
                                        fontWeight = FontWeight.Bold,
                                    )
                                }
                            }
                        }
                    }
                    Spacer(Modifier.height(14.dp))
                    Box(Modifier.size(40.dp), contentAlignment = Alignment.Center) {
                        Appear(
                            visible = shown >= 5,
                            enter = scaleIn(spring(dampingRatio = 0.4f)) + fadeIn(),
                            exit = fadeOut(),
                        ) {
                            Box(
                                Modifier.size(40.dp).clip(CircleShape).background(IosColors.Green),
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(MaterialSymbols.Rounded.Check, null, tint = Color.White)
                            }
                        }
                    }
                }
            }
        }
        PageText(MR.strings.accounts_showcase_approve_title, MR.strings.accounts_showcase_approve)
    }
}

// Page 3: friends

@Composable
private fun FriendsPage(active: Boolean) {
    val bob = rememberPhase(2400, reverse = true, still = 0.5f)
    val tick = rememberTicker(active, count = 6, stepMs = 600, still = 2)
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Stage(listOf(Color(0xFF240C35), Color(0xFF7A2A6B), Color(0xFFFF7AA8))) {
            Column(
                Modifier.clearAndSetSemantics {},
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Row {
                    listOf(
                        Color(0xFFFF7AA8) to "M",
                        Color(0xFF8B8CF0) to "K",
                        Color(0xFFFFC27A) to "A",
                    ).forEachIndexed { i, (color, letter) ->
                        val lift = (bob - 0.5f) * if (i % 2 == 0) 8f else -8f
                        Box(
                            Modifier
                                .offset(x = (-12 * i).dp, y = lift.dp)
                                .size(58.dp)
                                .clip(CircleShape)
                                .background(Color.White)
                                .padding(3.dp)
                                .clip(CircleShape)
                                .background(color),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(letter, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                        }
                    }
                }
                Spacer(Modifier.height(20.dp))
                Box(Modifier.height(84.dp), contentAlignment = Alignment.Center) {
                    Appear(
                        visible = tick >= 1,
                        enter = slideInVertically(spring(dampingRatio = 0.6f)) { it / 2 } +
                            fadeIn() + scaleIn(initialScale = 0.9f),
                        exit = fadeOut(),
                    ) {
                        RecommendationCard()
                    }
                }
            }
        }
        PageText(MR.strings.accounts_showcase_friends_title, MR.strings.accounts_showcase_friends)
    }
}

@Composable
private fun RecommendationCard() {
    Row(
        Modifier
            .width(270.dp)
            .clip(RoundedCornerShape(18.dp))
            .background(Color.White.copy(alpha = 0.18f))
            .border(0.5.dp, Color.White.copy(alpha = 0.4f), RoundedCornerShape(18.dp))
            .padding(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(42.dp, 60.dp)
                .clip(RoundedCornerShape(8.dp))
                .background(Brush.verticalGradient(listOf(Color(0xFF7FD1FF), Color(0xFF3A4BA8), Color(0xFF1A1440)))),
        )
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(
                stringResource(MR.strings.accounts_showcase_recommends),
                color = Color.White,
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.Bold,
            )
            Text(
                stringResource(MR.strings.accounts_showcase_note),
                color = Color.White.copy(alpha = 0.85f),
                style = MaterialTheme.typography.bodySmall,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Spacer(Modifier.width(8.dp))
        Icon(MaterialSymbols.Rounded.Favorite, null, tint = Color.White, modifier = Modifier.size(18.dp))
    }
}

// Page 4: where the switch is

@Composable
private fun WherePage(active: Boolean, onSetUp: () -> Unit) {
    // 0-2 the Settings tab with the row pulsing, 3 the account page, 4 switch on, 5-7 sign-in buttons.
    val step = rememberTicker(active, count = 9, stepMs = 700, still = 0)
    val pulse = rememberPhase(1100, reverse = true, still = 1f)
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Stage(listOf(Color(0xFF111226), Color(0xFF2C2C54), Color(0xFF5856D6))) {
            Box(
                Modifier
                    .size(178.dp, 256.dp)
                    .offset(y = 20.dp)
                    .clip(RoundedCornerShape(26.dp))
                    .background(Color.Black)
                    .padding(5.dp)
                    .clip(RoundedCornerShape(22.dp))
                    .background(MaterialTheme.colorScheme.background)
                    .clearAndSetSemantics {},
            ) {
                AnimatedContent(
                    targetState = step >= 3,
                    transitionSpec = {
                        if (targetState) {
                            slideInHorizontally { it } togetherWith slideOutHorizontally { -it / 3 } + fadeOut()
                        } else {
                            fadeIn(tween(300)) togetherWith fadeOut(tween(300))
                        }
                    },
                    label = "where",
                ) { onAccount ->
                    if (onAccount) {
                        MockAccountPage(switchOn = step >= 4, buttons = step >= 5)
                    } else {
                        MockSettingsTab(pulse = pulse, tapped = step == 2)
                    }
                }
            }
        }
        PageText(MR.strings.accounts_showcase_where_title, MR.strings.accounts_showcase_where)
        FilledTonalButton(onClick = onSetUp, modifier = Modifier.padding(top = 14.dp)) {
            Icon(MaterialSymbols.Rounded.Person, null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(stringResource(MR.strings.accounts_showcase_set_up))
        }
    }
}

@Composable
private fun MockSettingsTab(pulse: Float, tapped: Boolean) {
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxSize().padding(horizontal = 10.dp, vertical = 12.dp)) {
        Text(
            stringResource(MR.strings.label_settings),
            fontSize = 17.sp,
            fontWeight = FontWeight.Bold,
            color = colors.onBackground,
        )
        Spacer(Modifier.height(6.dp))
        Row(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(8.dp))
                .background(colors.onBackground.copy(alpha = 0.07f))
                .padding(horizontal = 6.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(
                MaterialSymbols.Rounded.Search,
                null,
                tint = colors.onSurfaceVariant,
                modifier = Modifier.size(11.dp),
            )
        }
        Spacer(Modifier.height(10.dp))
        // The Yorin account row, ringed and pulsing.
        val ring = colors.primary.copy(alpha = 0.35f + 0.65f * pulse)
        Box {
            Row(
                Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(if (tapped) colors.primary.copy(alpha = 0.16f) else colors.surfaceContainerHigh)
                    .border(2.dp, ring, RoundedCornerShape(10.dp))
                    .padding(horizontal = 7.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                MockIcon(IosColors.Blue, MaterialSymbols.Rounded.Person)
                Spacer(Modifier.width(6.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        stringResource(MR.strings.account_title),
                        fontSize = 10.sp,
                        lineHeight = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.onSurface,
                    )
                    Text(
                        stringResource(MR.strings.account_row_signed_out),
                        fontSize = 7.sp,
                        lineHeight = 9.sp,
                        color = colors.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Icon(
                    MaterialSymbols.Rounded.ChevronRight,
                    null,
                    tint = colors.onSurfaceVariant,
                    modifier = Modifier.size(12.dp),
                )
            }
            if (tapped) {
                Box(
                    Modifier
                        .align(Alignment.Center)
                        .size(26.dp)
                        .clip(CircleShape)
                        .background(colors.onBackground.copy(alpha = 0.25f)),
                )
            }
        }
        Spacer(Modifier.height(10.dp))
        Column(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(10.dp))
                .background(colors.surfaceContainerHigh)
                .padding(7.dp),
            verticalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            listOf(IosColors.DarkGray, IosColors.Gray, IosColors.Red, IosColors.Blue, IosColors.Teal)
                .forEachIndexed { i, color ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(14.dp).clip(RoundedCornerShape(4.dp)).background(color))
                        Spacer(Modifier.width(6.dp))
                        Box(
                            Modifier
                                .fillMaxWidth(0.4f + (i % 3) * 0.15f)
                                .height(6.dp)
                                .clip(CircleShape)
                                .background(colors.onSurface.copy(alpha = 0.14f)),
                        )
                    }
                }
        }
    }
}

@Composable
private fun MockAccountPage(switchOn: Boolean, buttons: Boolean) {
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxSize().padding(horizontal = 10.dp, vertical = 12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(
                MaterialSymbols.Rounded.KeyboardArrowLeft,
                null,
                tint = colors.primary,
                modifier = Modifier.size(14.dp),
            )
            Text(
                stringResource(MR.strings.account_title),
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.onBackground,
            )
        }
        Spacer(Modifier.height(12.dp))
        Row(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(10.dp))
                .background(colors.surfaceContainerHigh)
                .padding(start = 8.dp, end = 2.dp, top = 2.dp, bottom = 2.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                stringResource(MR.strings.account_beta),
                fontSize = 9.sp,
                lineHeight = 11.sp,
                color = colors.onSurface,
                modifier = Modifier.weight(1f),
            )
            IosSwitch(checked = switchOn, onCheckedChange = null, modifier = Modifier.scale(0.6f))
        }
        Spacer(Modifier.height(12.dp))
        AnimatedVisibility(
            visible = buttons,
            enter = expandVertically() + fadeIn() + slideInVertically { it / 2 },
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                MockSignInButton(
                    stringResource(MR.strings.account_sign_in_google),
                    MaterialSymbols.Rounded.Person,
                    IosColors.Blue,
                )
                MockSignInButton(
                    stringResource(MR.strings.account_sign_in_discord),
                    MaterialSymbols.Rounded.Group,
                    Color(0xFF5865F2),
                )
            }
        }
    }
}

@Composable
private fun MockSignInButton(text: String, icon: androidx.compose.ui.graphics.vector.ImageVector, color: Color) {
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(MaterialTheme.colorScheme.surfaceContainerHigh)
            .padding(horizontal = 7.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        MockIcon(color, icon)
        Spacer(Modifier.width(6.dp))
        Text(
            text,
            fontSize = 9.sp,
            lineHeight = 11.sp,
            color = MaterialTheme.colorScheme.onSurface,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun MockIcon(color: Color, icon: androidx.compose.ui.graphics.vector.ImageVector) {
    Box(
        Modifier.size(18.dp).clip(RoundedCornerShape(5.dp)).background(color),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, null, tint = Color.White, modifier = Modifier.size(12.dp))
    }
}

/** [AnimatedVisibility] without a Row or Column scope, for boxes nested in one. */
@Composable
private fun Appear(
    visible: Boolean,
    enter: androidx.compose.animation.EnterTransition,
    exit: androidx.compose.animation.ExitTransition,
    content: @Composable androidx.compose.animation.AnimatedVisibilityScope.() -> Unit,
) {
    AnimatedVisibility(visible = visible, enter = enter, exit = exit, content = content)
}
