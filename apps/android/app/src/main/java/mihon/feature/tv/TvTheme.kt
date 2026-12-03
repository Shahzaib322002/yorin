package mihon.feature.tv

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.LocalContentColor
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Typography
import androidx.tv.material3.darkColorScheme
import mihon.feature.media.ui.detail.ShowKind
import androidx.compose.material3.MaterialTheme as M3Theme

/** Sizes of the 10-foot UI, in dp of a 1080p TV (960 × 540 dp). */
object TvDimens {
    /** The overscan-safe margins. */
    val SafeHorizontal = 48.dp
    val SafeVertical = 27.dp
    val PosterWidth = 150.dp
    val StillWidth = 256.dp
    val EpisodeWidth = 232.dp
    val CardGap = 20.dp
    val HeroHeight = 318.dp
}

/** Moves focus to the TV shell's side menu, for pages whose own controls swallow Left (the hero carousel). */
val LocalTvToMenu = compositionLocalOf<(() -> Unit)?> { null }

/** Where content starts: the overscan margin, or just right of the side menu inside the TV shell. */
val LocalTvContentStart = compositionLocalOf<Dp> { TvDimens.SafeHorizontal }

/** Compose for TV's dark theme in the app's accent, always dark. */
@Composable
fun TvTheme(content: @Composable () -> Unit) {
    val accent = M3Theme.colorScheme.primary
    val onAccent = M3Theme.colorScheme.onPrimary
    val colors = remember(accent, onAccent) {
        darkColorScheme(
            primary = accent,
            onPrimary = onAccent,
            secondary = accent,
            background = TvBackground,
            onBackground = Color(0xFFF2F2F5),
            surface = Color(0xFF17171D),
            onSurface = Color(0xFFF2F2F5),
            surfaceVariant = Color(0xFF2A2A33),
            onSurfaceVariant = Color(0xFFB9B9C6),
            inverseSurface = Color(0xFFF2F2F5),
            inverseOnSurface = Color(0xFF121216),
            border = Color(0xFF55555F),
            scrim = Color.Black,
        )
    }
    MaterialTheme(colorScheme = colors, typography = tvTypography()) {
        CompositionLocalProvider(LocalContentColor provides colors.onSurface, content = content)
    }
}

val TvBackground = Color(0xFF0C0C10)

/**
 * The phone app's iOS-style type (weights, tight tracking) at 10-foot sizes: nothing under 14 sp, body at 16 sp.
 */
@Composable
private fun tvTypography(): Typography {
    val app = M3Theme.typography
    return remember(app) {
        fun TextStyle.at(size: Int, line: Int) = copy(fontSize = size.sp, lineHeight = line.sp)
        Typography(
            displayLarge = app.displayLarge.at(52, 58),
            displayMedium = app.displayMedium.at(44, 50),
            displaySmall = app.displaySmall.at(40, 46).copy(fontWeight = FontWeight.Bold, letterSpacing = (-0.6).sp),
            headlineLarge = app.headlineLarge.at(34, 40),
            headlineMedium = app.headlineMedium.at(30, 36),
            headlineSmall = app.headlineSmall.at(26, 32),
            titleLarge = app.titleLarge.at(22, 28),
            titleMedium = app.titleMedium.at(19, 24),
            titleSmall = app.titleSmall.at(16, 21),
            bodyLarge = app.bodyLarge.at(18, 26),
            bodyMedium = app.bodyMedium.at(16, 22),
            bodySmall = app.bodySmall.at(14, 19),
            labelLarge = app.labelLarge.at(16, 21),
            labelMedium = app.labelMedium.at(14, 18),
            labelSmall = app.labelSmall.at(13, 17),
        )
    }
}

/** The per-mode accents of the phone and desktop apps. */
object TvAccents {
    val Anime = ShowKind.ANIME.accent
    val Shows = ShowKind.TV.accent
    val Movies = ShowKind.MOVIE.accent
}

/** The tracked caps line above a hero title ("Continue watching"). */
val TvEyebrow = TextStyle(fontSize = 14.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.6.sp)
