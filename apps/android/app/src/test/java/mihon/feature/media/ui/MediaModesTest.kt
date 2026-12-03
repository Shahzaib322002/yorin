package mihon.feature.media.ui

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class MediaModesTest {

    @Test
    fun `the feature switch off always means manga`() {
        MediaModes.effective(enabled = false, remembered = MediaMode.ANIME, hidden = emptySet()) shouldBe
            MediaMode.MANGA
    }

    @Test
    fun `the remembered mode is used while it is visible`() {
        MediaModes.effective(true, MediaMode.MOVIES_TV, emptySet()) shouldBe MediaMode.MOVIES_TV
    }

    @Test
    fun `a hidden remembered mode falls back to the first visible one`() {
        MediaModes.effective(true, MediaMode.ANIME, setOf("ANIME")) shouldBe MediaMode.MANGA
        MediaModes.effective(true, MediaMode.MANGA, setOf("MANGA")) shouldBe MediaMode.ANIME
    }

    @Test
    fun `the last visible mode can't be hidden`() {
        val hidden = MediaModes.toggleHidden(setOf("MANGA", "ANIME"), MediaMode.MOVIES_TV)
        hidden shouldBe setOf("MANGA", "ANIME")
        MediaModes.visible(hidden) shouldBe listOf(MediaMode.MOVIES_TV)
    }

    @Test
    fun `toggling shows a hidden mode again`() {
        MediaModes.toggleHidden(setOf("ANIME"), MediaMode.ANIME) shouldBe emptySet()
        MediaModes.toggleHidden(emptySet(), MediaMode.ANIME) shouldBe setOf("ANIME")
    }

    @Test
    fun `anime and movies and tv never share kinds`() {
        (MediaMode.ANIME.kinds intersect MediaMode.MOVIES_TV.kinds) shouldBe emptySet()
        MediaMode.MANGA.isMedia shouldBe false
    }
}
