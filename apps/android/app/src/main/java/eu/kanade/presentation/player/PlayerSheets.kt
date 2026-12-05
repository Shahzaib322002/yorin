package eu.kanade.presentation.player

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import eu.kanade.presentation.components.Glass
import eu.kanade.tachiyomi.ui.player.EpisodePanel
import eu.kanade.tachiyomi.ui.player.OpenSubtitlesStatus
import eu.kanade.tachiyomi.ui.player.PlayerEpisode
import eu.kanade.tachiyomi.ui.player.PlayerPreferences
import eu.kanade.tachiyomi.ui.player.PlayerState
import eu.kanade.tachiyomi.ui.player.ResumeBehaviour
import eu.kanade.tachiyomi.ui.player.SleepTimer
import eu.kanade.tachiyomi.ui.player.SubtitleOption
import eu.kanade.tachiyomi.ui.player.SubtitleOrigin
import mihon.feature.media.core.MediaLanguage
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.SkipMode
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.SubtitleCat
import mihon.feature.media.core.SubtitleLanguageFilter
import mihon.feature.media.core.offerTorrent
import mihon.feature.media.ui.detail.StreamFilterChips
import mihon.feature.media.ui.detail.StreamGroups
import mihon.feature.media.ui.detail.StreamPicker
import mihon.feature.media.ui.detail.StreamPickerState
import mihon.feature.media.ui.detail.StreamRowText
import mihon.feature.media.ui.detail.bestOf
import mihon.feature.media.ui.detail.rememberAddonLogos
import mihon.feature.media.ui.detail.rememberStreamPickerState
import mihon.feature.media.ui.detail.streamPickerItems
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Check
import mihon.icons.materialsymbols.rounded.Folder
import mihon.icons.materialsymbols.rounded.GraphicEq
import mihon.icons.materialsymbols.rounded.Search
import mihon.icons.materialsymbols.roundedfilled.CheckCircle
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.pluralStringResource
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.collectAsState
import kotlin.math.roundToInt
import kotlin.math.roundToLong

val PlayerSpeeds = listOf(0.25f, 0.5f, 0.75f, 1f, 1.25f, 1.5f, 1.75f, 2f, 3f)

/** Everything a sheet can do, in one place so the screen passes a single object. */
class PlayerSheetActions(
    val setRate: (Float) -> Unit,
    val selectQuality: (Int?) -> Unit,
    val selectStream: (Int) -> Unit,
    val switchKind: (StreamKind) -> Unit,
    val selectAudio: (String?) -> Unit,
    val selectSubtitle: (Int) -> Unit,
    val setSubtitleDelay: (Long) -> Unit,
    val resetSubtitleTiming: () -> Unit,
    val searchOpenSubtitles: () -> Unit,
    val startSubtitleSync: () -> Unit,
    /** Null when SubtitleCat isn't offered. */
    val searchSubtitleCat: (() -> Unit)? = null,
    val openSubtitleCatRelease: (SubtitleCat.Release) -> Unit = {},
    val setAllSubtitleLanguages: (Boolean) -> Unit = {},
    /** Opens the system file picker for a subtitle file. */
    val loadSubtitleFile: () -> Unit = {},
    val playEpisode: (PlayerEpisode) -> Unit,
    val switchSource: (String) -> Unit = {},
    val setSleepMinutes: (Int) -> Unit,
    val setSleepEndOfEpisode: () -> Unit,
    val cancelSleepTimer: () -> Unit,
    val enterPip: (() -> Unit)?,
    val open: (PlayerSheet) -> Unit,
    val close: () -> Unit,
)

