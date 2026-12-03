package mihon.feature.media.ui.search

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.unit.dp
import eu.kanade.presentation.browse.components.iosChipColors
import kotlinx.coroutines.flow.filterNotNull
import mihon.app.di.appGraph
import mihon.feature.browse.modern.BrowseSearchHandoff
import mihon.feature.media.ui.MediaMode
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.collectAsState

/** What the Search tab searches. */
enum class SearchScope { ALL, MANGA, ANIME, MOVIES_TV }

object SearchScopes {

    /** The scope the tab opens with: the current mode's. */
    fun default(mode: MediaMode): SearchScope = when (mode) {
        MediaMode.MANGA -> SearchScope.MANGA
        MediaMode.ANIME -> SearchScope.ANIME
        MediaMode.MOVIES_TV -> SearchScope.MOVIES_TV
    }

    fun includesManga(scope: SearchScope) = scope == SearchScope.ALL || scope == SearchScope.MANGA

    fun includesAnime(scope: SearchScope) = scope == SearchScope.ALL || scope == SearchScope.ANIME
}

/** The tab's scope and query, shared by the manga and media search screens so switching keeps the query. */
class SearchScopeState(scope: MutableState<SearchScope>, query: MutableState<String>) {
    var scope by scope
    var query by query

    /** Bumped when a search arrives from elsewhere (Modern Browse), so the screen runs it. */
    var submitted by mutableIntStateOf(0)
}

/** Set inside the Search tab while media is on; the manga search reads it for its chips. */
val LocalSearchScope = staticCompositionLocalOf<SearchScopeState?> { null }

/**
 * The Search tab while media may be on: scope chips All · Manga · Anime · Movies & TV over the manga or media search,
 * opening on [mode]'s scope. While the feature is off it is the manga search alone.
 */
@Composable
fun ScopedSearch(mode: MediaMode, manga: @Composable () -> Unit) {
    val enabled by LocalContext.current.appGraph.mediaPreferences.enabled.collectAsState()
    if (!enabled) {
        manga()
        return
    }
    val scope = rememberSaveable { mutableStateOf(SearchScopes.default(mode)) }
    val query = rememberSaveable { mutableStateOf("") }
    val state = remember { SearchScopeState(scope, query) }
    LaunchedEffect(state) {
        BrowseSearchHandoff.pending.filterNotNull().collect { (from, text) ->
            BrowseSearchHandoff.consume()
            state.scope = SearchScopes.default(from)
            state.query = text
            state.submitted++
        }
    }
    CompositionLocalProvider(LocalSearchScope provides state) {
        if (state.scope == SearchScope.MANGA) manga() else MediaSearchScreen(state)
    }
}

@Composable
fun SearchScopeChips(state: SearchScopeState, modifier: Modifier = Modifier) {
    val haptic = LocalHapticFeedback.current
    Row(
        modifier = modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState())
            .padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        SearchScope.entries.forEach { scope ->
            FilterChip(
                selected = state.scope == scope,
                onClick = {
                    if (state.scope != scope) haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
                    state.scope = scope
                },
                label = { Text(scope.label()) },
                shape = CircleShape,
                border = null,
                colors = iosChipColors(),
            )
        }
    }
}

@Composable
private fun SearchScope.label(): String = stringResource(
    when (this) {
        SearchScope.ALL -> MR.strings.all
        SearchScope.MANGA -> MR.strings.media_mode_manga
        SearchScope.ANIME -> MR.strings.media_mode_anime
        SearchScope.MOVIES_TV -> MR.strings.media_mode_movies_tv
    },
)
