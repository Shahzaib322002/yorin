package eu.kanade.presentation.player

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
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
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import eu.kanade.presentation.components.Glass
import eu.kanade.tachiyomi.ui.player.OpenSubtitlesStatus
import eu.kanade.tachiyomi.ui.player.PlayerEpisode
import eu.kanade.tachiyomi.ui.player.PlayerPreferences
import eu.kanade.tachiyomi.ui.player.PlayerState
import eu.kanade.tachiyomi.ui.player.ResumeBehaviour
import eu.kanade.tachiyomi.ui.player.SleepTimer
import eu.kanade.tachiyomi.ui.player.SubtitleOrigin
import mihon.feature.media.core.SkipMode
import mihon.feature.media.core.StreamKind
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Check
import mihon.icons.materialsymbols.rounded.GraphicEq
import mihon.icons.materialsymbols.roundedfilled.CheckCircle
import tachiyomi.i18n.MR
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
    if (sheet == PlayerSheet.EPISODES) {
        val index = state.episodes.indexOfFirst { it.id == state.episode?.id }
        LaunchedEffect(Unit) { if (index > 0) listState.scrollToItem(index) }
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
                PlayerSheet.SOURCES -> sourceItems(state, actions)
                PlayerSheet.AUDIO_SUBS -> audioSubItems(state, actions)
                PlayerSheet.SUBTITLE_STYLE -> item { SubtitleStyleEditor(preferences, Modifier.padding(top = 8.dp)) }
                PlayerSheet.EPISODES -> episodeItems(state.episodes, state.episode?.id, state.artworkUrl) {
                    actions.playEpisode(it)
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

private fun LazyListScope.sourceItems(state: PlayerState, actions: PlayerSheetActions) {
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
    header { stringResource(MR.strings.player_sources) }
    itemsIndexed(state.streams) { index, stream ->
        val active = stream.url == state.activeStream?.url
        val failed = !active && stream.url in state.triedStreams
        val details = listOfNotNull(
            stream.quality,
            stream.kind.takeIf { it != StreamKind.UNKNOWN }?.let { kindLabel(it) },
            stream.container.raw.uppercase(),
            if (failed) stringResource(MR.strings.player_failed_stream) else null,
        ).joinToString(" · ")
        CheckRow(
            title = stream.label ?: stream.quality ?: "#${index + 1}",
            subtitle = details,
            selected = active,
        ) {
            actions.selectStream(index)
            actions.close()
        }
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
    header { stringResource(MR.strings.player_subtitles) }
    if (state.subtitles.isEmpty()) {
        note { stringResource(MR.strings.player_no_subtitles) }
    } else {
        item {
            CheckRow(stringResource(MR.strings.player_subtitles_off), selected = state.selectedSubtitle < 0) {
                actions.selectSubtitle(-1)
            }
        }
        state.subtitles.forEachIndexed { index, option ->
            item {
                CheckRow(
                    title = option.label,
                    subtitle = when (option.origin) {
                        SubtitleOrigin.SOURCE -> null
                        SubtitleOrigin.EMBEDDED -> stringResource(MR.strings.player_subtitle_embedded)
                        SubtitleOrigin.OPENSUBTITLES -> "OpenSubtitles"
                    },
                    selected = index == state.selectedSubtitle,
                ) { actions.selectSubtitle(index) }
            }
        }
    }
    when (state.openSubtitles) {
        OpenSubtitlesStatus.UNAVAILABLE, OpenSubtitlesStatus.LOADED -> Unit
        OpenSubtitlesStatus.IDLE -> item {
            CheckRow(
                stringResource(MR.strings.player_search_opensubtitles),
                selected = false,
                onClick = actions.searchOpenSubtitles,
            )
        }
        OpenSubtitlesStatus.LOADING -> note { stringResource(MR.strings.player_opensubtitles_loading) }
        OpenSubtitlesStatus.EMPTY -> note { stringResource(MR.strings.player_opensubtitles_empty) }
    }
    if (state.selectedSubtitle >= 0) {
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
        val embedded = state.subtitles.getOrNull(state.selectedSubtitle)?.origin == SubtitleOrigin.EMBEDDED
        if (!embedded) {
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
    item {
        CheckRow(stringResource(MR.strings.player_subtitle_style), selected = false) {
            actions.open(PlayerSheet.SUBTITLE_STYLE)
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

fun LazyListScope.episodeItems(
    episodes: List<PlayerEpisode>,
    currentId: String?,
    fallbackStill: String?,
    onClick: (PlayerEpisode) -> Unit,
) {
    itemsIndexed(episodes, key = { _, it -> it.id }) { _, episode ->
        EpisodeRow(episode, fallbackStill, current = episode.id == currentId, onClick = { onClick(episode) })
    }
}

/** iOS `PlayerEpisodeRow`: still, "E5" (accent when playing), filler badge, title and the watched check. */
@Composable
fun EpisodeRow(episode: PlayerEpisode, fallbackStill: String?, current: Boolean, onClick: () -> Unit) {
    val primary = androidx.compose.material3.MaterialTheme.colorScheme.primary
    Row(
        modifier = Modifier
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