@Composable
fun PlayerSheetContent(
    sheet: PlayerSheet,
    state: PlayerState,
    preferences: PlayerPreferences,
    actions: PlayerSheetActions,
) {
    val listState = rememberLazyListState()
    val picker = rememberStreamPickerState()
    val episodePanel = rememberEpisodePanelState(state.episodes, state.episode?.id)
    if (sheet == PlayerSheet.EPISODES) {
        EpisodePanelScroll(episodePanel, state.episodes, state.episode?.id, listState, before = 0)
    }
    Column(Modifier.fillMaxWidth()) {
        // iOS: an inline navigation title with Done on the trailing side.
        Box(Modifier.fillMaxWidth().height(48.dp), contentAlignment = Alignment.Center) {
            Text(sheetTitle(sheet), fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            Text(
                text = stringResource(MR.strings.player_done),
                fontSize = 17.sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                modifier = Modifier
                    .align(Alignment.CenterEnd)
                    .padding(end = 8.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .clickable(onClick = actions.close)
                    .padding(horizontal = 8.dp, vertical = 6.dp),
            )
        }
        LazyColumn(
            state = listState,
            modifier = Modifier.fillMaxWidth(),
            contentPadding = androidx.compose.foundation.layout.PaddingValues(
                start = 16.dp,
                end = 16.dp,
                bottom = 24.dp,
            ),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            when (sheet) {
                PlayerSheet.SPEED -> speedItems(state, actions)
                PlayerSheet.QUALITY -> qualityItems(state, actions)
                PlayerSheet.SOURCES -> sourceItems(state, picker, actions)
                PlayerSheet.AUDIO_SUBS -> audioSubItems(state, actions)
                PlayerSheet.SUBTITLE_STYLE -> item { SubtitleStyleEditor(preferences, Modifier.padding(top = 8.dp)) }
                PlayerSheet.EPISODES -> episodePanelItems(
                    episodePanel,
                    state.episodes,
                    state.episode?.id,
                    state.artworkUrl,
                ) {
                    if (it.id != state.episode?.id) actions.playEpisode(it)
                    actions.close()
                }
                PlayerSheet.MORE -> moreItems(state, preferences, actions)
            }
        }
    }
}

@Composable
private fun sheetTitle(sheet: PlayerSheet): String = stringResource(
    when (sheet) {
        PlayerSheet.SPEED -> MR.strings.player_speed
        PlayerSheet.AUDIO_SUBS -> MR.strings.player_audio_subs
        PlayerSheet.SUBTITLE_STYLE -> MR.strings.player_subtitle_style
        PlayerSheet.QUALITY -> MR.strings.player_quality
        PlayerSheet.SOURCES -> MR.strings.player_sources
        PlayerSheet.EPISODES -> MR.strings.player_episodes
        PlayerSheet.MORE -> MR.strings.player_settings
    },
)

/** iOS `PlayerSectionHeader`: an uppercase caption. */
private fun LazyListScope.header(text: @Composable () -> String) = item {
    Text(
        text = text().uppercase(),
        fontSize = 12.sp,
        fontWeight = FontWeight.SemiBold,
        color = Color.White.copy(alpha = 0.55f),
        modifier = Modifier.fillMaxWidth().padding(top = 14.dp),
    )
}

private fun LazyListScope.note(text: @Composable () -> String) = item {
    Text(
        text = text(),
        fontSize = 13.sp,
        color = Color.White.copy(alpha = 0.6f),
        modifier = Modifier.padding(vertical = 4.dp),
    )
}

/** iOS `PlayerChoiceRow`: a rounded row, brighter and checked when it is the current choice. */
@Composable
private fun CheckRow(
    title: String,
    selected: Boolean,
    subtitle: String? = null,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(Color.White.copy(alpha = if (selected) 0.14f else 0.06f))
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                title,
                fontSize = 17.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                color = if (enabled) Color.White else Color.White.copy(alpha = 0.45f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (subtitle != null) {
                Text(subtitle, fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f), maxLines = 1)
            }
        }
        if (selected) Icon(MaterialSymbols.Rounded.Check, contentDescription = null, tint = Color.White)
    }
}

@Composable
private fun SwitchRow(title: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable { onChange(!checked) }
            .padding(vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, modifier = Modifier.weight(1f))
        Switch(
            checked = checked,
            onCheckedChange = onChange,
            colors = SwitchDefaults.colors(checkedTrackColor = Color(0xFF34C759), checkedThumbColor = Color.White),
        )
    }
}

/** A row of segment buttons. */
@Composable
private fun <T> Segments(options: List<Pair<T, String>>, selected: T, onSelect: (T) -> Unit) {
    Row(
        modifier = Modifier
            .padding(vertical = 6.dp)
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(Glass.Surface)
            .padding(2.dp),
    ) {
        options.forEach { (value, label) ->
            val on = value == selected
            Text(
                text = label,
                fontSize = 13.sp,
                fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal,
                color = if (on) Color.Black else Color.White,
                maxLines = 1,
                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(8.dp))
                    .background(if (on) Color.White else Color.Transparent)
                    .clickable { onSelect(value) }
                    .padding(vertical = 8.dp),
            )
        }
    }
}

private val SpeedPresets = listOf(0.5f, 0.75f, 1f, 1.25f, 1.5f, 1.75f, 2f)
private const val MIN_RATE = 0.25f
private const val MAX_RATE = 3f

/** One 0.1 step from [rate], on the 0.1 grid (1.25 goes to 1.3 or 1.2). */
internal fun stepRate(rate: Float, direction: Int): Float {
    val tenths = rate * 10
    val next = if (direction > 0) kotlin.math.floor(tenths + 1e-3f) + 1 else kotlin.math.ceil(tenths - 1e-3f) - 1
    return (next / 10f).coerceIn(MIN_RATE, MAX_RATE)
}

