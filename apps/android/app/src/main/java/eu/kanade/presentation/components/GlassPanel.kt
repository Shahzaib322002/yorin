package eu.kanade.presentation.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import eu.kanade.tachiyomi.util.view.TvLocals
import tachiyomi.presentation.core.util.LocalIsTv

/**
 * The iOS chrome look shared by the reader and the player: floating dark glass panels over content, dark in either
 * app theme.
 */
object Glass {
    /** Panel fill. */
    val Background = Color(0xFF1C1C1E).copy(alpha = 0.9f)

    /** Surfaces drawn on a panel (menus, sliders, chips). */
    val Surface = Color(0xFF2C2C2E)

    /** Hairline border around a panel. */
    val Border = Color.White.copy(alpha = 0.12f)

    /** Secondary text and icons on glass. */
    val Secondary = Color.White.copy(alpha = 0.7f)

    val PanelRadius = 24.dp
    val PanelShadow = 12.dp
}

/** A glass panel: shadow, clip, fill and hairline border in one modifier. */
fun Modifier.glassPanel(
    shape: Shape = RoundedCornerShape(Glass.PanelRadius),
    shadow: Dp = Glass.PanelShadow,
    background: Color = Glass.Background,
): Modifier = this
    .shadow(shadow, shape)
    .clip(shape)
    .background(background)
    .border(0.5.dp, Glass.Border, shape)

/** Dark glass colours for chrome content, whatever the app theme. */
@Composable
fun GlassTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = MaterialTheme.colorScheme.copy(
            surface = Glass.Surface,
            surfaceTint = Color.Transparent,
            surfaceContainer = Glass.Surface,
            onSurface = Color.White,
            onSurfaceVariant = Glass.Secondary,
            onBackground = Color.White,
        ),
    ) {
        CompositionLocalProvider(LocalContentColor provides Color.White) {
            TvLocals(LocalIsTv.current, content)
        }
    }
}

/** A [glassPanel] box in [GlassTheme]. */
@Composable
fun GlassPanel(
    modifier: Modifier = Modifier,
    shape: Shape = RoundedCornerShape(Glass.PanelRadius),
    content: @Composable () -> Unit,
) {
    GlassTheme {
        Box(modifier = modifier.glassPanel(shape)) { content() }
    }
}
