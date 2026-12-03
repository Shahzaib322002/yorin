package mihon.feature.media.seasons

import kotlinx.coroutines.test.runTest
import mihon.feature.media.ui.library.MediaLibraryEntry
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import shiori.domain.media.model.Media

/** The library's "Group anime seasons" (docs/anime-seasons.md, section 5). */
class AnimeSeasonGroupingTest {

    private fun entry(id: Long, seen: Int, total: Int, lastWatched: Long, new: Int = 0) = MediaLibraryEntry(
        media = Media.create(1, "/show/$id", "T$id").copy(id = id, favorite = true),
        total = total,
        seen = seen,
        newEpisodes = new,
        lastWatched = lastWatched,
        resume = null,
        started = seen > 0,
        categoryIds = emptyList(),
    )

    @Test
    fun `one card per franchise`() {
        val entries = listOf(
            entry(1, seen = 24, total = 24, lastWatched = 100),
            entry(2, seen = 4, total = 23, lastWatched = 200, new = 2),
            entry(3, seen = 0, total = 12, lastWatched = 0),
            entry(4, seen = 1, total = 12, lastWatched = 50, new = 1),
        )
        val memberships = mapOf(
            1L to AnimeSeasonGrouping.Membership(10, "S1"),
            2L to AnimeSeasonGrouping.Membership(10, "S2"),
            4L to AnimeSeasonGrouping.Membership(10, "Movie"),
        )
        val grouped = AnimeSeasonGrouping.group(entries, memberships)
        assertEquals(listOf(2L, 3L), grouped.map { it.media.id })
        assertEquals(SeasonBadge("S2", 4, 23), grouped[0].seasonBadge)
        assertEquals(SeasonBadge.Kind.CONTINUE, grouped[0].seasonBadge?.kind)
        assertEquals(5, grouped[0].seasonBadge?.nextEpisode)
        assertEquals(3, grouped[0].newEpisodes)
        assertEquals(listOf(1L, 2L, 4L), grouped[0].groupedIds)
        assertNull(grouped[1].seasonBadge)
    }

    @Test
    fun `off changes nothing`() {
        val entries = listOf(entry(1, 1, 2, 1), entry(2, 0, 2, 0))
        assertEquals(entries, AnimeSeasonGrouping.group(entries, emptyMap()))
    }

    @Test
    fun badges() {
        assertEquals(SeasonBadge.Kind.WATCHED, SeasonBadge("S3 P2", 10, 10).kind)
        assertEquals(SeasonBadge.Kind.START, SeasonBadge("S2", 0, 12).kind)
        assertEquals(SeasonBadge.Kind.CONTINUE, SeasonBadge("S2", 4, 0).kind)
    }

    @Test
    fun `memberships come from the cached rows`() = runTest {
        val jjk = AnimeSeasonsTest.list("jjk.json", 113415)
        val memberships = AnimeSeasonGrouping.memberships(mapOf(7L to 145064L, 8L to 1L)) { id ->
            jjk.takeIf { it.season(id) != null }
        }
        assertEquals(mapOf(7L to AnimeSeasonGrouping.Membership(113415, "S2")), memberships)
    }
}
