package eu.kanade.tachiyomi.ui.player

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Gesture maths for the player, kept apart from Compose so it can be unit tested. */
object PlayerGestures {
    /** Taps closer together than this on the same zone are a burst (a double tap, a triple tap...). */
    const val BURST_WINDOW_MS = 300L

    /** Rapid seek taps are applied as one jump once tapping settles for this long. */
    const val SEEK_SETTLE_MS = 350L

    /** The seek ripple and running total stay up this long after the last tap. */
    const val SEEK_LABEL_MS = 800L

    /** A horizontal drag across the whole width moves this far (less for short episodes). */
    const val SCRUB_FULL_WIDTH_MS = 90_000L

    /** A vertical drag of this fraction of the height moves a level from 0 to 1. */
    const val LEVEL_DRAG_FRACTION = 0.8f

    const val MIN_ZOOM = 1f
    const val MAX_ZOOM = 4f

    const val LONG_PRESS_SPEED = 2f

    enum class Zone { LEFT, CENTER, RIGHT }

    /** Left and right thirds seek on a double tap; the middle toggles the controls. */
    fun zone(x: Float, width: Float): Zone = when {
        width <= 0f -> Zone.CENTER
        x < width / 3f -> Zone.LEFT
        x > width * 2f / 3f -> Zone.RIGHT
        else -> Zone.CENTER
    }

    /** New brightness or volume after a vertical drag of [dragPx] (negative is up) from [start]. */
    fun level(start: Float, dragPx: Float, heightPx: Float, max: Float = 1f, min: Float = 0f): Float {
        if (heightPx <= 0f) return start.coerceIn(min, max)
        val delta = -dragPx / (heightPx * LEVEL_DRAG_FRACTION) * max(1f, max)
        return (start + delta).coerceIn(min, max)
    }

    /** Scrub target for a horizontal drag of [dragPx] from [startMs]: clamped to the episode. */
    fun scrubTarget(startMs: Long, dragPx: Float, widthPx: Float, durationMs: Long): Long {
        if (widthPx <= 0f) return startMs
        val span = if (durationMs > 0) min(SCRUB_FULL_WIDTH_MS, durationMs) else SCRUB_FULL_WIDTH_MS
        val target = startMs + (dragPx / widthPx * span).toLong()
        return if (durationMs > 0) target.coerceIn(0, durationMs) else max(0, target)
    }

    fun clampZoom(zoom: Float): Float = zoom.coerceIn(MIN_ZOOM, MAX_ZOOM)

    /**
     * The size to lay the video surface out at inside a container. Fit letterboxes, Fill crops to cover, Stretch
     * ignores the aspect ratio; [zoom] then scales the result (the surface is resized, not transformed, so it stays
     * sharp). Unknown video size behaves as Stretch.
     */
    fun videoSize(
        containerWidth: Int,
        containerHeight: Int,
        videoWidth: Int,
        videoHeight: Int,
        fit: PlayerFit,
        zoom: Float = 1f,
    ): Pair<Int, Int> {
        if (containerWidth <= 0 || containerHeight <= 0) return 0 to 0
        val (width, height) = if (videoWidth <= 0 || videoHeight <= 0 || fit == PlayerFit.STRETCH) {
            containerWidth.toFloat() to containerHeight.toFloat()
        } else {
            val videoAspect = videoWidth.toFloat() / videoHeight
            val containerAspect = containerWidth.toFloat() / containerHeight
            val widthBound = (fit == PlayerFit.FIT) == (videoAspect > containerAspect)
            if (widthBound) {
                containerWidth.toFloat() to containerWidth / videoAspect
            } else {
                containerHeight * videoAspect to containerHeight.toFloat()
            }
        }
        val scale = clampZoom(zoom)
        return (width * scale).roundToInt() to (height * scale).roundToInt()
    }

    /** PiP aspect ratio, clamped to what Android accepts (between 1:2.39 and 2.39:1). */
    fun pipAspect(videoWidth: Int, videoHeight: Int): Pair<Int, Int> {
        if (videoWidth <= 0 || videoHeight <= 0) return 16 to 9
        val ratio = videoWidth.toFloat() / videoHeight
        return when {
            ratio > 2.39f -> 239 to 100
            ratio < 1 / 2.39f -> 100 to 239
            else -> videoWidth to videoHeight
        }
    }

    /** "1:05:09", "4:07", "-0:12". */
    fun formatTime(ms: Long): String {
        val sign = if (ms < 0) "-" else ""
        val total = abs(ms) / 1000
        val h = total / 3600
        val m = total % 3600 / 60
        val s = total % 60
        return if (h > 0) {
            "$sign$h:${m.toString().padStart(2, '0')}:${s.toString().padStart(2, '0')}"
        } else {
            "$sign$m:${s.toString().padStart(2, '0')}"
        }
    }
}

/**
 * Tap bursts on the three zones. A single tap on a side hides visible controls at once, or shows hidden ones only
 * after the burst window (so a double tap doesn't flash them). The second and later taps on the same side seek.
 */
class TapTracker(private val windowMs: Long = PlayerGestures.BURST_WINDOW_MS) {
    enum class Action {
        TOGGLE_CONTROLS,
        HIDE_CONTROLS,

        /** Show the controls after the window unless another tap arrives. */
        SHOW_CONTROLS_LATER,
        SEEK,
    }

    private var lastAt = Long.MIN_VALUE
    private var lastZone: PlayerGestures.Zone? = null
    private var count = 0

    fun tap(zone: PlayerGestures.Zone, nowMs: Long, controlsVisible: Boolean): Action {
        val chained = lastZone == zone && lastAt != Long.MIN_VALUE && nowMs - lastAt < windowMs
        count = if (chained) count + 1 else 1
        lastAt = nowMs
        lastZone = zone
        return when {
            zone == PlayerGestures.Zone.CENTER -> Action.TOGGLE_CONTROLS
            count >= 2 -> Action.SEEK
            controlsVisible -> Action.HIDE_CONTROLS
            else -> Action.SHOW_CONTROLS_LATER
        }
    }
}

/**
 * Stacked double-tap seeking: each tap adds a step (−10, −20, −30 s...) to a running total shown on that side, and
 * the jump is applied once, after tapping settles. Switching sides applies what was pending first.
 */
class SeekAccumulator(private val stepSeconds: Int) {
    /** −1 rewind, +1 forward, 0 idle. */
    var side: Int = 0
        private set

    /** Seconds shown in the ripple for the current burst. */
    var totalSeconds: Int = 0
        private set

    private var pendingSeconds = 0

    /** Adds a step towards [direction] and returns seconds to apply right away (from a side switch), usually 0. */
    fun add(direction: Int): Int {
        var flushed = 0
        if (side != 0 && side != direction) {
            flushed = flush()
            totalSeconds = 0
        }
        side = direction
        totalSeconds += stepSeconds
        pendingSeconds += direction * stepSeconds
        return flushed
    }

    /** Signed seconds to seek now; resets the pending amount. */
    fun flush(): Int = pendingSeconds.also { pendingSeconds = 0 }

    /** Hides the ripple. */
    fun clearLabel() {
        side = 0
        totalSeconds = 0
    }
}
