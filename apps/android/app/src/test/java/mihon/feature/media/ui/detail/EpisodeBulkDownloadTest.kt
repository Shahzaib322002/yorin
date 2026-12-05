package mihon.feature.media.ui.detail

import io.kotest.matchers.collections.shouldBeEmpty
import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class EpisodeBulkDownloadTest {

    private fun row(number: Int, season: Double = 1.0, seen: Boolean = false, positionMs: Long = 0) = EpisodeRow(
        url = "s$season/e$number",
        number = number.toDouble(),
        season = season,
        title = null,
        still = null,
        durationMs = 1_000_000,
        positionMs = positionMs,
        seen = seen,
        filler = false,
        id = number.toLong(),
    )

    private fun numbers(rows: List<EpisodeRow>) = rows.map { it.number.toInt() }

    private val none: (EpisodeRow) -> Boolean = { false }

    @Test
    fun `next 5 starts after the last watched episode`() {
        val episodes = (1..12).map { row(it, seen = it <= 3) }
        numbers(EpisodeBulkDownloads.pick(BulkDownload.NEXT_5, episodes, none)) shouldContainExactly
            listOf(4, 5, 6, 7, 8)
    }

    @Test
    fun `next 10 starts at the episode in progress and stops at the end`() {
        val episodes = (1..8).map { row(it, seen = it <= 2, positionMs = if (it == 3) 5_000 else 0) }
        numbers(EpisodeBulkDownloads.pick(BulkDownload.NEXT_10, episodes, none)) shouldContainExactly
            listOf(3, 4, 5, 6, 7, 8)
    }

    @Test
    fun `next skips episodes already downloaded and still takes five`() {
        val episodes = (1..10).map { row(it) }
        val has: (EpisodeRow) -> Boolean = { it.number in listOf(1.0, 3.0) }
        numbers(EpisodeBulkDownloads.pick(BulkDownload.NEXT_5, episodes, has)) shouldContainExactly
            listOf(2, 4, 5, 6, 7)
    }

    @Test
    fun `next skips unwatched episodes before the last watched one`() {
        val episodes = (1..6).map { row(it, seen = it == 4) }
        numbers(EpisodeBulkDownloads.pick(BulkDownload.NEXT_5, episodes, none)) shouldContainExactly listOf(5, 6)
    }

    @Test
    fun `next crosses into the next season in order whatever the list order`() {
        val episodes =
            listOf(row(1, season = 2.0), row(2, season = 1.0, seen = true), row(1, season = 1.0, seen = true))
        val picked = EpisodeBulkDownloads.pick(BulkDownload.NEXT_5, episodes, none)
        picked.map { it.season to it.number } shouldContainExactly listOf(2.0 to 1.0)
    }

    @Test
    fun `all unwatched takes every unwatched episode not downloaded, in order`() {
        val episodes = listOf(row(3), row(1), row(2, seen = true), row(4))
        val has: (EpisodeRow) -> Boolean = { it.number == 4.0 }
        numbers(EpisodeBulkDownloads.pick(BulkDownload.UNWATCHED, episodes, has)) shouldContainExactly listOf(1, 3)
    }

    @Test
    fun `all takes watched episodes too`() {
        val episodes = (1..4).map { row(it, seen = it <= 2) }
        numbers(EpisodeBulkDownloads.pick(BulkDownload.ALL, episodes, none)) shouldContainExactly listOf(1, 2, 3, 4)
        EpisodeBulkDownloads.pick(BulkDownload.ALL, episodes) { true }.shouldBeEmpty()
    }

    @Test
    fun `selection toggles and selects all or none`() {
        val episodes = (1..3).map { row(it) }
        val one = EpisodeBulkDownloads.toggle(emptySet(), episodes[1].url)
        one shouldBe setOf(episodes[1].url)
        EpisodeBulkDownloads.toggle(one, episodes[1].url).shouldBeEmpty()
        val all = EpisodeBulkDownloads.toggleAll(one, episodes)
        all shouldBe episodes.map { it.url }.toSet()
        EpisodeBulkDownloads.toggleAll(all, episodes).shouldBeEmpty()
    }

    @Test
    fun `selected episodes download in watching order, skipping downloaded ones`() {
        val episodes = (1..5).map { row(it) }
        val tapped = setOf(episodes[4].url, episodes[0].url, episodes[2].url)
        val has: (EpisodeRow) -> Boolean = { it.number == 3.0 }
        numbers(EpisodeBulkDownloads.selected(tapped, episodes, has)) shouldContainExactly listOf(1, 5)
    }
}
