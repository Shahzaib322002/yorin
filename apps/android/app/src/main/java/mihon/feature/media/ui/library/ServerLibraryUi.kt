package mihon.feature.media.ui.library

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.core.screen.Screen
import kotlinx.coroutines.CancellationException
import mihon.app.di.appGraph
import mihon.feature.media.jellyfin.JellyfinLibrary
import mihon.feature.media.shares.ui.ShareFolderScreen
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.MediaPosterCell
import mihon.feature.media.ui.TvFilter
import mihon.feature.media.ui.detail.MediaDetailScreen
import mihon.feature.media.ui.mediaErrorMessage
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/** A server's own library, loaded a page at a time; [more] asks for the next page. */
@Stable
class ServerLibraryState {
    var titles by mutableStateOf<List<ServerTitle>>(emptyList())
    var loading by mutableStateOf(true)
    var error by mutableStateOf<Throwable?>(null)
    var end by mutableStateOf(false)
    internal var requested by mutableIntStateOf(0)

    fun more() {
        if (!loading && error == null && !end) requested++
    }

    fun retry() {
        error = null
        requested++
    }
}

/** Loads [server]'s library for [mode] (and Movies & TV's Shows · Movies [filter]) as the list scrolls. */
@Composable
fun rememberServerLibrary(server: LibraryServer, mode: MediaMode, filter: TvFilter): ServerLibraryState {
    val graph = LocalContext.current.appGraph
    val types = ServerLibrary.types(mode, filter)
    val state = remember(server.sourceId, mode, types) { ServerLibraryState() }
    var libraries by remember(state) { mutableStateOf<List<JellyfinLibrary>?>(null) }
    var cursor by remember(state) { mutableStateOf(ServerCursor()) }
    LaunchedEffect(state, state.requested) {
        if (state.end) return@LaunchedEffect
        state.loading = true
        try {
            when (server.type) {
                ServerType.WEBDAV, ServerType.SMB -> {
                    val entries = graph.shares.browser(server.sourceId).list("/")
                    state.titles = entries.map { ServerTitle(it.path, it.title, null, null, folder = it.folder) }
                    state.end = true
                }
                ServerType.JELLYFIN, ServerType.EMBY -> {
                    val client = graph.jellyfinServers.client(server.sourceId)
                    val picked = libraries ?: ServerLibrary.libraries(mode, client.libraries()).also { libraries = it }
                    var next = cursor
                    // A library without matching items yields nothing; go on to the next one in the same load.
                    while (!ServerLibrary.ended(next, picked.size)) {
                        val (page, total) = client.items(picked[next.library].id, types, next.start)
                        next = ServerLibrary.advance(next, page.size, total)
                        val fresh = page.filter { card -> state.titles.none { it.url == card.url } }
                        state.titles += fresh.map {
                            ServerTitle(it.url, it.title, it.posterUrl, it.caption ?: it.year?.toString())
                        }
                        if (page.isNotEmpty()) break
                    }
                    cursor = next
                    state.end = ServerLibrary.ended(next, picked.size)
                }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            state.error = e
        }
        state.loading = false
    }
    return state
}

/** The server's titles as poster cells, the next page loading near the end; then the loading or empty state. */
fun LazyGridScope.serverTitleItems(
    server: LibraryServer,
    state: ServerLibraryState,
    saved: Set<String>,
    open: (Screen) -> Unit,
) {
    val titles = state.titles
    itemsIndexed(titles, key = { _, it -> "s" + it.url }) { index, title ->
        if (index >= titles.size - 8) LaunchedEffect(titles.size) { state.more() }
        MediaPosterCell(
            title = title.title,
            cover = title.posterUrl,
            subtitle = title.caption,
            onClick = { open(title.screen(server.sourceId)) },
            overlay = { if (title.url in saved) InLibraryPill() },
        )
    }
    if (titles.isEmpty() || state.loading || state.error != null) {
        item(span = { GridItemSpan(maxLineSpan) }, key = "serverStatus") {
            ServerLibraryStatus(state, server, onOpen = { open(server.screen()) })
        }
    }
}

fun ServerTitle.screen(sourceId: Long): Screen = if (folder) {
    ShareFolderScreen(sourceId, url)
} else {
    MediaDetailScreen(sourceId, url, title, posterUrl)
}

/** The small "In library" pill on a server title that is saved to Yorin. */
@Composable
fun InLibraryPill(modifier: Modifier = Modifier) {
    Text(
        stringResource(MR.strings.in_library),
        style = MaterialTheme.typography.labelSmall,
        fontWeight = FontWeight.SemiBold,
        color = Color.White,
        modifier = modifier
            .padding(6.dp)
            .clip(CircleShape)
            .background(MaterialTheme.colorScheme.primary)
            .padding(horizontal = 7.dp, vertical = 2.dp),
    )
}

/** Loading, or why the server's library can't show (or that it is empty), with "Open <server>". */
@Composable
fun ServerLibraryStatus(state: ServerLibraryState, server: LibraryServer, onOpen: () -> Unit) {
    val context = LocalContext.current
    val error = state.error
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        when {
            state.titles.isEmpty() && error == null && !state.end -> CircularProgressIndicator()
            error != null || state.titles.isEmpty() -> {
                Text(
                    text = error?.let { mediaErrorMessage(context, it) }
                        ?: stringResource(MR.strings.library_server_nothing),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                if (error != null) TextButton(onClick = state::retry) { Text(stringResource(MR.strings.action_retry)) }
                TextButton(onClick = onOpen) { Text(stringResource(MR.strings.library_server_open, server.name)) }
            }
            state.loading -> CircularProgressIndicator()
        }
    }
}
