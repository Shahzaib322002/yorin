package mihon.feature.browse.modern

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cafe.adriel.voyager.navigator.tab.LocalTabNavigator
import eu.kanade.presentation.components.AppBar
import eu.kanade.tachiyomi.ui.search.SearchTab
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import mihon.app.di.appGraph
import mihon.feature.media.ui.MediaMode
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.IosSearchField
import tachiyomi.presentation.core.components.RadioItem
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.IosColors

/** Anime pink and Movies & TV purple, as their ShowKind accents; manga follows the theme. */
@Composable
fun browseAccent(mode: MediaMode): Color = when (mode) {
    MediaMode.MANGA -> MaterialTheme.colorScheme.primary
    MediaMode.ANIME -> IosColors.Pink
    MediaMode.MOVIES_TV -> IosColors.Purple
}

/** The search field that always opens the page, with recent searches as capsules under it. */
@Composable
fun ModernSearchField(mode: MediaMode, placeholder: String, accent: Color, onSearch: (String) -> Unit) {
    val preferences = LocalContext.current.appGraph.browseStylePreferences
    val recent by remember(mode) { preferences.recentSearches(mode) }.collectAsStateWithLifecycle(emptyList())
    var query by rememberSaveable { mutableStateOf("") }
    val submit: (String) -> Unit = { text ->
        preferences.addRecentSearch(mode, text)
        onSearch(text.trim())
        query = ""
    }
    Column {
        IosSearchField(query = query, onQueryChange = { query = it }, placeholder = placeholder, onSearch = submit)
        if (recent.isNotEmpty()) {
            LazyRow(
                contentPadding = PaddingValues(horizontal = ModernMetrics.Gutter),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.padding(top = 6.dp),
            ) {
                items(recent, key = { it }) { text ->
                    Capsule(text, MaterialTheme.colorScheme.onSurface) { submit(text) }
                }
                item(key = "clear") {
                    Capsule(stringResource(MR.strings.browse_recent_clear), accent) {
                        preferences.clearRecentSearches(mode)
                    }
                }
            }
        }
    }
}

@Composable
private fun Capsule(text: String, color: Color, onClick: () -> Unit) {
    Text(
        text,
        style = MaterialTheme.typography.labelLarge,
        color = color,
        maxLines = 1,
        modifier = Modifier
            .clip(CircleShape)
            .background(MaterialTheme.colorScheme.surfaceContainerHighest)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 7.dp),
    )
}

/** The Browse options in a toolbar "…": Browse style and Customize Browse, then the page's own extras. */
@Composable
fun browseOptions(onStyle: () -> Unit, onCustomize: () -> Unit): List<AppBar.AppBarAction> = listOf(
    AppBar.OverflowAction(title = stringResource(MR.strings.browse_style), onClick = onStyle),
    AppBar.OverflowAction(title = stringResource(MR.strings.browse_customize_ellipsis), onClick = onCustomize),
)

/** Traditional or Modern, picked from the Browse options. */
@Composable
fun BrowseStyleDialog(onDismissRequest: () -> Unit) {
    val preferences = LocalContext.current.appGraph.browseStylePreferences
    val style by remember { preferences.styleChanges() }.collectAsStateWithLifecycle(preferences.style())
    AlertDialog(
        onDismissRequest = onDismissRequest,
        title = { Text(stringResource(MR.strings.browse_style)) },
        text = {
            Column(Modifier.fillMaxWidth()) {
                BrowseStyle.entries.forEach { option ->
                    RadioItem(
                        label = styleTitle(option),
                        selected = style == option,
                        onClick = {
                            preferences.setStyle(option)
                            onDismissRequest()
                        },
                    )
                    Text(
                        styleSummary(option),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(start = 56.dp, end = 16.dp, bottom = 8.dp),
                    )
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismissRequest) { Text(stringResource(MR.strings.action_cancel)) }
        },
    )
}

@Composable
fun styleTitle(style: BrowseStyle): String = stringResource(
    when (style) {
        BrowseStyle.TRADITIONAL -> MR.strings.browse_style_traditional
        BrowseStyle.MODERN -> MR.strings.browse_style_modern
    },
)

@Composable
fun styleSummary(style: BrowseStyle): String = stringResource(
    when (style) {
        BrowseStyle.TRADITIONAL -> MR.strings.browse_style_traditional_summary
        BrowseStyle.MODERN -> MR.strings.browse_style_modern_summary
    },
)

/** A long press's choices for a title: a dialog with one button per action. */
@Composable
fun ItemActionsDialog(title: String, actions: List<Pair<String, () -> Unit>>, onDismissRequest: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismissRequest,
        title = { Text(title, maxLines = 2) },
        text = {
            Column {
                actions.forEach { (label, action) ->
                    TextButton(
                        onClick = {
                            onDismissRequest()
                            action()
                        },
                        modifier = Modifier.fillMaxWidth(),
                    ) { Text(label) }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismissRequest) { Text(stringResource(MR.strings.action_cancel)) }
        },
    )
}

/** Genre capsules: one tap opens that genre's titles. */
@Composable
fun GenreCapsules(genres: List<String>, onPick: (String) -> Unit) {
    LazyRow(
        contentPadding = PaddingValues(horizontal = ModernMetrics.Gutter),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        items(genres, key = { it }) { genre ->
            Capsule(genre, MaterialTheme.colorScheme.onSurface) { onPick(genre) }
        }
    }
}

/**
 * Hands a Modern search over to the Search tab: anime and Movies & TV search there in their own scope, opened on
 * the query. The tab takes the request when it shows.
 */
object BrowseSearchHandoff {
    private val mutablePending = MutableStateFlow<Pair<MediaMode, String>?>(null)
    val pending: StateFlow<Pair<MediaMode, String>?> = mutablePending.asStateFlow()

    fun request(mode: MediaMode, query: String) {
        mutablePending.value = mode to query
    }

    fun consume() {
        mutablePending.value = null
    }
}

/** Searches [query] in the Search tab, in [mode]'s scope. */
@Composable
fun rememberMediaSearch(mode: MediaMode): (String) -> Unit {
    val tabs = LocalTabNavigator.current
    return remember(mode, tabs) {
        { query ->
            BrowseSearchHandoff.request(mode, query)
            tabs.current = SearchTab
        }
    }
}
