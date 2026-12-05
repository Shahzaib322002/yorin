package eu.kanade.presentation.player

import android.text.format.Formatter
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import eu.kanade.tachiyomi.ui.player.PlayerEpisode
import eu.kanade.tachiyomi.ui.player.PlayerFit
import eu.kanade.tachiyomi.ui.player.PlayerGestures
import eu.kanade.tachiyomi.ui.player.PlayerPhase
import eu.kanade.tachiyomi.ui.player.PlayerPosition
import eu.kanade.tachiyomi.ui.player.PlayerState
import mihon.feature.media.core.SkipSegment
import mihon.feature.media.torrent.TorrentStatus
import mihon.feature.titles.displayTitle
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.AspectRatio
import mihon.icons.materialsymbols.rounded.Bedtime
import mihon.icons.materialsymbols.rounded.CropFree
import mihon.icons.materialsymbols.rounded.FitScreen
import mihon.icons.materialsymbols.rounded.Fullscreen
import mihon.icons.materialsymbols.rounded.FullscreenExit
import mihon.icons.materialsymbols.rounded.KeyboardArrowDown
import mihon.icons.materialsymbols.rounded.KeyboardArrowLeft
import mihon.icons.materialsymbols.rounded.LockOpenRight
import mihon.icons.materialsymbols.rounded.PictureInPictureAlt
import mihon.icons.materialsymbols.rounded.Replay
import mihon.icons.materialsymbols.rounded.Settings
import mihon.icons.materialsymbols.rounded.Speed
import mihon.icons.materialsymbols.rounded.Storage
import mihon.icons.materialsymbols.rounded.Subtitles
import mihon.icons.materialsymbols.rounded.Tune
import mihon.icons.materialsymbols.rounded.VideoLibrary
import mihon.icons.materialsymbols.roundedfilled.Pause
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import mihon.icons.materialsymbols.roundedfilled.SkipNext
import mihon.icons.materialsymbols.roundedfilled.SkipPrevious
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

enum class PlayerSheet { SPEED, AUDIO_SUBS, SUBTITLE_STYLE, QUALITY, SOURCES, EPISODES, MORE }

/** The iOS player's control fill: white at 14% on whatever is behind. */
val ControlFill = Color.White.copy(alpha = 0.14f)

/**
 * The reader's dark glass from the iOS app (frosted material plus a dark tint, hairline edge). Compose has no
 * backdrop blur over a SurfaceView, so the material is a translucent near-black that lands on the same shade.
 */
fun Modifier.readerGlass(shape: Shape, tint: Float = 0.5f): Modifier = this
    .clip(shape)
    .background(Color(0xFF1A1A1E).copy(alpha = 0.55f + tint * 0.4f))
    .border(0.5.dp, Color.White.copy(alpha = 0.12f), shape)

/** "S1·E5 · Name", "E5 · Name" or "E5". */
@Composable
fun episodeLine(episode: PlayerEpisode?): String {
    episode ?: return ""
    val number = formatNumber(episode.number)
    val code = episode.season?.let { stringResource(MR.strings.player_season_episode, it, number) }
        ?: stringResource(MR.strings.player_episode_short, number)
    return listOfNotNull(code, episode.title?.takeIf { it.isNotBlank() }).joinToString(" · ")
}

fun formatNumber(number: Double): String =
    if (number == Math.floor(number)) number.toLong().toString() else number.toString()

/** iOS `ReaderControl`: a white symbol on a 40 dp light disc. */
@Composable
fun RoundControl(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    tint: Color = Color.White,
) {
    Box(
        modifier = modifier
            .size(40.dp)
            .clip(CircleShape)
            .background(ControlFill)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(21.dp))
    }
}

/** iOS `ReaderControlLabel`: icon and caption in a light capsule. */
@Composable
fun ControlLabel(
    icon: ImageVector,
    title: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    showTitle: Boolean = true,
) {
    Row(
        modifier = modifier
            .clip(RoundedCornerShape(50))
            .background(ControlFill)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = title }
            .padding(horizontal = 14.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(icon, contentDescription = null, tint = Color.White, modifier = Modifier.size(19.dp))
        if (showTitle) Text(title, color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.Medium, maxLines = 1)
    }
}