@Composable
private fun SpeedStep(label: String, enabled: Boolean, onClick: () -> Unit) {
    Text(
        text = label,
        fontSize = 17.sp,
        fontWeight = FontWeight.SemiBold,
        color = Color.White.copy(alpha = if (enabled) 1f else 0.35f),
        modifier = Modifier
            .clip(RoundedCornerShape(50))
            .background(Color.White.copy(alpha = 0.12f))
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 18.dp, vertical = 10.dp),
    )
}

/** iOS `PlayerSpeedPanel`: the rate large, preset capsules, a fine slider and the long-press hint. */
private fun LazyListScope.speedItems(state: PlayerState, actions: PlayerSheetActions) {
    item {
        Column(
            Modifier.fillMaxWidth().padding(top = 8.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            // ±0.1 steps; on TV these are what the remote reaches first.
            Row(
                horizontalArrangement = Arrangement.spacedBy(20.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                SpeedStep("−0.1", enabled = state.rate > MIN_RATE) { actions.setRate(stepRate(state.rate, -1)) }
                Text("${formatRate(state.rate)}×", fontSize = 34.sp, fontWeight = FontWeight.Bold, color = Color.White)
                SpeedStep("+0.1", enabled = state.rate < MAX_RATE) { actions.setRate(stepRate(state.rate, 1)) }
            }
            androidx.compose.foundation.layout.FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
                maxItemsInEachRow = 4,
                modifier = Modifier.fillMaxWidth(),
            ) {
                SpeedPresets.forEach { rate ->
                    Text(
                        text = "${formatRate(rate)}×",
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = Color.White,
                        textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(50))
                            .background(Color.White.copy(alpha = if (state.rate == rate) 0.3f else 0.08f))
                            .clickable { actions.setRate(rate) }
                            .padding(vertical = 10.dp),
                    )
                }
            }
            Slider(
                value = state.rate,
                onValueChange = { actions.setRate((it * 20).roundToInt() / 20f) },
                valueRange = MIN_RATE..MAX_RATE,
                colors = glassSlider(),
            )
            Text(
                stringResource(MR.strings.player_speed_hint),
                fontSize = 12.sp,
                color = Color.White.copy(alpha = 0.6f),
            )
        }
    }
}

private fun LazyListScope.qualityItems(state: PlayerState, actions: PlayerSheetActions) {
    header { stringResource(MR.strings.player_quality) }
    item {
        CheckRow(
            title = state.playingHeight?.takeIf { state.selectedQuality == null }
                ?.let { stringResource(MR.strings.player_auto_playing, "${it}p") }
                ?: stringResource(MR.strings.player_auto),
            selected = state.selectedQuality == null,
        ) {
            actions.selectQuality(null)
            actions.close()
        }
    }
    state.qualities.forEach { option ->
        item {
            CheckRow(
                title = option.label,
                subtitle = option.bitrate.takeIf { it > 0 }?.let { "%.1f Mbps".format(it / 1_000_000f) },
                selected = state.selectedQuality == option.height,
            ) {
                actions.selectQuality(option.height)
                actions.close()
            }
        }
    }
    if (state.qualities.size <= 1) note { stringResource(MR.strings.player_no_qualities) }
}

@Composable
private fun kindLabel(kind: StreamKind): String = when (kind) {
    StreamKind.SUB -> stringResource(MR.strings.player_sub)
    StreamKind.DUB -> stringResource(MR.strings.player_dub)
    StreamKind.RAW -> stringResource(MR.strings.player_raw)
    StreamKind.UNKNOWN -> "?"
}

