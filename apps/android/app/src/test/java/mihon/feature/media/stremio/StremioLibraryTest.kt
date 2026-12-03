package mihon.feature.media.stremio

import io.kotest.matchers.shouldBe
import mihon.feature.media.ui.detail.MediaSync
import org.junit.jupiter.api.Test
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaSources

class StremioLibraryTest {

    private val series = StremioParser.meta(StremioFixtures.text("cinemeta_meta_series.json"))!!
    private val movie = StremioParser.meta(StremioFixtures.text("cinemeta_meta_movie.json"))!!

    @Test
    fun `entries use the synthetic Stremio source and the type-slash-id url`() {
        MediaSources.STREMIO_ID shouldBe MediaSources.sourceId("stremio/all/1")
        StremioLibrary.detail(series).item.url shouldBe "series/tt0903747"
        StremioLibrary.detail(movie).item.url shouldBe "movie/tt1375666"
        StremioLibrary.detail(movie).tmdbId shouldBe 27205L
        StremioLibrary.detail(movie).tmdbIsTv shouldBe false
    }

    @Test
    fun `series are TV and movies are movies`() {
        val info = StremioLibrary.sourceInfo
        MediaSync.kindOf(info, StremioLibrary.detail(series).item.type) shouldBe MediaKind.TV
        MediaSync.kindOf(info, StremioLibrary.detail(movie).item.type) shouldBe MediaKind.MOVIE
    }

    @Test
    fun `series episodes come from videos in season order, specials left out`() {
        val episodes = StremioLibrary.episodes(series)
        episodes.map { it.url } shouldBe listOf(
            "series/tt0903747:1:1",
            "series/tt0903747:1:2",
            "series/tt0903747:1:3",
            "series/tt0903747:2:1",
        )
        episodes.map { MediaSync.seasonOf(it) } shouldBe listOf(1.0, 1.0, 1.0, 2.0)
        episodes.first().number shouldBe 1.0
        episodes.first().title shouldBe "Pilot"
        val extra = mihon.feature.media.core.EpisodeExtras.fromSource(episodes.first().raw)
        extra.rating shouldBe 7.7
        (extra.airDateMs != null) shouldBe true
    }

    @Test
    fun `a movie is one episode`() {
        val episodes = StremioLibrary.episodes(movie)
        episodes.size shouldBe 1
        episodes.single().url shouldBe "movie/tt1375666"
        MediaSync.seasonOf(episodes.single()) shouldBe null
    }

    @Test
    fun `show info, ids and web links come from the meta`() {
        StremioLibrary.showMeta(series).videos[1 to 2]?.title shouldBe "Cat's in the Bag..."
        StremioLibrary.externalIds(movie) shouldBe listOf("imdb" to "tt1375666", "stremio:movie" to "tt1375666")
        (StremioLibrary.detail(series).raw["backdrop"] != null) shouldBe true
        StremioLibrary.webUrl("series/tt0903747", null) shouldBe "https://www.imdb.com/title/tt0903747/"
        StremioLibrary.webUrl("series/kitsu:1", null) shouldBe "https://web.stremio.com/#/detail/series/kitsu:1"
    }
}
