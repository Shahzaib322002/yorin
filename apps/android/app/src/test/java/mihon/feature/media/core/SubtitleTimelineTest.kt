package mihon.feature.media.core

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class SubtitleTimelineTest {

    @Test
    fun `embedded cues are recorded with their media time and follow the delay`() {
        val timeline = EmbeddedCueTimeline()
        timeline.onCues(10_000, listOf(SubtitleCue(0, 0, "Hello")))
        timeline.active(10_500, 0).map { it.text } shouldBe listOf("Hello")
        timeline.onCues(12_000, emptyList())
        timeline.active(12_500, 0) shouldBe emptyList()
        // Shown two seconds later: the recorded cue is still on screen.
        timeline.active(12_500, 2_000).map { it.text } shouldBe listOf("Hello")
        timeline.active(9_000, 0) shouldBe emptyList()
    }

    @Test
    fun `seeking back does not duplicate cues`() {
        val timeline = EmbeddedCueTimeline()
        timeline.onCues(10_000, listOf(SubtitleCue(0, 0, "A")))
        timeline.onCues(12_000, emptyList())
        timeline.onCues(10_000, listOf(SubtitleCue(0, 0, "A")))
        timeline.active(11_000, 0).map { it.text } shouldBe listOf("A")
    }

    @Test
    fun `sync picks the next line, then one far enough later`() {
        val cues = listOf(
            SubtitleCue(5_000, 6_000, "one"),
            SubtitleCue(20_000, 21_000, "two"),
            SubtitleCue(50_000, 51_000, "three"),
        )
        val first = SubtitleSyncPlan.firstCue(cues, positionMs = 15_000, delayMs = 0, skew = 1.0)
        first?.text shouldBe "two"
        SubtitleSyncPlan.firstCue(cues, positionMs = 15_000, delayMs = 12_000, skew = 1.0)?.text shouldBe "one"
        SubtitleSyncPlan.secondCue(cues, first!!)?.text shouldBe "three"
        SubtitleSyncPlan.secondCue(cues, cues.last()) shouldBe null
    }
}
