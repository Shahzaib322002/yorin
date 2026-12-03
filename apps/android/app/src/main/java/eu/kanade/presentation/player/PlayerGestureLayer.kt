package eu.kanade.presentation.player

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalViewConfiguration
import androidx.compose.ui.unit.dp
import eu.kanade.tachiyomi.ui.player.PlayerGestures
import eu.kanade.tachiyomi.ui.player.SeekAccumulator
import eu.kanade.tachiyomi.ui.player.TapTracker
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.abs

/** What the gesture layer is showing right now, read by the overlays. */
@Stable
class GestureUiState {
    var seekSide by mutableIntStateOf(0)
    var seekTotal by mutableIntStateOf(0)
    var seekTick by mutableIntStateOf(0)

    /** "brightness" or "volume" while dragging, else null. */
    var levelKind by mutableStateOf<LevelKind?>(null)
    var level by mutableFloatStateOf(0f)
    var scrubTarget by mutableStateOf<Long?>(null)
    var scrubDelta by mutableStateOf(0L)
}

enum class LevelKind { BRIGHTNESS, VOLUME }

/** System hooks the gestures drive; the activity implements them. */
interface PlayerSystemControls {
    /** 0–1. */
    var brightness: Float

    /** 0–[maxVolume]; above 1 is the loudness boost. */
    var volume: Float
    val maxVolume: Float
}

/**
 * One raw pointer handler for the whole video: three tap zones without the 300 ms double-tap delay, stacked
 * double-tap seeks, vertical brightness (left) / volume (right), horizontal scrub, long-press 2×, pinch zoom. When
 * [locked], every tap just reveals the unlock button.
 */
