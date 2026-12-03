package mihon.feature.tv

import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.net.toUri
import androidx.tv.material3.Icon
import androidx.tv.material3.ListItem
import androidx.tv.material3.ListItemDefaults
import androidx.tv.material3.LocalContentColor
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import kotlinx.coroutines.CancellationException
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamOffer
import mihon.feature.media.ui.detail.StreamGroups
import mihon.feature.media.ui.mediaErrorMessage
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.automirroredrounded.OpenInNew
import mihon.icons.materialsymbols.rounded.Check
import mihon.icons.materialsymbols.rounded.SmartDisplay
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.pluralStringResource
import tachiyomi.presentation.core.i18n.stringResource

/**
 * The source picker on TV: a full-height panel on the right listing every stream, server by server in the order the
 * phone sheet ranks them, big enough to read from the couch; outside links follow.
 */
@Composable
fun TvSourcesPicker(
    episodeTitle: String,
    load: suspend () -> StreamOffer,
    onDismissRequest: () -> Unit,
    onPick: (MediaStream) -> Unit,
) {
    val context = LocalContext.current
    var servers by remember { mutableStateOf<List<StreamGroups.Server>?>(null) }
    var offer by remember { mutableStateOf(StreamOffer.EMPTY) }
    var error by remember { mutableStateOf<String?>(null) }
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
    val first = remember { FocusRequester() }
    val list = servers
    LaunchedEffect(list, offer) {
        if (list.isNullOrEmpty() && offer.links.isEmpty()) return@LaunchedEffect
        withFrameNanos {}
        runCatching { first.requestFocus() }
    }

    Dialog(
        onDismissRequest = onDismissRequest,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        TvTheme {
            Box(
                Modifier
                    .fillMaxSize()
                    .background(Brush.horizontalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.7f)))),
                contentAlignment = Alignment.CenterEnd,
            ) {
                Column(
                    Modifier
                        .width(PanelWidth)
                        .fillMaxHeight()
                        .background(MaterialTheme.colorScheme.surface.copy(alpha = 0.94f))
                        .padding(top = TvDimens.SafeVertical, start = 28.dp, end = TvDimens.SafeHorizontal),
                ) {
                    Text(
                        stringResource(MR.strings.media_where_to_watch, episodeTitle),
                        style = MaterialTheme.typography.headlineSmall,
                        maxLines = 2,
                    )
                    when {
                        error != null -> Message(error!!, MaterialTheme.colorScheme.error)
                        list == null -> Message(stringResource(MR.strings.loading))
                        list.isEmpty() && offer.links.isEmpty() -> Message(stringResource(MR.strings.media_no_streams))
                        else -> LazyColumn(
                            modifier = Modifier.focusGroup(),
                            contentPadding = PaddingValues(top = 12.dp, bottom = TvDimens.SafeVertical),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            list.forEachIndexed { serverIndex, server ->
                                item(key = "server:$serverIndex") {
                                    Text(
                                        server.name,
                                        style = MaterialTheme.typography.titleSmall,
                                        color = MaterialTheme.colorScheme.primary,
                                        modifier = Modifier.padding(start = 12.dp, top = 14.dp, bottom = 2.dp),
                                    )
                                }
                                items(server.streams, key = { "stream:$serverIndex:${it.url}" }) { stream ->
                                    val isFirst = serverIndex == 0 && stream === server.streams.first()
                                    SourceRow(
                                        title = stream.quality ?: stringResource(MR.strings.media_auto_quality),
                                        subtitle = StreamGroups.describe(stream.copy(audioLang = null, quality = null))
                                            .ifBlank { null },
                                        badge = stream.audioLang,
                                        play = true,
                                        onClick = { onPick(stream) },
                                        modifier = if (isFirst) Modifier.focusRequester(first) else Modifier,
                                    )
                                }
                            }
                            if (offer.links.isNotEmpty()) {
                                item(key = "links") {
                                    Text(
                                        stringResource(MR.strings.stremio_links),
                                        style = MaterialTheme.typography.titleSmall,
                                        color = MaterialTheme.colorScheme.primary,
                                        modifier = Modifier.padding(start = 12.dp, top = 14.dp, bottom = 2.dp),
                                    )
                                }
                                items(offer.links, key = { "link:${it.url}" }) { link ->
                                    SourceRow(
                                        title = link.title,
                                        subtitle = if (link.trailer) {
                                            stringResource(MR.strings.stremio_trailer_youtube, link.source)
                                        } else {
                                            stringResource(MR.strings.stremio_opens_outside, link.source)
                                        },
                                        play = false,
                                        trailer = link.trailer,
                                        onClick = {
                                            runCatching {
                                                context.startActivity(Intent(Intent.ACTION_VIEW, link.url.toUri()))
                                            }
                                        },
                                        modifier = if (list.isEmpty() && link === offer.links.first()) {
                                            Modifier.focusRequester(first)
                                        } else {
                                            Modifier
                                        },
                                    )
                                }
                            }
                            if (offer.hiddenTorrents > 0) {
                                item(key = "torrents") {
                                    Text(
                                        pluralStringResource(
                                            MR.plurals.stremio_torrents_hidden,
                                            offer.hiddenTorrents,
                                            offer.hiddenTorrents,
                                        ),
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        modifier = Modifier.padding(12.dp),
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun Message(text: String, color: Color = MaterialTheme.colorScheme.onSurfaceVariant) {
    Text(text, style = MaterialTheme.typography.bodyLarge, color = color, modifier = Modifier.padding(top = 24.dp))
}

@Composable
private fun SourceRow(
    title: String,
    subtitle: String?,
    play: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    trailer: Boolean = false,
    /** The audio language, as a tag at the row's end. */
    badge: String? = null,
) {
    ListItem(
        selected = false,
        onClick = onClick,
        modifier = modifier,
        headlineContent = { Text(title, style = MaterialTheme.typography.titleLarge, maxLines = 1) },
        supportingContent = subtitle?.let {
            { Text(it, style = MaterialTheme.typography.bodyLarge, maxLines = 3) }
        },
        trailingContent = badge?.let {
            {
                Text(
                    it.uppercase(),
                    style = MaterialTheme.typography.labelLarge,
                    modifier = Modifier
                        .background(LocalContentColor.current.copy(alpha = 0.14f), RoundedCornerShape(6.dp))
                        .padding(horizontal = 8.dp, vertical = 3.dp),
                )
            }
        },
        leadingContent = {
            Icon(
                when {
                    play -> MaterialSymbols.RoundedFilled.PlayArrow
                    trailer -> MaterialSymbols.Rounded.SmartDisplay
                    else -> MaterialSymbols.AutoMirroredRounded.OpenInNew
                },
                contentDescription = null,
                modifier = Modifier.size(26.dp),
            )
        },
        colors = ListItemDefaults.colors(
            focusedContainerColor = MaterialTheme.colorScheme.onSurface,
            focusedContentColor = MaterialTheme.colorScheme.inverseOnSurface,
        ),
    )
}

private val PanelWidth = 640.dp

/** A side panel of choices (where to watch from), the current one ticked; focus starts on it. */
@Composable
fun TvChoicePanel(
    title: String,
    choices: List<Pair<String, String>>,
    current: String?,
    onDismissRequest: () -> Unit,
    onPick: (String) -> Unit,
) {
    val first = remember { FocusRequester() }
    LaunchedEffect(Unit) {
        withFrameNanos {}
        runCatching { first.requestFocus() }
    }
    Dialog(
        onDismissRequest = onDismissRequest,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        TvTheme {
            Box(
                Modifier
                    .fillMaxSize()
                    .background(Brush.horizontalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.7f)))),
                contentAlignment = Alignment.CenterEnd,
            ) {
                Column(
                    Modifier
                        .width(PanelWidth)
                        .fillMaxHeight()
                        .background(MaterialTheme.colorScheme.surface.copy(alpha = 0.94f))
                        .padding(top = TvDimens.SafeVertical, start = 28.dp, end = TvDimens.SafeHorizontal),
                ) {
                    Text(title, style = MaterialTheme.typography.headlineSmall, maxLines = 2)
                    val focusKey =
                        current?.takeIf { key -> choices.any { it.first == key } } ?: choices.firstOrNull()?.first
                    LazyColumn(
                        modifier = Modifier.focusGroup(),
                        contentPadding = PaddingValues(top = 16.dp, bottom = TvDimens.SafeVertical),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        items(choices, key = { it.first }) { (key, label) ->
                            ListItem(
                                selected = key == current,
                                onClick = { onPick(key) },
                                modifier = if (key == focusKey) Modifier.focusRequester(first) else Modifier,
                                headlineContent = {
                                    Text(label, style = MaterialTheme.typography.titleLarge, maxLines = 1)
                                },
                                trailingContent = if (key == current) {
                                    { Icon(MaterialSymbols.Rounded.Check, null, Modifier.size(26.dp)) }
                                } else {
                                    null
                                },
                                colors = ListItemDefaults.colors(
                                    selectedContainerColor = MaterialTheme.colorScheme.primary.copy(alpha = 0.3f),
                                    focusedContainerColor = MaterialTheme.colorScheme.onSurface,
                                    focusedContentColor = MaterialTheme.colorScheme.inverseOnSurface,
                                    focusedSelectedContainerColor = MaterialTheme.colorScheme.onSurface,
                                    focusedSelectedContentColor = MaterialTheme.colorScheme.inverseOnSurface,
                                ),
                            )
                        }
                    }
                }
            }
        }
    }
}
