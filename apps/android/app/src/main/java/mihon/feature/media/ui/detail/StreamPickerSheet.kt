package mihon.feature.media.ui.detail

import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import eu.kanade.presentation.components.AdaptiveSheet
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.StreamLane
import mihon.feature.media.core.StreamLink
import mihon.feature.media.core.StreamOffer
import mihon.feature.media.download.DownloadStreamFilter
import mihon.feature.media.download.NoDownloadReason
import mihon.feature.media.download.ui.NoDownloadMessage
import mihon.feature.media.stremio.ui.AddonLogo
import mihon.feature.media.torrent.TorrentGate
import mihon.feature.media.torrent.TorrentPickerRows
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.automirroredrounded.OpenInNew
import mihon.icons.materialsymbols.rounded.Download
import mihon.icons.materialsymbols.rounded.SmartDisplay
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.i18n.pluralStringResource
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.IosColors

/** "3 torrent streams hidden", with "Needs a VPN" when the VPN gate hides them; null when none are. */
@Composable
fun hiddenTorrentsText(rows: TorrentPickerRows): String? {
    if (rows.hidden <= 0) return null
    val count = pluralStringResource(MR.plurals.stremio_torrents_hidden, rows.hidden, rows.hidden)
    return if (rows.needsVpn) {
        stringResource(MR.strings.torrent_hidden_reason, count, stringResource(MR.strings.torrent_needs_vpn))
    } else {
        count
    }
}

/** Whether picking a stream plays it or downloads it. */
enum class StreamPickerMode { PLAY, DOWNLOAD }

/**
 * "Where to watch E5" (`docs/stream-picker.md`): filter chips, the Best match (what Play would pick), then every
 * server or add-on collapsed to its best streams with "Show all N" and, in big groups, a search. Torrents
 * [torrentGate] lets start are listed in their add-on, after its web and TorBox streams; trailers and outside links
 * come next, and hidden torrents get one quiet line. [kind] is the title's Sub/Dub choice, [anime] adds Sub/Dub chips.
 *
 * It never waits for every provider (`docs/LIVE_STREAMS.md`): each of [lanes] joins the groups the moment it answers
 * (the Best match moves with them), the ones still searching or failed get a row (a spinner, or why and Retry).
 *
 * With [onPlayBest] (Play asks where to watch) it starts with "Continue with [continueSource]", the title's last
 * picked add-on or source once it has a stream, and a big "Play best match" that plays the way Play otherwise would.
 *
 * In [StreamPickerMode.DOWNLOAD] it is "Download from…": the same live lookup and layout, but only streams that can be
 * saved (web and TorBox, never P2P torrents or links), and once every provider answered without one it says why.
 */
@Composable
fun StreamPickerSheet(
    episodeTitle: String,
    lanes: suspend () -> List<StreamLane>,
    torrentGate: TorrentGate,
    onDismissRequest: () -> Unit,
    onPick: (MediaStream) -> Unit,
    anime: Boolean = false,
    kind: StreamKind? = null,
    mode: StreamPickerMode = StreamPickerMode.PLAY,
    onPlayBest: (() -> Unit)? = null,
    continueSource: String? = null,
    /** Why Play opened it instead of playing from the last source (`PlayPress.Note`). */
    note: String? = null,
) {
    val download = mode == StreamPickerMode.DOWNLOAD
    val context = LocalContext.current
    val lookup = rememberLiveLookup(lanes)
    val picker = rememberStreamPickerState()

    // On tablets a roomy dialog: most of the screen's height and wide enough for a stream's chips and release name.
    val maxListHeight = (LocalConfiguration.current.screenHeightDp * 0.85f).dp.coerceAtLeast(640.dp)
    AdaptiveSheet(onDismissRequest = onDismissRequest, tabletMaxWidth = 720.dp) {
        val live = lookup.live
        val loaded = live?.offer
        val torrents = TorrentPickerRows.of(loaded ?: StreamOffer.EMPTY, torrentGate)
        // Listed torrents join their add-on's group, after its web and TorBox streams.
        val list = remember(loaded, torrents.listed) {
            loaded?.let { o ->
                val streams = if (download) DownloadStreamFilter.streams(o) else o.streams + torrents.listed
                StreamGroups.group(streams) {
                    context.stringResource(MR.strings.media_server_n, it)
                }
            }
        }
        val links = if (download) emptyList() else loaded?.links.orEmpty()
        val logos = rememberAddonLogos()
        val facets = remember(list) { StreamPicker.facets(list.orEmpty().flatMap { it.streams }, anime) }
        val best = list?.let { bestOf(it, picker, kind) }
        LazyColumn(
            Modifier.fillMaxWidth().heightIn(max = maxListHeight),
            contentPadding = PaddingValues(vertical = 16.dp),
        ) {
            item(key = "title") {
                Text(
                    text = stringResource(
                        if (download) MR.strings.media_download_from else MR.strings.media_where_to_watch,
                        episodeTitle,
                    ),
                    style = MaterialTheme.typography.titleLarge,
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
                )
            }
            if (note != null) {
                item(key = "note") {
                    Text(
                        text = note,
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 4.dp),
                    )
                }
            }
            if (onPlayBest != null && !download) {
                val resume = list?.let { groups ->
                    StreamPicker.continueWith(groups.flatMap { it.streams }, continueSource, kind)
                }
                if (resume != null && continueSource != null) {
                    item(key = "continue") {
                        PlayChoice(
                            stringResource(MR.strings.stream_picker_continue_with, continueSource),
                            StreamGroups.describe(resume),
                            primary = false,
                        ) { onPick(resume) }
                    }
                }
                item(key = "playBest") {
                    PlayChoice(stringResource(MR.strings.stream_picker_play_best), null, primary = true, onPlayBest)
                }
            }
            when {
                lookup.error != null -> item(key = "error") {
                    Text(lookup.error, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(20.dp))
                }
                live == null || list == null -> item(key = "loading") {
                    Box(Modifier.fillMaxWidth().heightIn(min = 120.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator()
                    }
                }
                download && live.complete && list.isEmpty() && live.unanswered().isEmpty() -> item(key = "empty") {
                    NoDownloadMessage(
                        DownloadStreamFilter.reason(loaded ?: StreamOffer.EMPTY) ?: NoDownloadReason.NOTHING_FOUND,
                        Modifier.padding(20.dp),
                    )
                }
                live.complete && list.isEmpty() && links.isEmpty() && live.unanswered().isEmpty() -> item(
                    key = "empty",
                ) {
                    Column(Modifier.padding(20.dp)) {
                        Text(stringResource(MR.strings.media_no_streams))
                        HiddenTorrents(torrents, Modifier.padding(top = 8.dp))
                    }
                }
                else -> {
                    if (list.isNotEmpty()) {
                        item(key = "chips") { StreamFilterChips(facets, picker, Modifier.padding(bottom = 4.dp)) }
                    }
                    streamPickerItems(
                        groups = list,
                        state = picker,
                        best = best?.first,
                        bestProvider = best?.second,
                        sidePadding = 16.dp,
                        bestRow = { stream, provider ->
                            Column(Modifier.padding(top = 8.dp)) {
                                SectionLabel(stringResource(MR.strings.stream_picker_best_match, provider))
                                PickCard { StreamPickRow(stream, download) { onPick(stream) } }
                            }
                        },
                        header = { server -> ServerHeader(server, logos[server.name]) },
                        row = { _, stream -> PickCard { StreamPickRow(stream, download) { onPick(stream) } } },
                        toggle = { label, onClick -> ToggleRow(label, onClick) },
                        note = { text -> NoteText(text) },
                    )
                    item(key = "lanes") { LaneRows(live, lookup.retry) }
                    item(key = "links") { StreamLinks(links) }
                    item(key = "hidden") {
                        if (!download) {
                            HiddenTorrents(torrents, Modifier.padding(horizontal = 32.dp, vertical = 12.dp))
                        } else if (loaded != null && (loaded.torrents.isNotEmpty() || loaded.hiddenTorrents > 0)) {
                            NoteText(stringResource(MR.strings.media_download_no_torrents))
                        }
                    }
                }
            }
        }
    }
}

