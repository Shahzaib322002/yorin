package mihon.feature.media.switcher

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class WatchChoiceTest {
    @Test
    fun `source keys round-trip`() {
        WatchChoice.sourceId(WatchChoice.source(42)) shouldBe 42L
        WatchChoice.sourceId(WatchChoice.ADDONS) shouldBe null
    }
}
