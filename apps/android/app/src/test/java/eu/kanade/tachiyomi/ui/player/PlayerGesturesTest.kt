package eu.kanade.tachiyomi.ui.player

import eu.kanade.tachiyomi.ui.player.PlayerGestures.Zone
import mihon.feature.media.core.MediaStream
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test

class PlayerGesturesTest {

    @Test
    fun `tap zones are thirds`() {
        assertEquals(Zone.LEFT, PlayerGestures.zone(10f, 900f))
        assertEquals(Zone.CENTER, PlayerGestures.zone(450f, 900f))
        assertEquals(Zone.RIGHT, PlayerGestures.zone(890f, 900f))
        assertEquals(Zone.CENTER, PlayerGestures.zone(10f, 0f))
    }

    @Test
    fun `single side tap waits, double tap seeks, centre toggles`() {
        val taps = TapTracker()
        assertEquals(TapTracker.Action.SHOW_CONTROLS_LATER, taps.tap(Zone.RIGHT, 0, controlsVisible = false))
        assertEquals(TapTracker.Action.SEEK, taps.tap(Zone.RIGHT, 200, controlsVisible = false))
        assertEquals(TapTracker.Action.SEEK, taps.tap(Zone.RIGHT, 450, controlsVisible = false))
        // Too slow: a new burst.
        assertEquals(TapTracker.Action.HIDE_CONTROLS, taps.tap(Zone.RIGHT, 900, controlsVisible = true))
        // Other side: a new burst.
        assertEquals(TapTracker.Action.SHOW_CONTROLS_LATER, taps.tap(Zone.LEFT, 1000, controlsVisible = false))
        assertEquals(TapTracker.Action.TOGGLE_CONTROLS, taps.tap(Zone.CENTER, 1100, controlsVisible = false))
        assertEquals(TapTracker.Action.TOGGLE_CONTROLS, taps.tap(Zone.CENTER, 1200, controlsVisible = true))
    }

    @Test
    fun `seek taps stack and flush once`() {
        val seek = SeekAccumulator(10)
        assertEquals(0, seek.add(1))
        assertEquals(0, seek.add(1))
        assertEquals(0, seek.add(1))
        assertEquals(30, seek.totalSeconds)
        assertEquals(30, seek.flush())
        assertEquals(0, seek.flush())
        // Still showing +30; another tap adds to the label but only 10 s to the jump.
        seek.add(1)
        assertEquals(40, seek.totalSeconds)
        assertEquals(10, seek.flush())
    }

    @Test
    fun `switching sides applies the pending seek first`() {
        val seek = SeekAccumulator(5)
        seek.add(1)
        seek.add(1)
        assertEquals(10, seek.add(-1))
        assertEquals(-1, seek.side)
        assertEquals(5, seek.totalSeconds)
        assertEquals(-5, seek.flush())
        seek.clearLabel()
        assertEquals(0, seek.side)
    }

    @Test
    fun `vertical drags move levels and clamp`() {
        // Up by 40% of the height = half the range.
        assertEquals(1.0f, PlayerGestures.level(0.5f, -400f, 1000f), 0.001f)
        assertEquals(0.25f, PlayerGestures.level(0.5f, 200f, 1000f), 0.001f)
        assertEquals(0f, PlayerGestures.level(0.1f, 2000f, 1000f), 0.001f)
        // Volume boost up to 2: same drag covers twice the range.
        assertEquals(1.5f, PlayerGestures.level(0.5f, -400f, 1000f, max = 2f), 0.001f)
        assertEquals(2f, PlayerGestures.level(1.9f, -4000f, 1000f, max = 2f), 0.001f)
    }

    @Test
    fun `scrub is 90 s per width, less for short videos, clamped`() {
        assertEquals(145_000L, PlayerGestures.scrubTarget(100_000, 500f, 1000f, 1_440_000))
        assertEquals(0L, PlayerGestures.scrubTarget(10_000, -1000f, 1000f, 1_440_000))
        assertEquals(1_440_000L, PlayerGestures.scrubTarget(1_430_000, 1000f, 1000f, 1_440_000))
        assertEquals(30_000L, PlayerGestures.scrubTarget(0, 500f, 1000f, 60_000))
    }

