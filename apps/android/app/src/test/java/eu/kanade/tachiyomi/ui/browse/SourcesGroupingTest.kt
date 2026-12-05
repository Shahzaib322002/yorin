package eu.kanade.tachiyomi.ui.browse

import eu.kanade.presentation.browse.SourceUiModel
import eu.kanade.tachiyomi.ui.browse.source.SourcesViewModel
import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test
import tachiyomi.domain.source.model.Pins
import tachiyomi.domain.source.model.Source

class SourcesGroupingTest {

    private fun source(id: Long, lang: String, pinned: Boolean = false) = Source(
        id = id,
        lang = lang,
        name = "S$id",
        supportsLatest = false,
        isStub = false,
        pin = if (pinned) Pins.pinned else Pins.unpinned,
    )

    @Test
    fun `Suwayomi sources group under their server after pinned and before languages`() {
        val sources = listOf(source(1, "en"), source(2, "en"), source(3, "fr", pinned = true), source(4, ""))
        val headers = SourcesViewModel.toSourceUiModels(sources) { if (it == 2L) "windows" else null }
            .filterIsInstance<SourceUiModel.Header>()
        headers shouldBe listOf(
            SourceUiModel.Header(SourcesViewModel.PINNED_KEY),
            SourceUiModel.Header("suwayomi:windows", server = "windows"),
            SourceUiModel.Header("en"),
            SourceUiModel.Header(""),
        )
    }

    @Test
    fun `a server's section lists its sources whatever their language`() {
        val items = SourcesViewModel.toSourceUiModels(listOf(source(1, "en"), source(2, "ja"))) { "pc" }
        items.first() shouldBe SourceUiModel.Header("suwayomi:pc", server = "pc")
        items.drop(1).map { (it as SourceUiModel.Item).source.id } shouldBe listOf(1L, 2L)
    }
}
