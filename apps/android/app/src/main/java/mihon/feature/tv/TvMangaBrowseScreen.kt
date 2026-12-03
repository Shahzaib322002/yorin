package mihon.feature.tv

import androidx.compose.runtime.Composable
import eu.kanade.presentation.util.Screen
import eu.kanade.tachiyomi.ui.browse.BrowseTab

/** The phone's manga Browse on TV: sources to browse, extensions to install, migration. */
class TvMangaBrowseScreen : Screen() {
    @Composable
    override fun Content() {
        BrowseTab.TraditionalMangaContent()
    }
}