private fun LazyListScope.sourceItems(state: PlayerState, picker: StreamPickerState, actions: PlayerSheetActions) {
    if (state.availableKinds.size > 1) {
        header { stringResource(MR.strings.player_version) }
        item {
            Segments(
                options = state.availableKinds.map { it to kindLabel(it) },
                selected = state.kind ?: state.availableKinds.first(),
            ) {
                actions.switchKind(it)
                actions.close()
            }
        }
    }
    // Grouped by add-on or server as in the source picker: web streams, then TorBox, then torrents; collapsed to the
    // best few with filters and a Best match (docs/stream-picker.md), as a list of thousands would clog the sheet.
    val groups = StreamGroups.indexed(state.streams).map { (name, indices) ->
        StreamGroups.Server(name.orEmpty(), indices.map(state.streams::get))
    }
    val select: (MediaStream) -> Unit = { stream ->
        val index = state.streams.indexOfFirst { it === stream }
        if (index >= 0) {
            actions.selectStream(index)
            actions.close()
        }
    }
    val sourceRow: @Composable (MediaStream) -> Unit = { stream ->
        val active = isPlaying(stream, state.activeStream)
        Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Color.White.copy(alpha = 0.06f))) {
            SourceRow(stream = stream, active = active, failed = !active && stream.url in state.triedStreams) {
                select(stream)
            }
        }
    }
    val facets = StreamPicker.facets(state.streams, anime = state.availableKinds.size > 1)
    if (!facets.isEmpty) {
        item(key = "sources:chips") {
            StreamFilterChips(facets, picker, contentPadding = PaddingValues(0.dp), labelColor = Color.White)
        }
    }
    val best = bestOf(groups, picker, state.kind)
    streamPickerItems(
        groups = groups,
        state = picker,
        best = best?.first,
        bestProvider = best?.second,
        keyPrefix = "sources",
        bestRow = { stream, provider ->
            Column {
                SheetLabel(stringResource(MR.strings.stream_picker_best_match, provider.ifEmpty { serverOne() }))
                sourceRow(stream)
            }
        },
        header = { server ->
            StreamGroupHeader(
                name = server.name.ifEmpty { serverOne() },
                logo = rememberAddonLogos()[server.name],
                qualities = server.qualities,
            )
        },
        row = { _, stream -> sourceRow(stream) },
        toggle = { label, onClick ->
            Text(
                text = label,
                fontSize = 15.sp,
                color = Color.White,
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .clickable(onClick = onClick)
                    .padding(horizontal = 14.dp, vertical = 8.dp),
            )
        },
        note = { text -> Text(text, fontSize = 13.sp, color = Color.White.copy(alpha = 0.6f)) },
    )
    if (state.searching.isNotEmpty()) {
        note { stringResource(MR.strings.media_still_searching, state.searching.joinToString(", ")) }
    } else if (state.streams.isEmpty()) {
        note { stringResource(MR.strings.player_no_streams) }
    }
    if (state.sourceChoices.isNotEmpty()) {
        header { stringResource(MR.strings.player_switch_source) }
        state.sourceChoices.forEach { choice ->
            item {
                CheckRow(
                    title = choice.name,
                    subtitle = if (choice.key == state.switchingSource) {
                        stringResource(MR.strings.media_watch_switching, choice.name)
                    } else {
                        null
                    },
                    selected = choice.key == state.currentSource,
                ) { actions.switchSource(choice.key) }
            }
        }
    }
}

/** A listed torrent stays marked once it started (the player plays it from its loopback or TorBox URL). */
private fun isPlaying(stream: MediaStream, playing: MediaStream?): Boolean {
    if (playing == null) return false
    if (stream.url == playing.url) return true
    val listed = stream.offerTorrent ?: return false
    val started = playing.offerTorrent ?: return false
    return listed.infoHash == started.infoHash && listed.fileIdx == started.fileIdx &&
        (stream.debrid != null) == (playing.debrid != null)
}

