package eu.kanade.presentation.player

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class SpeedStepTest {
    @Test
    fun `steps by a tenth on the tenth grid`() {
        stepRate(1f, 1) shouldBe 1.1f
        stepRate(1.1f, 1) shouldBe 1.2f
        stepRate(1.2f, -1) shouldBe 1.1f
        stepRate(1.25f, 1) shouldBe 1.3f
        stepRate(1.25f, -1) shouldBe 1.2f
    }

    @Test
    fun `stays within the player's range`() {
        stepRate(0.3f, -1) shouldBe 0.25f
        stepRate(3f, 1) shouldBe 3f
    }
}
