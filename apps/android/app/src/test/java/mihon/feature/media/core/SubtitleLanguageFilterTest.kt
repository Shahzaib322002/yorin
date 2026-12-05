package mihon.feature.media.core

import eu.kanade.presentation.more.settings.screen.SubtitleLanguagePicker
import eu.kanade.tachiyomi.ui.player.PlayerSettings
import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

/** docs/subtitle-languages.md. */
class SubtitleLanguageFilterTest {

    // Embedded English, Japanese, Spanish (selected), an untagged track and an English name.
    private val langs = listOf("eng", "jpn", "spa", null, "English")

    @Test
    fun `chosen languages hide the others but keep the selected and untagged tracks`() {
        SubtitleLanguageFilter.hidden(
            langs,
            selected = 2,
            languages = listOf("en"),
            chosen = true,
            all = false,
        ) shouldBe
            setOf(1)
        SubtitleLanguageFilter.hidden(
            langs,
            selected = -1,
            languages = listOf("en"),
            chosen = true,
            all = false,
        ) shouldBe
            setOf(1, 2)
    }

    @Test
    fun `show all and an unchosen preference list every track`() {
        SubtitleLanguageFilter.hidden(langs, selected = 2, languages = listOf("en"), chosen = true, all = true) shouldBe
            emptySet()
        SubtitleLanguageFilter.hidden(
            langs,
            selected = 2,
            languages = listOf("en"),
            chosen = false,
            all = false,
        ) shouldBe
            emptySet()
    }

    @Test
    fun `tracks without a language go under Other`() {
        SubtitleLanguageFilter.isLanguage(null) shouldBe false
        SubtitleLanguageFilter.isLanguage("und") shouldBe false
        SubtitleLanguageFilter.isLanguage("xx-nonsense") shouldBe false
        SubtitleLanguageFilter.isLanguage("eng") shouldBe true
        SubtitleLanguageFilter.isLanguage("en-US") shouldBe true
        SubtitleLanguageFilter.isLanguage("English") shouldBe true
        OnlineSubtitleFilter.matches("pt-BR", "pt") shouldBe true
    }

    @Test
    fun `the panel filters every section only once the list was saved`() {
        PlayerSettings(preferredSubtitleLanguages = listOf("en", "et")).subtitleLanguagesShown shouldBe emptyList()
        PlayerSettings(preferredSubtitleLanguages = listOf("en", "et"), subtitleLanguagesChosen = true)
            .subtitleLanguagesShown shouldBe listOf("en", "et")
    }

    @Test
    fun `the picker lists the chosen languages first, searches and keeps one`() {
        val offered = listOf("en", "es", "et", "fi", "ja")
        SubtitleLanguagePicker.rows(listOf("et", "en"), offered, "", MediaLanguage::displayName) shouldBe
            listOf("et", "en", "fi", "ja", "es")
        SubtitleLanguagePicker.rows(listOf("et"), offered, "jap", MediaLanguage::displayName) shouldBe listOf("ja")
        SubtitleLanguagePicker.rows(listOf("et"), offered, "fi", MediaLanguage::displayName) shouldBe listOf("fi")
        SubtitleLanguagePicker.toggle(listOf("en"), "en") shouldBe listOf("en")
        SubtitleLanguagePicker.toggle(listOf("en", "et"), "en") shouldBe listOf("et")
        SubtitleLanguagePicker.toggle(listOf("en"), "ja") shouldBe listOf("en", "ja")
    }
}
