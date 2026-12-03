package mihon.feature.media.ui.detail

import android.content.Intent
import androidx.compose.animation.AnimatedContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import eu.kanade.presentation.components.AdaptiveSheet
import kotlinx.coroutines.CancellationException
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamLink
import mihon.feature.media.core.StreamOffer
import mihon.feature.media.ui.mediaErrorMessage
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.automirroredrounded.ArrowBackIosNew
import mihon.icons.materialsymbols.automirroredrounded.OpenInNew
import mihon.icons.materialsymbols.rounded.Hub
import mihon.icons.materialsymbols.rounded.SmartDisplay
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.i18n.pluralStringResource
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection

/** Streams grouped by server: the label, else "Server n" in the order the source returned them. */
object StreamGroups {
    data class Server(val name: String, val streams: List<MediaStream>)

    fun group(streams: List<MediaStream>, unnamed: (Int) -> String): List<Server> {
        var unnamedCount = 0
        return streams.groupBy { it.label?.ifBlank { null } }
            .map { (label, list) -> Server(label ?: unnamed(++unnamedCount), list) }
    }

    /** "Release name · HLS · SUB · ja": the source's own line first, when it has one. */
    fun describe(stream: MediaStream): String = listOfNotNull(
        stream.detail ?: stream.quality,
        stream.container.name.takeIf { name ->
            stream.container != mihon.feature.media.core.StreamContainer.UNKNOWN &&
                stream.detail?.contains(name, ignoreCase = true) != true
        },
        stream.kind.raw.uppercase().takeIf { stream.kind != mihon.feature.media.core.StreamKind.UNKNOWN },
        stream.audioLang,
    ).joinToString(" · ")
}

/**
 * "Where to watch E5": pick a server (for Stremio, an add-on), then a stream of it. Trailers and outside links are
 * listed under the servers, and hidden torrents get one quiet line.
 */
@Composable
fun StreamPickerSheet(
    episodeTitle: String,
    load: suspend () -> StreamOffer,
    onDismissRequest: () -> Unit,
    onPick: (MediaStream) -> Unit,
) {
    val context = LocalContext.current
    var servers by remember { mutableStateOf<List<StreamGroups.Server>?>(null) }
    var offer by remember { mutableStateOf(StreamOffer.EMPTY) }
    var error by remember { mutableStateOf<String?>(null) }
    var server by remember { mutableStateOf<StreamGroups.Server?>(null) }

    LaunchedEffect(Unit) {
        try {
            val loaded = load()
            offer = loaded
            servers = StreamGroups.group(loaded.streams) { context.stringResource(MR.strings.media_server_n, it) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = mediaErrorMessage(context, e)
        }
    }

    AdaptiveSheet(onDismissRequest = onDismissRequest) {
        Column(
            Modifier
                .verticalScroll(rememberScrollState())
                .padding(vertical = 16.dp),
        ) {
            Text(
                text = stringResource(MR.strings.media_where_to_watch, episodeTitle),
                style = MaterialTheme.typography.titleLarge,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
            )
            val list = servers
            when {
                error != null -> Text(
                    error!!,
                    color = MaterialTheme.colorScheme.error,
                    modifier = Modifier.padding(20.dp),
                )
                list == null -> Box(
                    Modifier.fillMaxWidth().heightIn(min = 120.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator()
                }
                list.isEmpty() && offer.links.isEmpty() -> Column(Modifier.padding(20.dp)) {
                    Text(stringResource(MR.strings.media_no_streams))
                    HiddenTorrents(offer.hiddenTorrents, Modifier.padding(top = 8.dp))
                }
                else -> AnimatedContent(targetState = server, label = "streamPicker") { selected ->
                    if (selected == null) {
                        Column {
                            if (list.isNotEmpty()) {
                                ServerList(list, onPick = onPick, onOpen = { server = it })
                            }
                            StreamLinks(offer.links)
                            HiddenTorrents(
                                offer.hiddenTorrents,
                                Modifier.padding(horizontal = 32.dp, vertical = 12.dp),
                            )
                        }
                    } else {
                        GroupedSection(header = selected.name) {
                            GroupedRow(
                                title = stringResource(MR.strings.media_all_servers),
                                icon = MaterialSymbols.AutoMirroredRounded.ArrowBackIosNew,
                                chevron = false,
                                onClick = { server = null },
                            )
                            selected.streams.forEach { stream ->
                                GroupedDivider()
                                GroupedRow(
                                    title = stream.quality ?: stringResource(MR.strings.media_auto_quality),
                                    subtitle = StreamGroups.describe(stream),
                                    icon = MaterialSymbols.RoundedFilled.PlayArrow,
                                    chevron = false,
                                    onClick = { onPick(stream) },
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ServerList(
    servers: List<StreamGroups.Server>,
    onPick: (MediaStream) -> Unit,
    onOpen: (StreamGroups.Server) -> Unit,
) {
    GroupedSection(header = stringResource(MR.strings.media_servers)) {
        servers.forEachIndexed { index, item ->
            if (index > 0) GroupedDivider()
            GroupedRow(
                title = item.name,
                subtitle = item.streams.mapNotNull { it.quality }.distinct().joinToString(" · ").ifBlank { null },
                icon = MaterialSymbols.Rounded.Hub,
                onClick = { if (item.streams.size == 1) onPick(item.streams.first()) else onOpen(item) },
            )
        }
    }
}

@Composable
private fun StreamLinks(links: List<StreamLink>) {
    if (links.isEmpty()) return
    val context = LocalContext.current
    GroupedSection(header = stringResource(MR.strings.stremio_links)) {
        links.forEachIndexed { index, link ->
            if (index > 0) GroupedDivider()
            GroupedRow(
                title = link.title,
                subtitle = if (link.trailer) {
                    stringResource(MR.strings.stremio_trailer_youtube, link.source)
                } else {
                    stringResource(MR.strings.stremio_opens_outside, link.source)
                },
                icon = if (link.trailer) {
                    MaterialSymbols.Rounded.SmartDisplay
                } else {
                    MaterialSymbols.AutoMirroredRounded.OpenInNew
                },
                onClick = {
                    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, link.url.toUri())) }
                },
            )
        }
    }
}

@Composable
private fun HiddenTorrents(count: Int, modifier: Modifier = Modifier) {
    if (count <= 0) return
    Text(
        text = pluralStringResource(MR.plurals.stremio_torrents_hidden, count, count),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = modifier,
    )
}