/** Desktop's P2P chip for a playing torrent: peers, speed and how much of the file is here. */
@Composable
fun TorrentChip(status: TorrentStatus, fontSize: TextUnit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val text = when (status.phase) {
        TorrentStatus.Phase.FINDING_PEERS -> stringResource(MR.strings.torrent_chip_finding)
        TorrentStatus.Phase.STREAMING -> stringResource(
            MR.strings.torrent_chip_streaming,
            status.peers,
            Formatter.formatShortFileSize(context, status.downBps),
            (status.downloaded * 100).toInt(),
        )
        TorrentStatus.Phase.COMPLETE -> stringResource(MR.strings.torrent_chip_complete)
        TorrentStatus.Phase.PAUSED -> stringResource(MR.strings.torrent_chip_paused)
        TorrentStatus.Phase.VPN_LOST -> stringResource(MR.strings.torrent_chip_vpn_lost)
        TorrentStatus.Phase.FAILED, TorrentStatus.Phase.CLOSED -> stringResource(MR.strings.torrent_chip_failed)
    }
    Text(
        text = text,
        color = Color.White,
        fontSize = fontSize,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = modifier
            .padding(top = 2.dp)
            .clip(RoundedCornerShape(50))
            .background(ControlFill)
            .padding(horizontal = 8.dp, vertical = 2.dp),
    )
}

/** The controls' single soft scrim: darker at the top and bottom, a light wash in the middle. */
val ControlsScrim = Brush.verticalGradient(
    0f to Color.Black.copy(alpha = 0.65f),
    0.3f to Color.Black.copy(alpha = 0.15f),
    0.65f to Color.Black.copy(alpha = 0.15f),
    1f to Color.Black.copy(alpha = 0.75f),
)

/** Close, the two-line title, then PiP, lock (fullscreen only) and settings. */
@Composable
fun PlayerTopBar(
    state: PlayerState,
    fullscreen: Boolean,
    onBack: () -> Unit,
    onLock: () -> Unit,
    onSettings: () -> Unit,
    onPip: (() -> Unit)?,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            // Taps between buttons must not reach the gesture layer underneath.
            .pointerInput(Unit) {},
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        RoundControl(
            if (fullscreen) MaterialSymbols.Rounded.KeyboardArrowLeft else MaterialSymbols.Rounded.KeyboardArrowDown,
            stringResource(MR.strings.player_back),
            onBack,
        )
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(
                text = displayTitle(state.title, state.titleKind),
                color = Color.White,
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            val line = if (state.single) "" else episodeLine(state.episode)
            if (line.isNotEmpty()) {
                Text(
                    text = line,
                    fontSize = 12.sp,
                    color = Color.White.copy(alpha = 0.75f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            state.torrent?.let { TorrentChip(it, fontSize = 11.sp) }
        }
        if (state.sleepTimer != null) {
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(50))
                    .background(ControlFill)
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(MaterialSymbols.Rounded.Bedtime, contentDescription = null, modifier = Modifier.size(16.dp))
                state.sleepRemainingMs?.let {
                    Spacer(Modifier.width(4.dp))
                    Text(
                        PlayerGestures.formatTime(it),
                        fontSize = 12.sp,
                        style = TextStyle(fontFeatureSettings = "tnum"),
                    )
                }
            }
        }
        if (onPip != null) {
            RoundControl(MaterialSymbols.Rounded.PictureInPictureAlt, stringResource(MR.strings.player_pip), onPip)
        }
        if (fullscreen) {
            RoundControl(MaterialSymbols.Rounded.LockOpenRight, stringResource(MR.strings.player_lock), onLock)
        }
        RoundControl(MaterialSymbols.Rounded.Settings, stringResource(MR.strings.player_settings), onSettings)
    }
}

