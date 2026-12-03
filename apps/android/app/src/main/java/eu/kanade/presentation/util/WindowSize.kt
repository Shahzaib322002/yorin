package eu.kanade.presentation.util

import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.platform.LocalConfiguration
import eu.kanade.tachiyomi.util.system.isTabletUi
import tachiyomi.presentation.core.util.LocalIsTv

/** Tablet layouts (navigation rail, two panes) also on TV, whose 960×540 dp screen reads as a phone in landscape. */
@Composable
@ReadOnlyComposable
fun isTabletUi(): Boolean {
    return LocalConfiguration.current.isTabletUi() || LocalIsTv.current
}
