package mihon.feature.tv

import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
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
import mihon.feature.media.core.LaneState
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.StreamLane
import mihon.feature.media.core.StreamOffer
import mihon.feature.media.stremio.ui.AddonLogo
import mihon.feature.media.torrent.TorrentGate
import mihon.feature.media.torrent.TorrentPickerRows
import mihon.feature.media.ui.detail.StreamFilterChips
import mihon.feature.media.ui.detail.StreamGroups
import mihon.feature.media.ui.detail.StreamPicker
import mihon.feature.media.ui.detail.StreamRowText
import mihon.feature.media.ui.detail.bestOf
import mihon.feature.media.ui.detail.hiddenTorrentsText
import mihon.feature.media.ui.detail.rememberAddonLogos
import mihon.feature.media.ui.detail.rememberLiveLookup
import mihon.feature.media.ui.detail.rememberStreamPickerState
import mihon.feature.media.ui.detail.stillSearchingText
import mihon.feature.media.ui.detail.streamPickerItems
import mihon.feature.media.ui.detail.unanswered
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
 * The source picker on TV: a full-height panel on the right listing every stream, add-on by add-on (logo, name,
 * qualities) in the order the phone sheet ranks them, each row with its chips, facts and release name, big enough
 * to read from the couch; outside links follow.
 */
