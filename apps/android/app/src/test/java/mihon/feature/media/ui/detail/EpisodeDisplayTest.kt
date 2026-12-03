package mihon.feature.media.ui.detail

import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.nulls.shouldBeNull
import io.kotest.matchers.shouldBe
import mihon.feature.media.ui.MediaPreferences
import org.junit.jupiter.api.Test
import tachiyomi.core.common.preference.InMemoryPreferenceStore
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore

class EpisodeDisplayTest {

    private fun row(
        number: Double,
        title: String? = null,
        seen: Boolean = false,
        filler: Boolean = false,
        season: Double = -1.0,
    ) =
        EpisodeRow("/e/$season/$number", number, season, title, null, 0, 0, seen, filler, null)

    private val rows = listOf(
        row(3.0, "Killing Magic", filler = true),
        row(1.0, "The Journey's End", seen = true),
        row(2.0, "It Didn't Have to Be Magic"),
        row(12.0, "A Real Hero"),
    )

    private fun numbers(list: List<EpisodeRow>) = list.map { it.number }

    @Test
    fun `sorts by number, flipped when descending`() {
        numbers(EpisodeDisplay.apply(rows, EpisodeDisplay(), "")) shouldContainExactly listOf(1.0, 2.0, 3.0, 12.0)
        numbers(EpisodeDisplay.apply(rows, EpisodeDisplay(descending = true), "")) shouldContainExactly
            listOf(12.0, 3.0, 2.0, 1.0)
        val seasons = listOf(row(1.0, season = 2.0), row(5.0, season = 1.0))
        EpisodeDisplay.apply(seasons, EpisodeDisplay(), "").map { it.season } shouldContainExactly listOf(1.0, 2.0)
    }

    @Test
    fun `search matches a number or part of a title`() {
        numbers(EpisodeDisplay.apply(rows, EpisodeDisplay(), "12")) shouldContainExactly listOf(12.0)
        numbers(EpisodeDisplay.apply(rows, EpisodeDisplay(), "E2")) shouldContainExactly listOf(2.0)
        numbers(EpisodeDisplay.apply(rows, EpisodeDisplay(), "ep 3")) shouldContainExactly listOf(3.0)
        numbers(EpisodeDisplay.apply(rows, EpisodeDisplay(), "magic")) shouldContainExactly listOf(2.0, 3.0)
        numbers(EpisodeDisplay.apply(rows, EpisodeDisplay(), "  ")) shouldContainExactly listOf(1.0, 2.0, 3.0, 12.0)
        EpisodeDisplay.apply(rows, EpisodeDisplay(), "nothing") shouldBe emptyList()
    }

    @Test
    fun `hide watched and hide filler drop rows`() {
        numbers(EpisodeDisplay.apply(rows, EpisodeDisplay(hideWatched = true), "")) shouldContainExactly
            listOf(2.0, 3.0, 12.0)
        numbers(
            EpisodeDisplay.apply(rows, EpisodeDisplay(hideWatched = true, hideFiller = true), ""),
        ) shouldContainExactly
            listOf(2.0, 12.0)
    }

    @Test
    fun `options survive encoding and unknown keys are ignored`() {
        val display = EpisodeDisplay(descending = true, grid = true, showAirDates = true, showRatings = false)
        EpisodeDisplay.decode(display.encode()) shouldBe display
        EpisodeDisplay.decode("g=1;zz=1;broken") shouldBe EpisodeDisplay(grid = true)
        EpisodeDisplay.decode("").shouldBeNull()
    }

    @Test
    fun `a title keeps its own options and otherwise follows the default`() {
        // InMemoryPreferenceStore hands out a fresh preference per call; keep them so values persist.
        val strings = mutableMapOf<String, Preference<String>>()
        val backing = InMemoryPreferenceStore()
        val preferences = object : PreferenceStore by backing {
            override fun getString(key: String, defaultValue: String) =
                strings.getOrPut(key) { backing.getString(key, defaultValue) }
        }
        val store = EpisodeDisplayStore(MediaPreferences(preferences))
        store.get("a") shouldBe EpisodeDisplay()
        store.set("a", EpisodeDisplay(grid = true))
        store.hasOwn("a") shouldBe true
        store.get("a") shouldBe EpisodeDisplay(grid = true)
        store.get("b") shouldBe EpisodeDisplay()

        store.setDefault("a", EpisodeDisplay(descending = true))
        store.hasOwn("a") shouldBe false
        store.get("a") shouldBe EpisodeDisplay(descending = true)
        store.get("b") shouldBe EpisodeDisplay(descending = true)
    }

    @Test
    fun `extras fill only what the source left out`() {
        val generic = row(4.0, "Episode 4").copy(durationMs = 0)
        val filled = generic.withExtra(
            mihon.feature.media.core.EpisodeExtra(
                airDateMs = 5,
                runtimeMinutes = 24,
                rating = 8.6,
                title = "The Land",
                image = "i",
            ),
        )
        filled.title shouldBe "The Land"
        filled.durationMs shouldBe 24 * 60_000L
        filled.still shouldBe "i"
        filled.rating shouldBe 8.6
        row(4.0, "Own title").withExtra(mihon.feature.media.core.EpisodeExtra(title = "Other")).title shouldBe
            "Own title"
    }
}