@Composable
fun PlayerGestureLayer(
    ui: GestureUiState,
    locked: Boolean,
    controlsVisible: Boolean,
    stepSeconds: Int,
    positionMs: () -> Long,
    durationMs: () -> Long,
    zoom: () -> Float,
    system: PlayerSystemControls,
    onShowControls: (Boolean) -> Unit,
    onToggleControls: () -> Unit,
    onLockedTap: () -> Unit,
    onSeekBy: (Long) -> Unit,
    onSeekTo: (Long) -> Unit,
    onBoost: (Boolean) -> Unit,
    onZoom: (Float) -> Unit,
    modifier: Modifier = Modifier,
) {
    val scope = rememberCoroutineScope()
    val haptics = LocalHapticFeedback.current
    val viewConfiguration = LocalViewConfiguration.current
    val edgeBand = with(LocalDensity.current) { 48.dp.toPx() }
    val taps = remember { TapTracker() }
    val accumulator = remember(stepSeconds) { SeekAccumulator(stepSeconds) }
    var showLater by remember { mutableStateOf<Job?>(null) }
    var settleJob by remember { mutableStateOf<Job?>(null) }
    var labelJob by remember { mutableStateOf<Job?>(null) }
    val visible by rememberUpdatedState(controlsVisible)
    val isLocked by rememberUpdatedState(locked)

    fun seekTap(direction: Int) {
        haptics.performHapticFeedback(HapticFeedbackType.SegmentTick)
        val flushed = accumulator.add(direction)
        if (flushed != 0) onSeekBy(flushed * 1000L)
        ui.seekSide = accumulator.side
        ui.seekTotal = accumulator.totalSeconds
        ui.seekTick++
        settleJob?.cancel()
        settleJob = scope.launch {
            delay(PlayerGestures.SEEK_SETTLE_MS)
            val seconds = accumulator.flush()
            if (seconds != 0) onSeekBy(seconds * 1000L)
        }
        labelJob?.cancel()
        labelJob = scope.launch {
            delay(PlayerGestures.SEEK_LABEL_MS)
            accumulator.clearLabel()
            ui.seekSide = 0
            ui.seekTotal = 0
        }
    }

    Box(
        modifier = modifier
            .fillMaxSize()
            .pointerInput(stepSeconds) {
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    val start = down.position
                    val width = size.width.toFloat()
                    val height = size.height.toFloat()
                    val slop = viewConfiguration.touchSlop
                    var mode = Mode.NONE
                    var total = Offset.Zero
                    var levelStart = 0f
                    var scrubStart = 0L
                    var zoomStart = 1f
                    var pinch = 1f
                    val longPressAt = down.uptimeMillis + viewConfiguration.longPressTimeoutMillis

                    while (true) {
                        val event = if (mode == Mode.NONE) {
                            val wait = (
                                longPressAt -
                                    (currentEvent.changes.firstOrNull()?.uptimeMillis ?: down.uptimeMillis)
                                )
                                .coerceAtLeast(1)
                            withTimeoutOrNull(wait) { awaitPointerEvent(PointerEventPass.Main) }
                        } else {
                            awaitPointerEvent(PointerEventPass.Main)
                        }
                        if (event == null) {
                            // Held still past the long-press timeout.
                            if (isLocked) {
                                mode = Mode.LOCKED
                            } else {
                                mode = Mode.LONG_PRESS
                                haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                                onBoost(true)
                            }
                            continue
                        }
                        val pressed = event.changes.filter { it.pressed }
                        if (pressed.isEmpty()) break
                        if (isLocked) continue

                        if (pressed.size >= 2 && mode != Mode.LONG_PRESS) {
                            if (mode != Mode.PINCH) {
                                mode = Mode.PINCH
                                zoomStart = zoom()
                                pinch = 1f
                            }
                            pinch *= event.calculateZoom()
                            onZoom(PlayerGestures.clampZoom(zoomStart * pinch))
                            event.changes.forEach { it.consume() }
                            continue
                        }
                        val change = pressed.first()
                        total += change.positionChange()
                        when (mode) {
                            Mode.NONE -> if (total.getDistance() > slop) {
                                val vertical = abs(total.y) > abs(total.x)
                                val inEdge = start.y < edgeBand || start.y > height - edgeBand
                                mode = when {
                                    vertical && !inEdge -> {
                                        val left = start.x < width / 2
                                        ui.levelKind = if (left) LevelKind.BRIGHTNESS else LevelKind.VOLUME
                                        levelStart = if (left) system.brightness else system.volume
                                        Mode.LEVEL
                                    }
                                    vertical -> Mode.IGNORED
                                    else -> {
                                        scrubStart = positionMs()
                                        Mode.SCRUB
                                    }
                                }
                            }
                            Mode.LEVEL -> {
                                val brightness = ui.levelKind == LevelKind.BRIGHTNESS
                                val max = if (brightness) 1f else system.maxVolume
                                val value = PlayerGestures.level(levelStart, total.y, height, max = max)
                                if (brightness) system.brightness = value else system.volume = value
                                ui.level = value
                                change.consume()
                            }
                            Mode.SCRUB -> {
                                val target = PlayerGestures.scrubTarget(scrubStart, total.x, width, durationMs())
                                ui.scrubTarget = target
                                ui.scrubDelta = target - scrubStart
                                change.consume()
                            }
                            else -> Unit
                        }
                    }

                    when (mode) {
                        Mode.LOCKED -> onLockedTap()
                        Mode.NONE -> {
                            if (isLocked) {
                                onLockedTap()
                            } else {
                                val zone = PlayerGestures.zone(start.x, width)
                                showLater?.cancel()
                                when (taps.tap(zone, down.uptimeMillis, visible)) {
                                    TapTracker.Action.TOGGLE_CONTROLS -> onToggleControls()
                                    TapTracker.Action.HIDE_CONTROLS -> onShowControls(false)
                                    TapTracker.Action.SHOW_CONTROLS_LATER -> showLater = scope.launch {
                                        delay(PlayerGestures.BURST_WINDOW_MS)
                                        onShowControls(true)
                                    }
                                    TapTracker.Action.SEEK -> seekTap(if (zone == PlayerGestures.Zone.LEFT) -1 else 1)
                                }
                            }
                        }
                        Mode.LONG_PRESS -> onBoost(false)
                        Mode.SCRUB -> {
                            ui.scrubTarget?.let(onSeekTo)
                            ui.scrubTarget = null
                        }
                        Mode.LEVEL -> ui.levelKind = null
                        else -> Unit
                    }
                }
            },
    )
}

private enum class Mode { NONE, LONG_PRESS, LEVEL, SCRUB, PINCH, IGNORED, LOCKED }
