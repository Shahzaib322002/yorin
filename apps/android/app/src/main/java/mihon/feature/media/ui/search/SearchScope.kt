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

    /** The section [scope] belongs to; none for Everything. */
    fun mode(scope: SearchScope): MediaMode? = when (scope) {
        SearchScope.ALL -> null
        SearchScope.MANGA -> MediaMode.MANGA
        SearchScope.ANIME -> MediaMode.ANIME
        SearchScope.MOVIES_TV -> MediaMode.MOVIES_TV
    }

    fun includesManga(scope: SearchScope) = scope == SearchScope.ALL || scope == SearchScope.MANGA

    fun includesAnime(scope: SearchScope) = scope == SearchScope.ALL || scope == SearchScope.ANIME

    /**
     * The type sections a search in [scope] shows (In your library filtered to the same types), without those of
     * the modes whose names are [hidden].
     */
    fun sections(scope: SearchScope, hidden: Set<String> = emptySet()): Set<SearchSection> {
        val all = when (scope) {
            SearchScope.ALL -> SearchSection.entries.toSet()
            SearchScope.ANIME -> setOf(SearchSection.ANIME)
            SearchScope.MOVIES_TV -> setOf(SearchSection.MOVIES, SearchSection.TV)
            SearchScope.MANGA -> setOf(SearchSection.MANGA)
        }
        return all.filter { it.mode?.name !in hidden }.toSet()
    }

    /**
     * The scope Search opens on, like the desktop app: the section you're in ([from]), or, opened from somewhere
     * without one (TV Home, Library, Settings), the scope [last] used in search. Everything when that one is hidden.
     */
    fun initial(from: MediaMode?, last: SearchScope?, hidden: Set<String> = emptySet()): SearchScope {
        val scope = from?.let(::default) ?: last ?: SearchScope.ALL
        return scope.takeIf { it in available(hidden) } ?: SearchScope.ALL
    }

    /** The scopes to offer: Everything, then each mode that isn't [hidden]. */
    fun available(hidden: Set<String>): List<SearchScope> = SearchScope.entries.filter { scope ->
        scope == SearchScope.ALL || sections(scope, hidden).isNotEmpty()
    }

    /** The popular rows shown before typing in [scope]: Popular movies, Popular TV shows, Popular anime. */
    fun popular(scope: SearchScope, hidden: Set<String> = emptySet()): List<SearchSection> =
        listOf(SearchSection.MOVIES, SearchSection.TV, SearchSection.ANIME).filter { it in sections(scope, hidden) }

    private val SearchSection.mode: MediaMode?
        get() = when (this) {
            SearchSection.LIBRARY -> null
            SearchSection.MOVIES, SearchSection.TV -> MediaMode.MOVIES_TV
            SearchSection.ANIME -> MediaMode.ANIME
            SearchSection.MANGA -> MediaMode.MANGA
        }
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
 * The Search tab while media may be on: scope chips Everything · Manga · Anime · Movies & TV over the manga or media
 * search, opening on [mode]'s scope. While the feature is off it is the manga search alone.
 */
@Composable
fun ScopedSearch(mode: MediaMode, manga: @Composable () -> Unit) {
    val enabled by LocalContext.current.appGraph.mediaPreferences.enabled.collectAsState()
    if (!enabled) {
        manga()
        return
    }
    val prefs = LocalContext.current.appGraph.mediaPreferences
    val scope = rememberSaveable { mutableStateOf(SearchScopes.initial(mode, null, prefs.hiddenModes.get())) }
    val query = rememberSaveable { mutableStateOf("") }
    val state = remember { SearchScopeState(scope, query) }
    // The scope last searched in: Search opened from a place without a section (TV Home) starts there.
    LaunchedEffect(state.scope) { prefs.searchScope.set(state.scope) }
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
    val hidden by LocalContext.current.appGraph.mediaPreferences.hiddenModes.collectAsState()
    Row(
        modifier = modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState())
            .padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        // Everything first, then the sections that are on.
        SearchScopes.available(hidden).forEach { scope ->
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
fun SearchScope.label(): String = stringResource(
    when (this) {
        SearchScope.ALL -> MR.strings.search_scope_everything
        SearchScope.MANGA -> MR.strings.media_mode_manga
        SearchScope.ANIME -> MR.strings.media_mode_anime
        SearchScope.MOVIES_TV -> MR.strings.media_mode_movies_tv
    },
)
