package mihon.feature.media.seasons

import kotlinx.serialization.json.Json
import mihon.feature.media.core.Fixtures
import mihon.feature.media.core.double
import mihon.feature.media.core.int
import mihon.feature.media.core.list
import mihon.feature.media.core.long
import mihon.feature.media.core.obj
import mihon.feature.media.core.objects
import mihon.feature.media.core.string
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/** The season row on `anilist-seasons` (docs/anime-seasons.md); iOS reads the same cases. */
class AnimeSeasonsTest {
    private val cases = Fixtures.json("anilist-seasons/cases.json")

    companion object {
        /** The fixture's rounds, replayed; with [checkRounds], each round's ids must be what the frontier wanted. */
        fun graph(fixture: String, checkRounds: Int? = null): AnimeFranchiseGraph {
            val root = Fixtures.json("anilist-seasons/$fixture")
            val current = root["current"].long() ?: 0
            val graph = AnimeFranchiseGraph()
            val responses = root["responses"].list()
            responses.forEachIndexed { index, response ->
                if (checkRounds != null) {
                    val asked = response.obj()?.get("data").obj()?.get("Page").obj()?.get("media").objects()
                        .mapNotNull { it["id"].long() }
                    assertEquals(asked.sorted(), graph.frontier(current), "$fixture round ${index + 1}")
                }
                assertTrue(graph.merge(response.toString()))
            }
            if (checkRounds != null) {
                assertEquals(checkRounds, responses.size)
                assertEquals(emptyList<Long>(), graph.frontier(current), "$fixture walk finished")
            }
            return graph
        }

        fun list(fixture: String, current: Long) = AnimeSeasons.build(graph(fixture), current)
    }

    private fun pairs(value: kotlinx.serialization.json.JsonElement?) =
        value.list().map { pair -> "${pair.list().first().long()}:${pair.list().last().string()}" }

    @Test
    fun `walks franchises`() {
        val walks = cases["walks"].objects()
        assertTrue(walks.size >= 7)
        for (walk in walks) {
            val fixture = walk["fixture"].string().orEmpty()
            val current = walk["current"].long() ?: 0
            val list = AnimeSeasons.build(graph(fixture, walk["rounds"].int()), current)
            val name = "$fixture $current"
            assertEquals(pairs(walk["seasons"]), list.seasons.map { "${it.id}:${it.label}" }, name)
            assertEquals(pairs(walk["extras"]), list.extras.map { "${it.id}:${it.label}" }, name)
            assertEquals(walk["header"].string(), list.headerText(current), name)
            assertTrue(list.isShown(current), name)
        }
    }

    @Test
    fun `caps the walk`() {
        val graph = graph("aot.json")
        val near = graph.walk(16498, maxHops = 2)
        assertEquals(setOf(16498L, 20811L, 20958L, 99147L), near.keys)
        assertEquals(2, near[99147])
        assertEquals(-2, graph.walk(99147)[16498])
    }

    @Test
    fun `keeps titles and counts`() {
        val list = list("jjk.json", 113_415)
        val second = list.season(145_064)!!
        assertEquals("Jujutsu Kaisen 2nd Season", second.title)
        assertEquals("JUJUTSU KAISEN Season 2", second.englishTitle)
        assertEquals(23, second.episodes)
        assertEquals("Jujutsu Kaisen 2nd Season", second.searchTitles.first())
        assertEquals(24, list.priorEpisodes(145_064))
        assertEquals(0, list.priorEpisodes(113_415))
        assertNull(list.priorEpisodes(131_573))
        assertEquals(113_415L, list.key)
        assertNull(list.headerText(131_573))
    }

    @Test
    fun `row needs two seasons`() {
        val list = list("mob.json", 101_338)
        val single = AnimeSeasonList(list.seasons.take(1), emptyList())
        assertFalse(single.isShown(21507))
        assertFalse(list.isShown(999))
    }

    @Test
    fun `parses title numbers`() {
        for (item in cases["titles"].objects()) {
            val parsed = AnimeSeasons.parse(item["title"].string())
            assertEquals(item["season"].int(), parsed.season, item.toString())
            assertEquals(item["part"].int(), parsed.part, item.toString())
        }
    }

    @Test
    fun `renumbers continuous seasons`() {
        for (item in cases["renumbering"].objects()) {
            val offset = AnimeSeasons.episodeOffset(
                numbers = item["numbers"].list().mapNotNull { it.double() },
                count = item["count"].int(),
                prior = item["prior"].int(),
            )
            assertEquals(item["offset"].int(), offset, item.toString())
        }
    }

    @Test
    fun `list round-trips through JSON`() {
        val list = list("kny.json", 101_922)
        val text = Json.encodeToString(AnimeSeasonList.serializer(), list)
        assertEquals(list, Json.decodeFromString(AnimeSeasonList.serializer(), text))
    }

    @Test
    fun `rejects errors`() {
        val graph = AnimeFranchiseGraph()
        assertFalse(graph.merge("""{"errors":[{"message":"Too Many Requests"}],"data":null}"""))
        assertEquals(listOf(5L), graph.frontier(5))
        assertTrue(AnimeSeasons.build(graph, 5).all.isEmpty())
    }

    @Test
    fun `request asks for the ids`() {
        val body = Json.parseToJsonElement(AnimeFranchiseGraph.body(listOf(1, 2))).obj()!!
        assertEquals(listOf(1L, 2L), body["variables"].obj()?.get("ids").list().mapNotNull { it.long() })
        val query = body["query"].string().orEmpty().replace(Regex("\\s+"), " ")
        val expected = Fixtures.text("anilist-seasons/query.graphql").replace(Regex("\\s+"), " ").trim()
        assertEquals(expected, query)
    }
}
