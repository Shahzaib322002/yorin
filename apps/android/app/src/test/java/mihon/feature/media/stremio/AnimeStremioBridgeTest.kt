package mihon.feature.media.stremio

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class AnimeStremioBridgeTest {

    private val aniZip = """
        {"episodeCount":12,
         "mappings":{"anilist_id":154587,"kitsu_id":46474,"mal_id":52991,"imdb_id":"tt22248376","thetvdb_id":424536},
         "episodes":{
           "1":{"seasonNumber":1,"episodeNumber":1,"absoluteEpisodeNumber":1},
           "2":{"seasonNumber":1,"episodeNumber":2,"absoluteEpisodeNumber":2},
           "S1":{"seasonNumber":0,"episodeNumber":1}
         }}
    """.trimIndent()

    @Test
    fun `ani zip mappings give kitsu, mal and imdb video ids`() {
        val ids = AnimeStremioBridge.parse(aniZip)!!
        ids.kitsu shouldBe 46474
        ids.mal shouldBe 52991
        ids.imdb shouldBe "tt22248376"
        AnimeStremioBridge.videoRefs(ids, 2, movie = false) shouldBe listOf(
            StremioRef("series", "kitsu:46474:2"),
            StremioRef("anime", "kitsu:46474:2"),
            StremioRef("series", "mal:52991:2"),
            StremioRef("anime", "mal:52991:2"),
            StremioRef("series", "tt22248376:1:2"),
            StremioRef("anime", "tt22248376:1:2"),
        )
    }

    @Test
    fun `movies use bare ids and unmapped episodes skip the imdb form`() {
        val ids = AnimeStremioBridge.parse(aniZip)!!
        AnimeStremioBridge.videoRefs(ids, 1, movie = true).map { it.url } shouldBe
            listOf("movie/kitsu:46474", "movie/mal:52991", "movie/tt22248376")
        AnimeStremioBridge.videoRefs(ids, 9, movie = false).none { it.id.startsWith("tt") } shouldBe true
        AnimeStremioBridge.parse("{}") shouldBe null
    }

    @Test
    fun `each add-on is asked for the first id it answers`() {
        val ids = AnimeStremioBridge.parse(aniZip)!!
        val refs = AnimeStremioBridge.videoRefs(ids, 2, movie = false)
        val kitsu = StremioManifest.parse(
            StremioFixtures.manifest(idPrefixes = """["kitsu:"]""", types = """["anime"]"""),
        )
        val tt = StremioManifest.parse(StremioFixtures.manifest())
        refs.first { kitsu.answers("stream", it.type, it.id) } shouldBe StremioRef("anime", "kitsu:46474:2")
        refs.first { tt.answers("stream", it.type, it.id) } shouldBe StremioRef("series", "tt22248376:1:2")
    }
}