/** A big row above the streams: Play best match (filled with the accent) or Continue with the title's source. */
@Composable
private fun PlayChoice(title: String, subtitle: String?, primary: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val content = if (primary) colors.onPrimary else colors.onSurface
    Row(
        Modifier
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(if (primary) colors.primary else colors.surfaceContainerHigh)
            .clickable(onClick = onClick)
            .heightIn(min = 56.dp)
            .padding(horizontal = 18.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(MaterialSymbols.RoundedFilled.PlayArrow, null, tint = if (primary) content else colors.primary)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.titleMedium, color = content, maxLines = 1)
            subtitle?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodySmall,
                    color = if (primary) content else colors.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

@Composable
private fun SectionLabel(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.labelLarge,
        color = MaterialTheme.colorScheme.primary,
        modifier = Modifier.padding(start = 32.dp, end = 16.dp, bottom = 4.dp),
    )
}

/** A row on the grouped list's card background, as `GroupedSection` draws its rows. */
@Composable
private fun PickCard(content: @Composable () -> Unit) {
    Box(
        Modifier
            .padding(horizontal = 16.dp)
            .fillMaxWidth()
            .background(MaterialTheme.colorScheme.surfaceContainerHigh),
    ) { content() }
}

/** A group's header: the add-on's logo, its name (P2P when it only has torrents), qualities and stream count. */
@Composable
private fun ServerHeader(server: StreamGroups.Server, logo: String?) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(start = 20.dp, end = 20.dp, top = 18.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        AddonLogo(logo, Modifier.size(28.dp))
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    server.name,
                    style = MaterialTheme.typography.titleSmall,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (server.torrentOnly) StreamChip("P2P", IosColors.Orange)
            }
            Text(
                listOfNotNull(
                    server.qualities,
                    pluralStringResource(MR.plurals.media_stream_count, server.streams.size, server.streams.size),
                ).joinToString(" · "),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun ToggleRow(label: String, onClick: () -> Unit) {
    PickCard {
        Text(
            label,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.primary,
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onClick)
                .padding(horizontal = 16.dp, vertical = 12.dp),
        )
    }
}

@Composable
private fun NoteText(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 32.dp, vertical = 6.dp),
    )
}

@Composable
private fun StreamPickRow(stream: MediaStream, download: Boolean, onClick: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .heightIn(min = 52.dp)
            .padding(horizontal = 16.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        StreamRowText(
            stream,
            primary = MaterialTheme.colorScheme.onSurface,
            secondary = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.weight(1f),
        )
        Icon(
            if (download) MaterialSymbols.Rounded.Download else MaterialSymbols.RoundedFilled.PlayArrow,
            null,
            tint = MaterialTheme.colorScheme.primary,
            modifier = Modifier.padding(start = 10.dp).size(20.dp),
        )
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
private fun HiddenTorrents(rows: TorrentPickerRows, modifier: Modifier = Modifier) {
    val text = hiddenTorrentsText(rows) ?: return
    Text(
        text = text,
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = modifier,
    )
}
