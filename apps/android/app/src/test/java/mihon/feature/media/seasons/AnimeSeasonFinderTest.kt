package mihon.feature.media.seasons

import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import mihon.feature.media.runtime.MediaItem
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/** Season ↔ source matching (docs/anime-seasons.md, section 3) on the shared AniList fixtures. */
class AnimeSeasonFinderTest {

    private fun item(title: String, english: String? = null, year: Int? = null) = MediaItem.from(
        buildJsonObject {
            put("id", title)
            put("title", title)
            put("url", "/$title")
            english?.let { put("englishTitle", it) }
            year?.let { put("year", it) }
        },
    )

    private fun best(list: AnimeSeasonList, id: Long, candidates: List<MediaItem>): String? =
        AnimeSeasonFinder.best(list.season(id)!!, list.all, candidates)?.title

    @Test
    fun `picks the season, not the first`() {
        val jjk = AnimeSeasonsTest.list("jjk.json", 113415)
        val results = listOf(
            item("Jujutsu Kaisen", year = 2020),
            item("Jujutsu Kaisen 2nd Season", english = "Jujutsu Kaisen Season 2", year = 2023),
            item("Jujutsu Kaisen 0 Movie", year = 2021),
        )
        assertEquals("Jujutsu Kaisen 2nd Season", best(jjk, 145064, results))
        assertEquals("Jujutsu Kaisen", best(jjk, 113415, results))
        assertNull(best(jjk, 145064, listOf(item("Jujutsu Kaisen", year = 2020))))
        // A source without the year still matches by title.
        assertEquals("Jujutsu Kaisen Season 2", best(jjk, 145064, listOf(item("Jujutsu Kaisen Season 2"))))
    }

    @Test
    fun `parts and roman numerals`() {
        val aot = AnimeSeasonsTest.list("aot.json", 16498)
        val results = listOf(
            item("Attack on Titan Season 3", year = 2018),
            item("Attack on Titan Season 3 Part 2", year = 2019),
        )
        assertEquals("Attack on Titan Season 3 Part 2", best(aot, 104578, results))
        assertEquals("Attack on Titan Season 3", best(aot, 99147, results))

        val mob = AnimeSeasonsTest.list("mob.json", 101338)
        val mobResults = listOf(item("Mob Psycho 100"), item("Mob Psycho 100 II"), item("Mob Psycho 100 III"))
        assertEquals("Mob Psycho 100 II", best(mob, 101338, mobResults))
        assertEquals("Mob Psycho 100 III", best(mob, 140439, mobResults))
    }

    @Test
    fun `arc titles need their own entry`() {
        val kny = AnimeSeasonsTest.list("kny.json", 101922)
        val first = item("Demon Slayer: Kimetsu no Yaiba", english = "Kimetsu no Yaiba", year = 2019)
        val arc = item(
            "Demon Slayer: Kimetsu no Yaiba Entertainment District Arc",
            english = "Kimetsu no Yaiba: Yuukaku-hen",
            year = 2021,
        )
        assertEquals(arc.title, best(kny, 142329, listOf(first, arc)))
        assertNull(best(kny, 142329, listOf(first)))
        // A year more than one off rejects even a matching title.
        assertNull(best(kny, 142329, listOf(item("Kimetsu no Yaiba: Yuukaku-hen", year = 2019))))
    }

    @Test
    fun `search titles start with romaji`() {
        val season = AnimeSeasonsTest.list("kny.json", 101922).season(142329)!!
        assertEquals("Kimetsu no Yaiba: Yuukaku-hen", season.searchTitles.first())
        assertTrue("Demon Slayer: Kimetsu no Yaiba Entertainment District Arc" in season.searchTitles)
    }
}
