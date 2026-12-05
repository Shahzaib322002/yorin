package mihon.feature.media.tracking

import io.kotest.matchers.shouldBe
import mihon.feature.media.tracking.tv.TmdbParser
import org.junit.jupiter.api.Test
import shiori.domain.media.model.MediaKind

class TmdbDetailsTest {

    @Test
    fun `movie details carry tagline, certification, trailer, cast and recommendations`() {
        val body = """
            {"id": 438631, "tagline": "Beyond fear, destiny awaits.", "vote_average": 7.8, "vote_count": 12000,
             "runtime": 155,
             "release_dates": {"results": [
               {"iso_3166_1": "DE", "release_dates": [{"certification": "12"}]},
               {"iso_3166_1": "US", "release_dates": [{"certification": ""}, {"certification": "PG-13"}]}]},
             "videos": {"results": [
               {"site": "YouTube", "type": "Teaser", "key": "teaser"},
               {"site": "YouTube", "type": "Trailer", "key": "fan", "official": false},
               {"site": "YouTube", "type": "Trailer", "key": "n9xhJrPXop4", "official": true}]},
             "credits": {"cast": [{"id": 1, "name": "Timothée Chalamet", "character": "Paul Atreides",
               "profile_path": "/p.jpg"}]},
             "recommendations": {"results": [{"id": 693134, "title": "Dune: Part Two", "release_date": "2024-02-27",
               "poster_path": "/d.jpg"}]}}
        """.trimIndent()
        val details = TmdbParser.details(body, MediaKind.MOVIE)!!
        details.tagline shouldBe "Beyond fear, destiny awaits."
        details.rating shouldBe 7.8
        details.runtimeMinutes shouldBe 155
        details.certification shouldBe "PG-13"
        details.trailerYoutube shouldBe "n9xhJrPXop4"
        details.cast.single().character shouldBe "Paul Atreides"
        details.cast.single().profile shouldBe "https://image.tmdb.org/t/p/w185/p.jpg"
        details.recommendations.single().title shouldBe "Dune: Part Two"
        details.recommendations.single().year shouldBe 2024
    }

    @Test
    fun `a rating with too few votes is left out`() {
        TmdbParser.details("""{"id": 1, "vote_average": 9.5, "vote_count": 3}""", MediaKind.MOVIE)!!.rating shouldBe
            null
    }

    @Test
    fun `show details read the US content rating, networks, seasons and season posters`() {
        val body = """
            {"id": 1396, "episode_run_time": [47], "networks": [{"name": "AMC"}],
             "seasons": [{"season_number": 0, "poster_path": "/s0.jpg"}, {"season_number": 1},
                         {"season_number": 2, "poster_path": "/s2.jpg"}],
             "content_ratings": {"results": [{"iso_3166_1": "US", "rating": "TV-MA"}]}}
        """.trimIndent()
        val details = TmdbParser.details(body, MediaKind.TV)!!
        details.certification shouldBe "TV-MA"
        details.networks shouldBe listOf("AMC")
        details.seasons shouldBe listOf(1, 2)
        details.seasonPosters shouldBe mapOf(
            0 to "https://image.tmdb.org/t/p/w342/s0.jpg",
            2 to "https://image.tmdb.org/t/p/w342/s2.jpg",
        )
        details.runtimeMinutes shouldBe 47
    }

    @Test
    fun `episode ratings come from every appended season, unrated ones left out`() {
        val body = """
            {"id": 1396,
             "season/1": {"episodes": [
               {"season_number": 1, "episode_number": 1, "vote_average": 8.2, "vote_count": 150},
               {"season_number": 1, "episode_number": 2, "vote_average": 0, "vote_count": 0}]},
             "season/2": {"episodes": [
               {"season_number": 2, "episode_number": 1, "vote_average": 8.6, "vote_count": 90}]}}
        """.trimIndent()
        TmdbParser.episodeRatings(body) shouldBe mapOf((1 to 1) to 8.2, (2 to 1) to 8.6)
    }

    @Test
    fun `find reads the result of the asked kind`() {
        val body = """{"movie_results": [{"id": 27205}], "tv_results": [{"id": 1399}]}"""
        TmdbParser.found(body, MediaKind.MOVIE) shouldBe 27205
        TmdbParser.found(body, MediaKind.TV) shouldBe 1399
    }
}
