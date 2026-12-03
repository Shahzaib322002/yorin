package mihon.feature.media.core

import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.nulls.shouldBeNull
import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldContain
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Test

class AniListShowTest {

    private val body = """{"data":{"Media":{
        "id":154587,"idMal":52991,"siteUrl":"https://anilist.co/anime/154587",
        "title":{"romaji":"Sousou no Frieren","english":"Frieren: Beyond Journey's End","native":"葬送のフリーレン"},
        "synonyms":["Frieren at the Funeral"],
        "coverImage":{"large":"https://img/cover.jpg","color":"#d6e4a1"},
        "bannerImage":"https://img/banner.jpg",
        "description":"Elf mage.<br><br>A <i>journey</i>.",
        "format":"TV","status":"FINISHED","season":"FALL","seasonYear":2023,"episodes":28,"duration":24,
        "source":"MANGA","averageScore":90,"meanScore":89,"genres":["Adventure","Drama"],
        "tags":[{"name":"Elf","rank":95,"isMediaSpoiler":false,"isGeneralSpoiler":false},
                {"name":"Twist","rank":80,"isMediaSpoiler":true,"isGeneralSpoiler":false}],
        "startDate":{"year":2023,"month":9,"day":29},"endDate":{"year":2024,"month":3,"day":22},
        "studios":{"nodes":[{"name":"MADHOUSE"}]},
        "externalLinks":[{"site":"Crunchyroll","url":"https://cr/frieren"},{"site":"Broken","url":null}],
        "characters":{"edges":[
            {"role":"MAIN","node":{"id":1,"name":{"full":"Frieren"},"image":{"medium":"https://img/f.jpg"}},
             "voiceActors":[{"id":10,"name":{"full":"Atsumi Tanezaki"},"image":{"medium":"https://img/a.jpg"}}]},
            {"role":"SUPPORTING","node":{"id":2,"name":{"full":"Himmel"},"image":null},"voiceActors":[]},
            {"role":"MAIN","node":{"id":3,"name":null},"voiceActors":[]}
        ]},
        "relations":{"edges":[
            {"relationType":"SOURCE","node":{"id":5,"type":"MANGA","format":"MANGA","title":{"romaji":"Sousou no Frieren"}}},
            {"relationType":"SIDE_STORY","node":{"id":7,"type":"ANIME","format":"ONA","seasonYear":2023,"title":{"romaji":"Mini"},"coverImage":{"medium":"m"}}},
            {"relationType":"SEQUEL","node":{"id":6,"idMal":59978,"type":"ANIME","format":"TV","status":"FINISHED","seasonYear":2026,"episodes":10,"title":{"romaji":"Sousou no Frieren 2nd Season","english":"Frieren Season 2"}}},
            {"relationType":"OTHER","node":{"id":8,"type":"ANIME","format":"MUSIC","title":{"romaji":"Song"}}}
        ]}
    }}}"""

    @Test
    fun `parses header, details and scores`() {
        val show = AniListShowClient.parse(body)!!
        show.id shouldBe 154587
        show.malId shouldBe 52991
        show.title shouldBe "Sousou no Frieren"
        show.englishTitle shouldBe "Frieren: Beyond Journey's End"
        show.description shouldBe "Elf mage.\n\nA journey."
        show.rating shouldBe 9.0
        show.studios shouldContainExactly listOf("MADHOUSE")
        show.startDate shouldBe ShowDate(2023, 9, 29)
        show.links shouldContainExactly listOf(ShowLink("Crunchyroll", "https://cr/frieren"))
        show.tags.single { it.spoiler }.name shouldBe "Twist"
    }

    @Test
    fun `parses characters with their Japanese voice actor and skips nameless ones`() {
        val cast = AniListShowClient.parse(body)!!.characters
        cast.map { it.person.name } shouldContainExactly listOf("Frieren", "Himmel")
        cast[0].role shouldBe "MAIN"
        cast[0].voiceActor shouldBe ShowPerson(10, "Atsumi Tanezaki", "https://img/a.jpg")
        cast[1].voiceActor.shouldBeNull()
        cast[1].person.image.shouldBeNull()
    }

    @Test
    fun `relations keep anime only, in story order, with English titles first`() {
        val relations = AniListShowClient.watchable(AniListShowClient.parse(body)!!.relations)
        relations.map { it.relation } shouldContainExactly listOf("SEQUEL", "SIDE_STORY")
        relations[0].title shouldBe "Frieren Season 2"
        relations[0].altTitle shouldBe "Sousou no Frieren 2nd Season"
        relations[0].malId shouldBe 59978
        relations[0].year shouldBe 2026
    }

    @Test
    fun `missing media or junk is null, and labels read naturally`() {
        AniListShowClient.parse("""{"data":{"Media":null}}""").shouldBeNull()
        AniListShowClient.parse("not json").shouldBeNull()
        AniListShowClient.humanize("SIDE_STORY") shouldBe "Side story"
        AniListShowClient.humanize("TV") shouldBe "TV"
        AniListShowClient.humanize("NOT_YET_RELEASED") shouldBe "Not yet released"
        AniListShowClient.humanize(null).shouldBeNull()
    }

    @Test
    fun `looks up by AniList id, then MAL id, then title`() = runTest {
        val bodies = mutableListOf<String>()
        val client = AniListShowClient(
            object : MediaHttp {
                override suspend fun get(url: String, headers: Map<String, String>) = MediaHttpResponse(404, "")
                override suspend fun postJson(
                    url: String,
                    body: String,
                    headers: Map<String, String>,
                ): MediaHttpResponse {
                    bodies += body
                    return MediaHttpResponse(200, this@AniListShowTest.body)
                }
            },
        )
        client.fetch(1, 2, "x")!!.id shouldBe 154587
        client.fetch(null, 52991, "x")
        client.fetch(null, null, "Frieren")
        client.fetch(null, null, null).shouldBeNull()
        bodies[0] shouldContain "\"id\":1"
        bodies[1] shouldContain "\"idMal\":52991"
        bodies[2] shouldContain "\"search\":\"Frieren\""
        bodies.size shouldBe 3
    }
}
