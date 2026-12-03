package mihon.feature.media.core

import io.kotest.matchers.nulls.shouldBeNull
import io.kotest.matchers.shouldBe
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import org.junit.jupiter.api.Test

class EpisodeExtrasTest {

    @Test
    fun `ani zip gives dates, runtimes, ratings and real titles per numbered episode`() {
        val body = """{"episodes":{
            "1":{"title":{"en":"The Journey's End"},"airdate":"2023-09-29","runtime":25,"rating":"8.1","image":"i1"},
            "2":{"title":{"en":"Episode 2"},"airDateUtc":"2023-09-29T15:00:00Z","length":24,"rating":0},
            "S1":{"title":{"en":"Special"}}
        }}"""
        val extras = EpisodeExtras.fromAniZip(body)
        extras.keys shouldBe setOf(1, 2)
        extras[1] shouldBe EpisodeExtra(1_695_945_600_000, 25, 8.1, "The Journey's End", "i1")
        extras[2]!!.title.shouldBeNull()
        extras[2]!!.rating.shouldBeNull()
        extras[2]!!.airDateMs shouldBe 1_695_999_600_000
        EpisodeExtras.fromAniZip("nope") shouldBe emptyMap()
    }

    @Test
    fun `source fields fill first and a 0 to 100 rating is scaled`() {
        val raw = buildJsonObject {
            put("airDate", JsonPrimitive("2024-01-05"))
            put("score", JsonPrimitive(84))
        }
        val source = EpisodeExtras.fromSource(raw)
        source.rating shouldBe 8.4
        source.orElse(EpisodeExtra(rating = 1.0, runtimeMinutes = 23)) shouldBe source.copy(runtimeMinutes = 23)
    }

    @Test
    fun `generic titles are spotted`() {
        EpisodeExtras.isGeneric("Episode 12") shouldBe true
        EpisodeExtras.isGeneric("EP. 3") shouldBe true
        EpisodeExtras.isGeneric("Episode of Fern") shouldBe false
    }

    @Test
    fun `cinemeta meta gives cast, credits and episode extras`() {
        val body = """{"meta":{"id":"tt0903747","imdb_id":"tt0903747","cast":["Bryan Cranston","Aaron Paul"],
            "director":"Vince Gilligan","writer":["Vince Gilligan"],"genres":["Drama"],"imdbRating":"9.5",
            "runtime":"49 min","releaseInfo":"2008–2013",
            "videos":[{"season":1,"episode":1,"name":"Pilot","released":"2008-01-20T00:00:00.000Z","thumbnail":"t"}]}}"""
        val meta = CinemetaClient.parse(body)!!
        meta.cast shouldBe listOf("Bryan Cranston", "Aaron Paul")
        meta.directors shouldBe listOf("Vince Gilligan")
        meta.imdbRating shouldBe 9.5
        meta.videos[1 to 1]!!.title shouldBe "Pilot"
        meta.videos[1 to 1]!!.airDateMs shouldBe 1_200_787_200_000
        CinemetaClient.parse("""{"meta":null}""").shouldBeNull()
        CinemetaClient.imdbIdOf(buildJsonObject { put("imdb_id", JsonPrimitive("tt1")) }, "x") shouldBe "tt1"
        CinemetaClient.imdbIdOf(buildJsonObject {}, "tt42") shouldBe "tt42"
        CinemetaClient.imdbIdOf(buildJsonObject {}, "slug-1").shouldBeNull()
    }
}