    @Test
    fun `video sizes for fit, fill, stretch and zoom`() {
        // 16:9 video in a 4:3 container.
        assertEquals(1200 to 675, PlayerGestures.videoSize(1200, 900, 1920, 1080, PlayerFit.FIT))
        assertEquals(1600 to 900, PlayerGestures.videoSize(1200, 900, 1920, 1080, PlayerFit.FILL))
        assertEquals(1200 to 900, PlayerGestures.videoSize(1200, 900, 1920, 1080, PlayerFit.STRETCH))
        assertEquals(2400 to 1350, PlayerGestures.videoSize(1200, 900, 1920, 1080, PlayerFit.FIT, zoom = 2f))
        // Zoom is clamped to 1–4.
        assertEquals(1200 to 675, PlayerGestures.videoSize(1200, 900, 1920, 1080, PlayerFit.FIT, zoom = 0.5f))
        // Unknown video size fills.
        assertEquals(1200 to 900, PlayerGestures.videoSize(1200, 900, 0, 0, PlayerFit.FIT))
        // Tall video in a wide container.
        assertEquals(506 to 900, PlayerGestures.videoSize(1600, 900, 1080, 1920, PlayerFit.FIT))
    }

    @Test
    fun `pip aspect is clamped`() {
        assertEquals(1920 to 1080, PlayerGestures.pipAspect(1920, 1080))
        assertEquals(239 to 100, PlayerGestures.pipAspect(3000, 1000))
        assertEquals(100 to 239, PlayerGestures.pipAspect(100, 1000))
        assertEquals(16 to 9, PlayerGestures.pipAspect(0, 0))
    }

    @Test
    fun `formats times`() {
        assertEquals("0:00", PlayerGestures.formatTime(0))
        assertEquals("4:07", PlayerGestures.formatTime(247_900))
        assertEquals("1:05:09", PlayerGestures.formatTime(3_909_000))
        assertEquals("-0:12", PlayerGestures.formatTime(-12_000))
    }

    @Test
    fun `stream headers keep referer and derive origin`() {
        val headers = StreamHeaders.build(
            MediaStream(
                url = "https://cdn.example/master.m3u8",
                headers = mapOf("referer" to "https://megaplay.buzz/stream/s-2/123", "user-agent" to " UA "),
            ),
        )
        assertEquals(
            mapOf(
                "Referer" to "https://megaplay.buzz/stream/s-2/123",
                "User-Agent" to "UA",
                "Origin" to "https://megaplay.buzz",
            ),
            headers,
        )
    }

    @Test
    fun `stream headers keep an explicit origin and drop hop-by-hop or blank ones`() {
        val headers = StreamHeaders.build(
            mapOf(
                "Referer" to "https://a.example/",
                "ORIGIN" to "https://b.example",
                "Host" to "evil",
                "Range" to "bytes=0-",
                "X-Empty" to " ",
                "X-Token" to "abc",
            ),
        )
        assertEquals(
            mapOf("Referer" to "https://a.example/", "Origin" to "https://b.example", "X-Token" to "abc"),
            headers,
        )
    }

    @Test
    fun `later duplicate in another case wins`() {
        assertEquals(
            mapOf("Referer" to "https://two/"),
            StreamHeaders.build(
                mapOf(
                    "Referer" to "https://one/",
                    "REFERER" to "https://two/",
                ),
            ).filterKeys { it == "Referer" },
        )
    }

    @Test
    fun `origin of urls`() {
        assertEquals("https://host.example:8443", StreamHeaders.origin("https://user@Host.Example:8443/a?b#c"))
        assertEquals("http://h", StreamHeaders.origin("http://h"))
        assertEquals(null, StreamHeaders.origin("not a url"))
        assertEquals(null, StreamHeaders.origin("https:///path"))
    }
}
