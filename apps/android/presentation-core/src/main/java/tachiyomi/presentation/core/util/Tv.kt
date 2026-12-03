package tachiyomi.presentation.core.util

import android.app.UiModeManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.IndicationNodeFactory
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.interaction.FocusInteraction
import androidx.compose.foundation.interaction.InteractionSource
import androidx.compose.foundation.interaction.PressInteraction
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.node.DelegatableNode
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.node.invalidateDraw
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** True when the app runs on a TV (leanback, driven by a remote). */
val LocalIsTv = staticCompositionLocalOf { false }

fun Context.isTelevision(): Boolean {
    val uiMode = getSystemService(UiModeManager::class.java)?.currentModeType
    return uiMode == Configuration.UI_MODE_TYPE_TELEVISION ||
        packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
}

/** On TV, moves D-pad focus to the element this is applied to (before its `clickable`) once [enabled]. */
@Composable
fun tvInitialFocus(enabled: Boolean = true): Modifier {
    if (!LocalIsTv.current) return Modifier
    val requester = remember { FocusRequester() }
    LaunchedEffect(enabled) {
        if (enabled) requester.requestFocus()
    }
    return Modifier.focusRequester(requester)
}

/**
 * On TV, moves D-pad focus into this container's first focusable child as soon as it has one: for dialogs and
 * sheets, whose new window otherwise opens with nothing focused, so the remote does nothing. Retries while the
 * content is still loading.
 */
@Composable
fun Modifier.tvFocusOnEnter(): Modifier {
    if (!LocalIsTv.current) return this
    val requester = remember { FocusRequester() }
    var focused by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        repeat(20) {
            withFrameNanos {}
            if (focused) return@LaunchedEffect
            runCatching { requester.requestFocus() }
            delay(100)
        }
    }
    return this
        .onFocusChanged { focused = it.hasFocus }
        .focusRequester(requester)
        .focusGroup()
}

/**
 * The app-wide indication on TV: while an element that uses `LocalIndication` holds D-pad focus, a list row gets a
 * filled accent highlight and a card or button grows slightly inside an accent ring, so the remote's position shows
 * without per-screen code.
 */
data class TvFocusIndication(
    val accent: Color,
    /** Fills every focused element, buttons included, and never draws the ring (the player, over video). */
    val fillOnly: Boolean = false,
) : IndicationNodeFactory {
    override fun create(interactionSource: InteractionSource): DelegatableNode =
        TvFocusNode(interactionSource, accent, fillOnly)
}

private class TvFocusNode(
    private val interactionSource: InteractionSource,
    private val accent: Color,
    private val fillOnly: Boolean,
) : Modifier.Node(), DrawModifierNode {

    private val focus = Animatable(0f)
    private var pressed = false

    override fun onAttach() {
        coroutineScope.launch {
            var focused = 0
            var presses = 0
            interactionSource.interactions.collect { interaction ->
                when (interaction) {
                    is FocusInteraction.Focus -> focused++
                    is FocusInteraction.Unfocus -> focused--
                    is PressInteraction.Press -> presses++
                    is PressInteraction.Release, is PressInteraction.Cancel -> presses--
                }
                pressed = presses > 0
                invalidateDraw()
                launch { focus.animateTo(if (focused > 0) 1f else 0f, tween(120)) }
            }
        }
    }

    override fun ContentDrawScope.draw() {
        val progress = focus.value
        if (progress == 0f) {
            drawContent()
            if (pressed) drawRect(accent.copy(alpha = 0.12f))
            return
        }
        val radius = CornerRadius(12.dp.toPx())
        if (fillOnly || size.width > size.height * ROW_RATIO) {
            // A list row (settings, sources, tracking): a filled highlight, as Android TV's own settings, with no
            // ring for the list to clip. Behind the row, plus a light veil over it for rows that paint their own
            // background.
            drawRoundRect(
                Color.White.copy(alpha = 0.10f * progress),
                cornerRadius = radius,
            )
            drawRoundRect(
                accent.copy(alpha = (if (pressed) 0.42f else 0.30f) * progress),
                cornerRadius = radius,
            )
            drawContent()
            drawRoundRect(Color.White.copy(alpha = 0.06f * progress), cornerRadius = radius)
            return
        }
        // A fixed few dp of growth: 5 % on a cover, less on a wide card.
        val grow = (12.dp.toPx() / maxOf(size.width, size.height)).coerceAtMost(0.05f)
        scale(1f + grow * progress) {
            this@draw.drawContent()
            val stroke = 3.dp.toPx()
            drawRoundRect(accent.copy(alpha = (if (pressed) 0.2f else 0.1f) * progress), cornerRadius = radius)
            // Inside the bounds: most cards clip to their shape before `clickable`. The white hairline keeps the
            // ring visible on accent-filled buttons.
            drawRoundRect(
                color = accent.copy(alpha = progress),
                topLeft = Offset(stroke / 2, stroke / 2),
                size = Size(size.width - stroke, size.height - stroke),
                cornerRadius = radius,
                style = Stroke(stroke),
            )
            val hairline = 1.dp.toPx()
            drawRoundRect(
                color = Color.White.copy(alpha = 0.8f * progress),
                topLeft = Offset(stroke + hairline / 2, stroke + hairline / 2),
                size = Size(size.width - 2 * stroke - hairline, size.height - 2 * stroke - hairline),
                cornerRadius = radius,
                style = Stroke(hairline),
            )
        }
    }

    private companion object {
        /** Wider than this many heights is a list row (filled highlight); anything squarer is a card (ring). */
        const val ROW_RATIO = 3.2f
    }
}
