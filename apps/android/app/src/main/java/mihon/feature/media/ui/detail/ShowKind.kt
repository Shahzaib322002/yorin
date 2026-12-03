package mihon.feature.media.ui.detail

import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import dev.icerock.moko.resources.StringResource
import eu.kanade.tachiyomi.util.view.TvLocals
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.theme.IosColors
import tachiyomi.presentation.core.util.LocalIsTv

/**
 * Which part of the app a show page belongs to. Every kind shares the manga page's skeleton; the accent, the hero and
 * a few details tell them apart (see docs/media-detail-v2.md).
 */
enum class ShowKind(val accent: Color, val onAccent: Color, val label: StringResource) {
    /** The anime mode's pink; banner art forward. */
    ANIME(IosColors.Pink, Color.White, MR.strings.media_kind_anime),

    /** The Movies & TV mode's purple; backdrop forward, seasons and episodes. */
    TV(IosColors.Purple, Color.White, MR.strings.media_kind_tv),

    /** Warm gold on a wide, letterboxed backdrop; one big Play, no episode list. */
    MOVIE(Color(0xFFE5B045), Color(0xFF1F1606), MR.strings.media_kind_movie),
}

/** The page, its menus and sheets in [kind]'s accent: anything drawn in the theme's primary takes it. */
@Composable
fun ShowKindTheme(kind: ShowKind, content: @Composable () -> Unit) {
    val colors = MaterialTheme.colorScheme
    MaterialTheme(
        colorScheme = colors.copy(
            primary = kind.accent,
            onPrimary = kind.onAccent,
            primaryContainer = kind.accent.copy(alpha = 0.18f),
            onPrimaryContainer = colors.onSurface,
        ),
    ) {
        TvLocals(LocalIsTv.current, content)
    }
}
