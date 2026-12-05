// Adapted from https://github.com/aniyomiorg/aniyomi
// Copyright The Aniyomi Open Source Project, Apache-2.0
package mihon.feature.media.aniyomi

import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalContext
import eu.kanade.presentation.util.Screen
import eu.kanade.tachiyomi.animesource.ConfigurableAnimeSource
import eu.kanade.tachiyomi.animesource.sourcePreferences
import eu.kanade.tachiyomi.ui.browse.extension.details.PreferenceSource
import eu.kanade.tachiyomi.ui.browse.extension.details.SourcePreferencesContent
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import mihon.app.di.appGraph

/** A [ConfigurableAnimeSource]'s own settings, drawn like a manga extension's. */
class AniyomiSourcePreferencesScreen(private val sourceId: Long) : Screen() {

    @Composable
    override fun Content() {
        val context = LocalContext.current
        SourcePreferencesContent {
            val manager = context.appGraph.aniyomiExtensionManager
            manager.awaitLoaded()
            val source = manager.source(sourceId)?.source
            val configurable = source as? ConfigurableAnimeSource
            // Reading a value loads the file, which shouldn't happen on the main thread
            val preferences = configurable?.let { withContext(Dispatchers.IO) { it.sourcePreferences().apply { all } } }
            PreferenceSource(source?.toString().orEmpty(), preferences) { configurable?.setupPreferenceScreen(it) }
        }
    }
}