/** Previous · play/pause · next, with the spinner in place of the play symbol while waiting. */
@Composable
fun PlayerCenterControls(
    state: PlayerState,
    hasNext: Boolean,
    compact: Boolean,
    onPrevious: () -> Unit,
    onTogglePlay: () -> Unit,
    onNext: () -> Unit,
    modifier: Modifier = Modifier,
    playFocus: FocusRequester? = null,
) {
    val size = if (compact) 52.dp else 64.dp
    Row(
        modifier = modifier,
        horizontalArrangement = Arrangement.spacedBy(if (compact) 44.dp else 64.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (!state.single) {
            SideButton(
                MaterialSymbols.RoundedFilled.SkipPrevious,
                stringResource(MR.strings.player_previous),
                state.hasPrevious,
                compact,
                onPrevious,
            )
        }
        Box(
            modifier = Modifier
                .size(size)
                .readerGlass(CircleShape, tint = 0.35f)
                .background(ControlFill)
                .then(if (playFocus != null) Modifier.focusRequester(playFocus) else Modifier)
                .clickable(role = Role.Button, onClick = onTogglePlay),
            contentAlignment = Alignment.Center,
        ) {
            if (state.showsSpinner) {
                CircularProgressIndicator(
                    color = Color.White,
                    strokeWidth = 3.dp,
                    modifier = Modifier.size(size * 0.5f),
                )
            } else {
                val playing = state.isPlaying
                Icon(
                    imageVector = when {
                        state.phase == PlayerPhase.ENDED -> MaterialSymbols.Rounded.Replay
                        playing -> MaterialSymbols.RoundedFilled.Pause
                        else -> MaterialSymbols.RoundedFilled.PlayArrow
                    },
                    contentDescription = stringResource(
                        if (playing) MR.strings.player_pause else MR.strings.player_play,
                    ),
                    tint = Color.White,
                    modifier = Modifier.size(size * 0.5f),
                )
            }
        }
        if (!state.single) {
            SideButton(
                MaterialSymbols.RoundedFilled.SkipNext,
                stringResource(MR.strings.player_next),
                hasNext,
                compact,
                onNext,
            )
        }
    }
}

@Composable
private fun SideButton(icon: ImageVector, label: String, enabled: Boolean, compact: Boolean, onClick: () -> Unit) {
    Box(
        modifier = Modifier
            .size(48.dp)
            .clip(CircleShape)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            icon,
            contentDescription = null,
            tint = Color.White.copy(alpha = if (enabled) 1f else 0.35f),
            modifier = Modifier.size(if (compact) 26.dp else 32.dp),
        )
    }
}

/** Elapsed, or "−remaining", in tabular digits. */
@Composable
fun PlayerTimeLabel(positionMs: Long, durationMs: Long, remaining: Boolean) {
    val text = if (remaining) {
        if (durationMs > 0) "−" + PlayerGestures.formatTime((durationMs - positionMs).coerceAtLeast(0)) else "--:--"
    } else {
        PlayerGestures.formatTime(positionMs)
    }
    Text(
        text = text,
        color = Color.White,
        fontSize = 12.sp,
        fontWeight = FontWeight.Medium,
        style = TextStyle(fontFeatureSettings = "tnum"),
        textAlign = if (remaining) TextAlign.End else TextAlign.Start,
        modifier = Modifier.widthIn(min = 44.dp),
    )
}

/**
 * Time · seek bar · remaining (and the fullscreen button in portrait), then in fullscreen the row of labelled
 * actions: Speed · Audio & Subs · Quality · Sources | Episodes · Fit · exit fullscreen.
 */