@Composable
fun TvSourcesPicker(
    episodeTitle: String,
    lanes: suspend () -> List<StreamLane>,
    torrentGate: TorrentGate,
    onDismissRequest: () -> Unit,
    onPick: (MediaStream) -> Unit,
    anime: Boolean = false,
    kind: StreamKind? = null,
    /** Play asks where to watch: "Continue with [continueSource]" and "Play best match" lead, focus on the latter. */
    onPlayBest: (() -> Unit)? = null,
    continueSource: String? = null,
    /** Why Play opened it instead of playing from the last source (`PlayPress.Note`). */
    note: String? = null,
) {
    val context = LocalContext.current
    val picker = rememberStreamPickerState()
    val lookup = rememberLiveLookup(lanes)
    val live = lookup.live
    val offer = live?.offer
    val error = lookup.error
    val first = remember { FocusRequester() }
    val torrents = TorrentPickerRows.of(offer ?: StreamOffer.EMPTY, torrentGate)
    // Listed torrents join their add-on's group, after its web and TorBox streams (as on the phone and iOS).
    val list = remember(offer, torrents.listed) {
        offer?.let { o ->
            StreamGroups.group(o.streams + torrents.listed) { context.stringResource(MR.strings.media_server_n, it) }
        }
    }
    val links = offer?.links.orEmpty()
    val logos = rememberAddonLogos()
    val facets = remember(list) { StreamPicker.facets(list.orEmpty().flatMap { it.streams }, anime) }
    val best = list?.let { bestOf(it, picker, kind) }
    val hiddenTorrents = hiddenTorrentsText(torrents)
    val stillSearching = stillSearchingText(live)
    // Focus goes to the first stream once: later answers must not pull it back while the viewer moves.
    var focused by remember { mutableStateOf(false) }
    LaunchedEffect(list, links) {
        if (focused || (onPlayBest == null && list.isNullOrEmpty() && links.isEmpty())) return@LaunchedEffect
        withFrameNanos {}
        focused = runCatching { first.requestFocus() }.isSuccess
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
                    if (note != null) {
                        Text(
                            note,
                            style = MaterialTheme.typography.bodyLarge,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(top = 8.dp),
                        )
                    }
                    if (onPlayBest != null) {
                        val resume = list?.let { groups ->
                            StreamPicker.continueWith(groups.flatMap { it.streams }, continueSource, kind)
                        }
                        Column(Modifier.focusGroup().padding(top = 12.dp)) {
                            if (resume != null && continueSource != null) {
                                SourceRow(
                                    title = stringResource(MR.strings.stream_picker_continue_with, continueSource),
                                    subtitle = StreamGroups.describe(resume),
                                    play = true,
                                    onClick = { onPick(resume) },
                                )
                            }
                            SourceRow(
                                title = stringResource(MR.strings.stream_picker_play_best),
                                subtitle = null,
                                play = true,
                                onClick = onPlayBest,
                                modifier = Modifier.focusRequester(first),
                            )
                        }
                    }
                    when {
                        error != null -> Message(error, MaterialTheme.colorScheme.error)
                        live == null || list == null -> Message(stringResource(MR.strings.loading))
                        live.complete && list.isEmpty() && links.isEmpty() && live.unanswered().isEmpty() -> Column {
                            Message(stringResource(MR.strings.media_no_streams))
                            hiddenTorrents?.let { Message(it) }
                        }
                        else -> LazyColumn(
                            modifier = Modifier.focusGroup(),
                            contentPadding = PaddingValues(top = 12.dp, bottom = TvDimens.SafeVertical),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            item(key = "chips") {
                                StreamFilterChips(
                                    facets,
                                    picker,
                                    Modifier.padding(top = 4.dp),
                                    contentPadding = PaddingValues(horizontal = 12.dp),
                                )
                            }
                            streamPickerItems(
                                groups = list,
                                state = picker,
                                best = best?.first,
                                bestProvider = best?.second,
                                sidePadding = 12.dp,
                                bestRow = { stream, provider ->
                                    Column {
                                        Text(
                                            stringResource(MR.strings.stream_picker_best_match, provider),
                                            style = MaterialTheme.typography.titleSmall,
                                            color = MaterialTheme.colorScheme.primary,
                                            modifier = Modifier.padding(start = 12.dp, top = 8.dp, bottom = 2.dp),
                                        )
                                        StreamRow(
                                            stream = stream,
                                            onClick = { onPick(stream) },
                                            modifier = if (onPlayBest == null) {
                                                Modifier.focusRequester(first)
                                            } else {
                                                Modifier
                                            },
                                        )
                                    }
                                },
                                header = { server -> ServerHeader(server, logos[server.name]) },
                                row = { _, stream -> StreamRow(stream = stream, onClick = { onPick(stream) }) },
                                toggle = { label, onClick -> ToggleRow(label, onClick) },
                                note = { text -> Message(text) },
                            )
                            if (links.isNotEmpty()) {
                                item(key = "links") {
                                    Text(
                                        stringResource(MR.strings.stremio_links),
                                        style = MaterialTheme.typography.titleSmall,
                                        color = MaterialTheme.colorScheme.primary,
                                        modifier = Modifier.padding(start = 12.dp, top = 14.dp, bottom = 2.dp),
                                    )
                                }
                                items(links, key = { "link:${it.url}" }) { link ->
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
                                        modifier = if (onPlayBest == null && best == null && link === links.first()) {
                                            Modifier.focusRequester(first)
                                        } else {
                                            Modifier
                                        },
                                    )
                                }
                            }
                            items(live.unanswered(), key = { "lane:${it.first.key}" }) { (lane, state) ->
                                SourceRow(
                                    title = lane.name,
                                    subtitle = (state as? LaneState.Failed)?.message
                                        ?: stringResource(MR.strings.media_lane_searching),
                                    play = false,
                                    trailer = false,
                                    onClick = { if (state is LaneState.Failed) lookup.retry(lane.key) },
                                )
                            }
                            stillSearching?.let { text ->
                                item(key = "searching") {
                                    Text(
                                        text,
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        modifier = Modifier.padding(12.dp),
                                    )
                                }
                            }
                            hiddenTorrents?.let { hidden ->
                                item(key = "torrents") {
                                    Text(
                                        hidden,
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

/** A server's or add-on's header: its logo, name, qualities and stream count. */
@Composable
private fun ServerHeader(server: StreamGroups.Server, logo: String?) {
    Row(
        Modifier.padding(start = 12.dp, top = 16.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        AddonLogo(logo, Modifier.size(32.dp))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(
                server.name,
                style = MaterialTheme.typography.titleMedium,
                color = MaterialTheme.colorScheme.primary,
                maxLines = 1,
            )
            Text(
                listOfNotNull(
                    server.qualities,
                    pluralStringResource(MR.plurals.media_stream_count, server.streams.size, server.streams.size),
                ).joinToString(" · "),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
            )
        }
    }
}

@Composable
private fun StreamRow(stream: MediaStream, onClick: () -> Unit, modifier: Modifier = Modifier) {
    ListItem(
        selected = false,
        onClick = onClick,
        modifier = modifier,
        headlineContent = {
            val color = LocalContentColor.current
            StreamRowText(stream, primary = color, secondary = color.copy(alpha = 0.7f), large = true)
        },
        leadingContent = {
            Icon(MaterialSymbols.RoundedFilled.PlayArrow, contentDescription = null, modifier = Modifier.size(26.dp))
        },
        colors = ListItemDefaults.colors(
            focusedContainerColor = MaterialTheme.colorScheme.onSurface,
            focusedContentColor = MaterialTheme.colorScheme.inverseOnSurface,
        ),
    )
}

/** "Show all N" / "Show fewer": a focusable row under a group. */
@Composable
private fun ToggleRow(label: String, onClick: () -> Unit) {
    ListItem(
        selected = false,
        onClick = onClick,
        headlineContent = {
            Text(label, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary)
        },
        colors = ListItemDefaults.colors(
            focusedContainerColor = MaterialTheme.colorScheme.onSurface,
            focusedContentColor = MaterialTheme.colorScheme.inverseOnSurface,
        ),
    )
}

@Composable
private fun SourceRow(
    title: String,
    subtitle: String?,
    play: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    trailer: Boolean = false,
) {
    ListItem(
        selected = false,
        onClick = onClick,
        modifier = modifier,
        headlineContent = { Text(title, style = MaterialTheme.typography.titleLarge, maxLines = 1) },
        supportingContent = subtitle?.let {
            { Text(it, style = MaterialTheme.typography.bodyLarge, maxLines = 3) }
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
