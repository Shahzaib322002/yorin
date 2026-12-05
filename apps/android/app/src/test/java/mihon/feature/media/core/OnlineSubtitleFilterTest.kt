package mihon.feature.media.core

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class OnlineSubtitleFilterTest {

    @Test
    fun `only the subtitle languages, regions and three-letter codes included`() {
        val languages = listOf("en", "pt")
        OnlineSubtitleFilter.keep("eng", languages, all = false) shouldBe true
        OnlineSubtitleFilter.keep("pt-BR", languages, all = false) shouldBe true
        OnlineSubtitleFilter.keep("fr", languages, all = false) shouldBe false
        OnlineSubtitleFilter.keep("fr", languages, all = true) shouldBe true
        OnlineSubtitleFilter.keep(null, languages, all = false) shouldBe true
        OnlineSubtitleFilter.keep("fr", emptyList(), all = false) shouldBe true
    }

    @Test
    fun `flags come from the region, else the language's country`() {
        MediaLanguage.flag("pt-BR") shouldBe "🇧🇷"
        MediaLanguage.flag("en") shouldBe "🇬🇧"
        MediaLanguage.flag("jpn") shouldBe "🇯🇵"
        MediaLanguage.flag("es-419") shouldBe "🇲🇽"
        MediaLanguage.flag("eu") shouldBe null
        MediaLanguage.flag(null) shouldBe null
    }
}