@Composable
fun PlayerBottomBar(
    state: PlayerState,
    position: PlayerPosition,
    fullscreen: Boolean,
    onSeek: (Long) -> Unit,
    onScrubbing: (Boolean) -> Unit,
    onSheet: (PlayerSheet) -> Unit,
    onCycleFit: () -> Unit,
    onToggleFullscreen: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            // Taps between buttons must not reach the gesture layer underneath.
            .pointerInput(Unit) {},
        verticalArrangement = Arrangement.spacedBy(if (fullscreen) 10.dp else 2.dp),
    ) {
        val duration = maxOf(position.durationMs, state.durationMs)
        var scrubMs by remember { mutableStateOf<Long?>(null) }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            PlayerTimeLabel(scrubMs ?: position.positionMs, duration, remaining = false)
            PlayerSeekBar(
                positionMs = position.positionMs,
                bufferedMs = position.bufferedMs,
                durationMs = duration,
                segments = state.skipSegments,
                still = state.episode?.still ?: state.artworkUrl,
                onScrub = {
                    if (scrubMs == null) onScrubbing(true)
                    scrubMs = it
                },
                onScrubEnd = { target ->
                    target?.let(onSeek)
                    scrubMs = null
                    onScrubbing(false)
                },
                modifier = Modifier.weight(1f),
            )
            PlayerTimeLabel(scrubMs ?: position.positionMs, duration, remaining = true)
            if (!fullscreen) {
                Box(
                    modifier = Modifier
                        .size(36.dp)
                        .clip(CircleShape)
                        .clickable(role = Role.Button, onClick = onToggleFullscreen),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        MaterialSymbols.Rounded.Fullscreen,
                        contentDescription = stringResource(MR.strings.player_fullscreen),
                        tint = Color.White,
                        modifier = Modifier.size(22.dp),
                    )
                }
            }
        }
        if (fullscreen) {
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                // iOS drops the captions when the row has no room for them.
                val titles = maxWidth >= 700.dp
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    ControlLabel(
                        MaterialSymbols.Rounded.Speed,
                        if (state.rate == 1f) stringResource(MR.strings.player_speed) else "${formatRate(state.rate)}×",
                        { onSheet(PlayerSheet.SPEED) },
                        showTitle = titles,
                    )
                    ControlLabel(
                        MaterialSymbols.Rounded.Subtitles,
                        stringResource(MR.strings.player_audio_subs),
                        { onSheet(PlayerSheet.AUDIO_SUBS) },
                        showTitle = titles,
                    )
                    ControlLabel(
                        MaterialSymbols.Rounded.Tune,
                        qualityLabel(state),
                        { onSheet(PlayerSheet.QUALITY) },
                        showTitle = titles,
                    )
                    ControlLabel(
                        MaterialSymbols.Rounded.Storage,
                        stringResource(MR.strings.player_sources),
                        { onSheet(PlayerSheet.SOURCES) },
                        showTitle = titles,
                    )
                    Spacer(Modifier.weight(1f))
                    if (!state.single) {
                        ControlLabel(
                            MaterialSymbols.Rounded.VideoLibrary,
                            stringResource(MR.strings.player_episodes),
                            { onSheet(PlayerSheet.EPISODES) },
                            showTitle = titles,
                        )
                    }
                    ControlLabel(fitIcon(state.fit), fitLabel(state.fit), onCycleFit, showTitle = titles)
                    RoundControl(
                        MaterialSymbols.Rounded.FullscreenExit,
                        stringResource(MR.strings.player_exit_fullscreen),
                        onToggleFullscreen,
                    )
                }
            }
        }
    }
}

fun fitIcon(fit: PlayerFit): ImageVector = when (fit) {
    PlayerFit.FIT -> MaterialSymbols.Rounded.FitScreen
    PlayerFit.FILL -> MaterialSymbols.Rounded.CropFree
    PlayerFit.STRETCH -> MaterialSymbols.Rounded.AspectRatio
}

@Composable
fun qualityLabel(state: PlayerState): String = when {
    state.selectedQuality != null -> "${state.selectedQuality}p"
    else -> stringResource(MR.strings.player_quality)
}

@Composable
fun fitLabel(fit: PlayerFit): String = stringResource(
    when (fit) {
        PlayerFit.FIT -> MR.strings.player_fit_fit
        PlayerFit.FILL -> MR.strings.player_fit_fill
        PlayerFit.STRETCH -> MR.strings.player_fit_stretch
    },
)