/** A group's header: the add-on's logo, its name and qualities. */
@Composable
private fun StreamGroupHeader(name: String, logo: String?, qualities: String?) {
    Row(Modifier.fillMaxWidth().padding(top = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        if (logo != null) {
            AsyncImage(
                model = logo,
                contentDescription = null,
                modifier = Modifier.size(20.dp).clip(RoundedCornerShape(5.dp)),
            )
            Spacer(Modifier.width(8.dp))
        }
        Text(
            text = name.uppercase(),
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            color = Color.White.copy(alpha = 0.55f),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f, fill = false),
        )
        if (qualities != null) {
            Text(
                text = "  ·  $qualities",
                fontSize = 12.sp,
                color = Color.White.copy(alpha = 0.4f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

/** One stream in the Sources sheet: quality and chips, facts, release name; the playing one marked. */
@Composable
private fun SourceRow(stream: MediaStream, active: Boolean, failed: Boolean, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(if (active) Color.White.copy(alpha = 0.1f) else Color.Transparent)
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        StreamRowText(
            stream = stream,
            primary = if (failed) Color.White.copy(alpha = 0.55f) else Color.White,
            secondary = Color.White.copy(alpha = 0.55f),
            failed = failed,
            selected = active,
            modifier = Modifier.weight(1f),
        )
        if (active) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(start = 10.dp)) {
                Icon(MaterialSymbols.RoundedFilled.CheckCircle, contentDescription = null, tint = Color.White)
                Text(stringResource(MR.strings.player_playing), fontSize = 11.sp, color = Color.White)
            }
        }
    }
}

private fun LazyListScope.audioSubItems(state: PlayerState, actions: PlayerSheetActions) {
    // The Sub / Dub quick switch: changes the audio track or the stream, and the title's choice.
    if (StreamKind.SUB in state.availableKinds && StreamKind.DUB in state.availableKinds) {
        header { stringResource(MR.strings.player_sub_dub) }
        item {
            Segments(
                options = listOf(StreamKind.SUB, StreamKind.DUB).map { it to kindLabel(it) },
                selected = state.kind ?: StreamKind.SUB,
            ) { actions.switchKind(it) }
        }
    }
    header { stringResource(MR.strings.player_audio) }
    if (state.audioTracks.size <= 1) {
        note { stringResource(MR.strings.player_no_audio) }
    } else {
        state.audioTracks.forEach { track ->
            item { CheckRow(track.label, selected = track.id == state.selectedAudio) { actions.selectAudio(track.id) } }
        }
    }
    subtitleItems(state, actions)
}

/**
 * The subtitle panel, as on iOS: Off, then the tracks grouped by where they come from (Embedded, From the stream,
 * Online, Custom) with their language flag, the search and "Load file" buttons in their group, then Timing and
 * Appearance.
 */
private fun LazyListScope.subtitleItems(state: PlayerState, actions: PlayerSheetActions) {
    header { stringResource(MR.strings.player_subtitles) }
    item {
        CheckRow(stringResource(MR.strings.player_subtitles_off), selected = state.selectedSubtitle < 0) {
            actions.selectSubtitle(-1)
        }
    }
    val indexed = state.subtitles.withIndex().toList()
    fun group(vararg origins: SubtitleOrigin) = indexed.filter { it.value.origin in origins }
    fun LazyListScope.tracks(list: List<IndexedValue<SubtitleOption>>) = list.forEach { (index, option) ->
        item {
            CheckRow(
                title = subtitleTitle(option),
                subtitle = when (option.origin) {
                    SubtitleOrigin.OPENSUBTITLES -> "OpenSubtitles"
                    SubtitleOrigin.SUBTITLECAT -> "SubtitleCat"
                    else -> null
                },
                selected = index == state.selectedSubtitle,
            ) { actions.selectSubtitle(index) }
        }
    }

    // The chosen "Subtitle languages" list the file's and the stream's tracks too; those without a language go under
    // Other (docs/subtitle-languages.md).
    val chosen = state.subtitleLanguages.isNotEmpty()
    val hidden = SubtitleLanguageFilter.hidden(
        state.subtitles.map { it.ref.lang },
        state.selectedSubtitle,
        state.subtitleLanguages,
        chosen = chosen,
        all = state.allSubtitleLanguages,
    )
    fun listed(origin: SubtitleOrigin) = group(origin).filter { it.index !in hidden }
    fun known(list: List<IndexedValue<SubtitleOption>>) =
        list.filter { !chosen || SubtitleLanguageFilter.isLanguage(it.value.ref.lang) }
    val embeddedAll = listed(SubtitleOrigin.EMBEDDED)
    val fromStreamAll = listed(SubtitleOrigin.SOURCE)
    val embedded = known(embeddedAll)
    val fromStream = known(fromStreamAll)
    val other = (embeddedAll - embedded.toSet()) + (fromStreamAll - fromStream.toSet())
    val hiddenTracks = hidden.count { state.subtitles.getOrNull(it)?.origin in TRACK_ORIGINS }
    if (embedded.isNotEmpty()) {
        header { stringResource(MR.strings.player_subtitles_embedded) }
        tracks(embedded)
    }
    if (fromStream.isNotEmpty()) {
        header { stringResource(MR.strings.player_subtitles_from_stream) }
        tracks(fromStream)
    }
    if (other.isNotEmpty()) {
        header { stringResource(MR.strings.player_subtitles_other) }
        tracks(other)
    }
    if (embeddedAll.isEmpty() && fromStreamAll.isEmpty() && hiddenTracks == 0) {
        note { stringResource(MR.strings.player_no_subtitles) }
    }

    header { stringResource(MR.strings.player_subtitles_online) }
    tracks(group(SubtitleOrigin.OPENSUBTITLES, SubtitleOrigin.SUBTITLECAT))
    when (state.openSubtitles) {
        OpenSubtitlesStatus.UNAVAILABLE, OpenSubtitlesStatus.LOADED -> Unit
        OpenSubtitlesStatus.IDLE -> item {
            PanelButton(
                stringResource(MR.strings.player_search_opensubtitles),
                MaterialSymbols.Rounded.Search,
                onClick = actions.searchOpenSubtitles,
            )
        }
        OpenSubtitlesStatus.LOADING -> note { stringResource(MR.strings.player_opensubtitles_loading) }
        OpenSubtitlesStatus.EMPTY -> note { stringResource(MR.strings.player_opensubtitles_empty) }
    }
    val cat = state.subtitleCat
    if (actions.searchSubtitleCat != null) {
        when (cat.status) {
            OpenSubtitlesStatus.UNAVAILABLE -> Unit
            OpenSubtitlesStatus.IDLE -> item {
                PanelButton(
                    stringResource(MR.strings.player_search_subtitlecat),
                    MaterialSymbols.Rounded.Search,
                    onClick = actions.searchSubtitleCat,
                )
            }
            OpenSubtitlesStatus.LOADING -> note { stringResource(MR.strings.player_subtitlecat_loading) }
            OpenSubtitlesStatus.EMPTY -> note { stringResource(MR.strings.player_subtitlecat_empty) }
            OpenSubtitlesStatus.LOADED -> cat.releases.filter { it.url !in cat.opened }.forEach { release ->
                item {
                    val count = release.languages
                    CheckRow(
                        title = release.title,
                        subtitle = if (cat.opening == release.url) {
                            stringResource(MR.strings.player_subtitlecat_opening)
                        } else {
                            listOfNotNull(
                                "SubtitleCat",
                                count?.let { pluralStringResource(MR.plurals.player_subtitle_languages, it, it) },
                                release.size,
                            ).joinToString(" · ")
                        },
                        selected = false,
                        enabled = cat.opening == null,
                    ) { actions.openSubtitleCatRelease(release) }
                }
            }
        }
    }
    val hiddenCount = state.hiddenOnlineSubtitles + hiddenTracks
    if (hiddenCount > 0 || state.allSubtitleLanguages) {
        item {
            SwitchRow(
                title = stringResource(MR.strings.player_all_subtitle_languages),
                checked = state.allSubtitleLanguages,
                onChange = actions.setAllSubtitleLanguages,
            )
        }
        if (!state.allSubtitleLanguages) {
            note {
                pluralStringResource(MR.plurals.player_subtitles_hidden_languages, hiddenCount, hiddenCount)
            }
        }
    }

    header { stringResource(MR.strings.player_subtitles_custom) }
    tracks(group(SubtitleOrigin.CUSTOM))
    item {
        PanelButton(
            stringResource(MR.strings.player_load_subtitle_file),
            MaterialSymbols.Rounded.Folder,
            subtitle = stringResource(MR.strings.player_load_subtitle_file_hint),
            onClick = actions.loadSubtitleFile,
        )
    }

    if (state.selectedSubtitle >= 0) {
        header { stringResource(MR.strings.player_subtitles_timing) }
        item {
            Column(Modifier.padding(vertical = 4.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    val seconds = state.subtitleDelayMs / 1000f
                    Text(
                        stringResource(MR.strings.player_subtitle_delay, "%+.1f s".format(seconds)),
                        modifier = Modifier.weight(1f),
                    )
                    TextAction(stringResource(MR.strings.player_reset), actions.resetSubtitleTiming)
                }
                Slider(
                    value = state.subtitleDelayMs.toFloat().coerceIn(-10_000f, 10_000f),
                    onValueChange = { actions.setSubtitleDelay((it / 100f).roundToLong() * 100) },
                    valueRange = -10_000f..10_000f,
                    colors = glassSlider(),
                )
            }
        }
        val embeddedSelected = state.subtitles.getOrNull(state.selectedSubtitle)?.origin == SubtitleOrigin.EMBEDDED
        if (!embeddedSelected) {
            item {
                CheckRow(
                    title = stringResource(MR.strings.player_subtitle_sync),
                    subtitle = stringResource(MR.strings.player_subtitle_sync_summary),
                    selected = false,
                ) {
                    actions.startSubtitleSync()
                    actions.close()
                }
            }
        }
    }
    header { stringResource(MR.strings.player_subtitles_appearance) }
    item {
        CheckRow(stringResource(MR.strings.player_subtitle_style), selected = false) {
            actions.open(PlayerSheet.SUBTITLE_STYLE)
        }
    }
}

private val TRACK_ORIGINS = setOf(SubtitleOrigin.EMBEDDED, SubtitleOrigin.SOURCE)

/** "🇯🇵 Japanese": the language's flag before the track's name, when its language has one. */
private fun subtitleTitle(option: SubtitleOption): String {
    val flag = MediaLanguage.flag(option.ref.lang) ?: return option.label
    return "$flag  ${option.label}"
}

/** A tinted action in a panel group (search a provider, load a file). */
@Composable
private fun PanelButton(
    title: String,
    icon: ImageVector,
    subtitle: String? = null,
    onClick: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .border(1.dp, Color.White.copy(alpha = 0.18f), RoundedCornerShape(12.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, tint = Color.White, modifier = Modifier.size(20.dp))
        Column(Modifier.padding(start = 12.dp).weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            if (subtitle != null) {
                Text(subtitle, fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f), maxLines = 1)
            }
        }
    }
}

@Composable
private fun TextAction(text: String, onClick: () -> Unit) {
    Text(
        text = text,
        color = Color.White,
        fontWeight = FontWeight.SemiBold,
        modifier = Modifier
            .clip(RoundedCornerShape(8.dp))
            .clickable(onClick = onClick)
            .padding(8.dp),
    )
}

@Composable
private fun glassSlider() = SliderDefaults.colors(
    thumbColor = Color.White,
    activeTrackColor = Color.White,
    inactiveTrackColor = Color.White.copy(alpha = 0.2f),
)

/** iOS `PlayerEpisodeRow`: still, "E5" (accent when playing), filler badge, title and the watched check. */
@Composable
fun EpisodeRow(
    episode: PlayerEpisode,
    fallbackStill: String?,
    current: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val primary = androidx.compose.material3.MaterialTheme.colorScheme.primary
    Row(
        modifier = modifier
            .fillMaxWidth()
            .alpha(if (episode.seen && !current) 0.7f else 1f)
            .clip(RoundedCornerShape(12.dp))
            .background(Color.White.copy(alpha = if (current) 0.12f else 0f))
            .clickable(onClick = onClick)
            .padding(6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        EpisodeStill(episode, fallbackStill, Modifier.width(120.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = shortLabel(episode),
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Bold,
                    color = if (current) primary else Color.White.copy(alpha = 0.7f),
                )
                if (episode.filler) {
                    Text(
                        text = stringResource(MR.strings.player_filler).uppercase(),
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Bold,
                        color = Color.White,
                        modifier = Modifier
                            .clip(RoundedCornerShape(50))
                            .background(Color(0xFFFF9F0A).copy(alpha = 0.8f))
                            .padding(horizontal = 5.dp, vertical = 1.dp),
                    )
                }
                if (current) {
                    Icon(
                        MaterialSymbols.Rounded.GraphicEq,
                        contentDescription = stringResource(MR.strings.player_playing),
                        tint = primary,
                        modifier = Modifier.size(14.dp),
                    )
                }
            }
            Text(
                text = episode.title?.takeIf { it.isNotBlank() }
                    ?: stringResource(MR.strings.player_episode_title, formatNumber(episode.number)),
                fontSize = 15.sp,
                fontWeight = if (current) FontWeight.SemiBold else FontWeight.Normal,
                color = Color.White,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            EpisodeMeta(episode, current)
        }
        if (episode.seen) {
            Icon(
                MaterialSymbols.RoundedFilled.CheckCircle,
                contentDescription = stringResource(MR.strings.player_watched),
                tint = Color.White.copy(alpha = 0.6f),
                modifier = Modifier.size(22.dp),
            )
        }
    }
}

/** "Playing" on the current episode, then its runtime or the minutes left. */
@Composable
private fun EpisodeMeta(episode: PlayerEpisode, current: Boolean) {
    val runtime = EpisodePanel.runtime(episode)
    if (!current && runtime == null) return
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        if (current) {
            Badge(
                stringResource(MR.strings.player_playing),
                androidx.compose.material3.MaterialTheme.colorScheme.primary,
            )
        }
        if (runtime != null) {
            Text(
                text = stringResource(
                    if (runtime.left) MR.strings.player_minutes_left else MR.strings.player_minutes_short,
                    runtime.minutes,
                ),
                fontSize = 12.sp,
                color = Color.White.copy(alpha = 0.6f),
            )
        }
    }
}

/** "S1·E5" or "E5". */
@Composable
private fun shortLabel(episode: PlayerEpisode): String {
    val number = formatNumber(episode.number)
    return episode.season?.let { stringResource(MR.strings.player_season_episode, it, number) }
        ?: stringResource(MR.strings.player_episode_short, number)
}

@Composable
private fun Badge(text: String, color: Color) {
    Text(
        text = text,
        fontSize = 11.sp,
        fontWeight = FontWeight.SemiBold,
        color = color,
        modifier = Modifier
            .clip(RoundedCornerShape(6.dp))
            .background(color.copy(alpha = 0.18f))
            .padding(horizontal = 6.dp, vertical = 2.dp),
    )
}

private fun LazyListScope.moreItems(state: PlayerState, preferences: PlayerPreferences, actions: PlayerSheetActions) {
    header { stringResource(MR.strings.player_sleep_timer) }
    item {
        val timer = state.sleepTimer
        val selected = when {
            timer == null -> 0
            timer.endOfEpisode -> -1
            else -> -2
        }
        val options = listOf(0 to stringResource(MR.strings.player_sleep_off)) +
            SleepTimer.MINUTES.map { it to stringResource(MR.strings.player_minutes_short, it) } +
            listOf(-1 to stringResource(MR.strings.player_sleep_end_of_episode))
        androidx.compose.foundation.lazy.LazyRow(

            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            items(options.size) { i ->
                val (value, label) = options[i]
                val on = value == selected
                Text(
                    text = label,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (on) Color.Black else Color.White,
                    modifier = Modifier
                        .clip(RoundedCornerShape(50))
                        .background(if (on) Color.White else Glass.Surface)
                        .clickable {
                            when (value) {
                                0 -> actions.cancelSleepTimer()
                                -1 -> actions.setSleepEndOfEpisode()
                                else -> actions.setSleepMinutes(value)
                            }
                        }
                        .padding(horizontal = 14.dp, vertical = 8.dp),
                )
            }
        }
    }
    state.sleepRemainingMs?.let { remaining ->
        note {
            stringResource(
                MR.strings.player_sleep_in,
                eu.kanade.tachiyomi.ui.player.PlayerGestures.formatTime(remaining),
            )
        }
    }
    actions.enterPip?.let { enter ->
        item {
            CheckRow(stringResource(MR.strings.player_pip), selected = false) {
                actions.close()
                enter()
            }
        }
    }
    header { stringResource(MR.strings.player_double_tap_step) }
    item {
        val step by preferences.doubleTapSeconds.collectAsState()
        Segments(
            options = listOf(5, 10, 15, 30).map { it to stringResource(MR.strings.player_seconds, it) },
            selected = step,
            onSelect = preferences.doubleTapSeconds::set,
        )
    }
    item { Spacer(Modifier.height(8.dp)) }
    item {
        val value by preferences.autoplay.collectAsState()
        SwitchRow(stringResource(MR.strings.player_autoplay), value, preferences.autoplay::set)
    }
    item {
        val value by preferences.skipFiller.collectAsState()
        SwitchRow(stringResource(MR.strings.player_skip_filler), value, preferences.skipFiller::set)
    }
    listOf(
        preferences.skipIntro to MR.strings.player_skip_intro_mode,
        preferences.skipOutro to MR.strings.player_skip_outro_mode,
        preferences.skipRecap to MR.strings.player_skip_recap_mode,
    ).forEach { (preference, title) ->
        header { stringResource(title) }
        item {
            val value by preference.collectAsState()
            Segments(
                options = listOf(
                    SkipMode.OFF to stringResource(MR.strings.player_skip_mode_off),
                    SkipMode.BUTTON to stringResource(MR.strings.player_skip_mode_button),
                    SkipMode.AUTO to stringResource(MR.strings.player_skip_mode_auto),
                ),
                selected = value,
                onSelect = preference::set,
            )
        }
    }
    item {
        val value by preferences.volumeBoost.collectAsState()
        SwitchRow(stringResource(MR.strings.player_volume_boost), value, preferences.volumeBoost::set)
    }
    header { stringResource(MR.strings.player_resume) }
    listOf(
        ResumeBehaviour.RESUME_WITH_PILL to MR.strings.player_resume_pill,
        ResumeBehaviour.RESUME to MR.strings.player_resume_silent,
        ResumeBehaviour.START_OVER to MR.strings.player_resume_start_over,
    ).forEach { (behaviour, label) ->
        item {
            val value by preferences.resumeBehaviour.collectAsState()
            CheckRow(stringResource(label), selected = value == behaviour) {
                preferences.resumeBehaviour.set(behaviour)
            }
        }
    }
    header { stringResource(MR.strings.player_default_quality) }
    item {
        val value by preferences.defaultQuality.collectAsState()
        Segments(
            options = listOf(0, 480, 720, 1080).map {
                it to
                    if (it == 0) stringResource(MR.strings.player_auto) else "${it}p"
            },
            selected = value,
            onSelect = preferences.defaultQuality::set,
        )
    }
}

@Composable
private fun serverOne() = stringResource(MR.strings.media_server_n, 1)

@Composable
private fun SheetLabel(text: String) {
    Text(
        text = text.uppercase(),
        fontSize = 12.sp,
        fontWeight = FontWeight.SemiBold,
        color = Color.White.copy(alpha = 0.55f),
        modifier = Modifier.fillMaxWidth().padding(top = 14.dp, bottom = 6.dp),
    )
}
