package mihon.feature.media.stremio

import io.kotest.matchers.shouldBe
import io.kotest.matchers.shouldNotBe
import org.junit.jupiter.api.Test

class StremioParserTest {

    @Test
    fun `a Cinemeta catalog reads as posters`() {
        val items = StremioParser.catalog(StremioFixtures.text("cinemeta_catalog_movie_top.json"))
        items.size shouldBe 3
        val first = items.first()
        first.type shouldBe "movie"
        first.id.startsWith("tt") shouldBe true
        first.poster shouldNotBe null
        first.genres.isNotEmpty() shouldBe true
        first.ref.url shouldBe "movie/${first.id}"
    }

    @Test
    fun `a series meta has its videos with seasons, stills, dates and ratings`() {
        val meta = StremioParser.meta(StremioFixtures.text("cinemeta_meta_series.json"))!!
        meta.id shouldBe "tt0903747"
        meta.name shouldBe "Breaking Bad"
        meta.type shouldBe "series"
        meta.isSeries shouldBe true
        meta.imdbId shouldBe "tt0903747"
        meta.imdbRating shouldBe 9.5
        meta.year shouldBe 2008
        meta.cast.isNotEmpty() shouldBe true
        val pilot = meta.videos.first { it.id == "tt0903747:1:1" }
        pilot.title shouldBe "Pilot"
        pilot.season shouldBe 1
        pilot.episode shouldBe 1
        pilot.rating shouldBe 7.7
        pilot.thumbnail shouldBe "https://episodes.metahub.space/tt0903747/1/1/w780.jpg"
        pilot.releasedMs shouldNotBe null
    }

    @Test
    fun `a movie meta plays its default video`() {
        val meta = StremioParser.meta(StremioFixtures.text("cinemeta_meta_movie.json"))!!
        meta.type shouldBe "movie"
        meta.isSeries shouldBe false
        meta.movieVideoId shouldBe "tt1375666"
        meta.directors.isNotEmpty() shouldBe true
        meta.runtime shouldNotBe null
    }

    @Test
    fun `broken bodies read as nothing`() {
        StremioParser.catalog("not json") shouldBe emptyList()
        StremioParser.meta("""{"meta":{}}""") shouldBe null
        StremioParser.streams("""{"streams":[{"name":"x"}]}""") shouldBe emptyList()
    }

    @Test
    fun `library refs split at the first slash`() {
        StremioRef.parse("series/tt1:1:2") shouldBe StremioRef("series", "tt1:1:2")
        StremioRef.parse("channel/yt/abc") shouldBe StremioRef("channel", "yt/abc")
        StremioRef.parse("nope") shouldBe null
        StremioRef.parse("/x") shouldBe null
    }
}