fun formatRate(rate: Float): String = if (rate == rate.toInt().toFloat()) rate.toInt().toString() else rate.toString()

/**
 * iOS `PlayerSeekBar`: buffered and played layers, a notch range for each skip segment, a 14 dp thumb that grows
 * while dragged, and above it the target time (with the episode still, since there are no frame thumbnails).
 */
@Composable
fun PlayerSeekBar(
    positionMs: Long,
    bufferedMs: Long,
    durationMs: Long,
    segments: List<SkipSegment>,
    still: String?,
    onScrub: (Long) -> Unit,
    onScrubEnd: (Long?) -> Unit,
    modifier: Modifier = Modifier,
) {
    var dragMs by remember { mutableStateOf<Long?>(null) }
    var widthPx by remember { mutableStateOf(1f) }
    val primary = MaterialTheme.colorScheme.primary
    fun at(x: Float): Long = if (durationMs <= 0) 0 else ((x / widthPx).coerceIn(0f, 1f) * durationMs).toLong()
    fun fraction(ms: Long) = if (durationMs <= 0) 0f else (ms.toFloat() / durationMs).coerceIn(0f, 1f)
    val shown = dragMs ?: positionMs
    BoxWithConstraints(
        modifier = modifier
            .height(28.dp)
            .onSizeChanged { widthPx = it.width.toFloat().coerceAtLeast(1f) }
            .pointerInput(durationMs) {
                detectTapGestures { offset ->
                    onScrubEnd(at(offset.x))
                }
            }
            .pointerInput(durationMs) {
                detectHorizontalDragGestures(
                    onDragStart = {
                        dragMs = at(it.x)
                        onScrub(at(it.x))
                    },
                    onDragEnd = {
                        onScrubEnd(dragMs)
                        dragMs = null
                    },
                    onDragCancel = {
                        onScrubEnd(null)
                        dragMs = null
                    },
                    onHorizontalDrag = { change, _ ->
                        change.consume()
                        dragMs = at(change.position.x)
                        onScrub(at(change.position.x))
                    },
                )
            },
        contentAlignment = Alignment.CenterStart,
    ) {
        val width = maxWidth
        Canvas(Modifier.fillMaxWidth().height(28.dp)) {
            val track = 4.dp.toPx()
            val top = (size.height - track) / 2
            val radius = CornerRadius(track / 2)
            drawRoundRect(Color.White.copy(alpha = 0.22f), Offset(0f, top), Size(size.width, track), radius)
            drawRoundRect(
                Color.White.copy(alpha = 0.4f),
                Offset(0f, top),
                Size(fraction(bufferedMs) * size.width, track),
                radius,
            )
            segments.forEach {
                val start = fraction(it.startMs) * size.width
                val end = fraction(it.endMs) * size.width
                drawRoundRect(
                    Color(0xFFFFD60A).copy(alpha = 0.55f),
                    Offset(start, top - 1.dp.toPx()),
                    Size(maxOf(end - start, 2.dp.toPx()), track + 2.dp.toPx()),
                    CornerRadius(1.dp.toPx()),
                )
            }
            drawRoundRect(primary, Offset(0f, top), Size(fraction(shown) * size.width, track), radius)
        }
        val thumb = if (dragMs == null) 14.dp else 19.dp
        Box(
            Modifier
                .offset(x = width * fraction(shown) - thumb / 2)
                .size(thumb)
                .shadow(3.dp, CircleShape)
                .background(Color.White, CircleShape),
        )
        dragMs?.let { target ->
            val bubble = 132.dp
            val x = (width * fraction(target) - bubble / 2).coerceIn(0.dp, (width - bubble).coerceAtLeast(0.dp))
            ScrubPreview(
                still = still,
                timeMs = target,
                modifier = Modifier
                    .offset(x = x, y = if (still != null) (-70).dp else (-26).dp)
                    .width(bubble),
            )
        }
    }
}
