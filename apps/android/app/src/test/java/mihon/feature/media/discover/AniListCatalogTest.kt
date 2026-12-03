package mihon.feature.media.discover

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.matchers.collections.shouldHaveSize
import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldContain
import io.kotest.matchers.string.shouldNotContain
import kotlinx.coroutines.test.runTest
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.core.MediaHttpResponse
import org.junit.jupiter.api.Test
import java.time.LocalDate

class AniListCatalogTest {

    private val media = """
        {"id":154587,"idMal":52991,"title":{"romaji":"Sousou no Frieren","english":"Frieren: Beyond Journey's End",
        "native":"葬送のフリーレン","userPreferred":"Sousou no Frieren"},"synonyms":["Frieren"],"format":"TV",
        "status":"FINISHED","episodes":28,"season":"FALL","seasonYear":2023,"startDate":{"year":2023},
        "averageScore":91,"popularity":500000,"genres":["Adventure","Drama"],"isAdult":false,
        "coverImage":{"extraLarge":"https://img/xl.jpg","large":"https://img/l.jpg","color":"#e4a15d"},
        "bannerImage":"https://img/banner.jpg","description":"An elf<br><br>mage &amp; <i>friends</i>.",
        "nextAiringEpisode":{"episode":12,"airingAt":1700000000}}
    """.trimIndent()

    @Test
    fun `parses a trending page with every field`() {
        val body = """{"data":{"Page":{"pageInfo":{"hasNextPage":true},"media":[$media,{"x":1}]}}}"""
        val page = AniListParser.page(body)
        page.hasNextPage shouldBe true
        page.items shouldHaveSize 1
        val item = page.items.single()
        item.id shouldBe 154587
        item.idMal shouldBe 52991L
        item.title shouldBe "Sousou no Frieren"
        item.subtitle shouldBe "Frieren: Beyond Journey's End"
        item.cover shouldBe "https://img/xl.jpg"
        item.banner shouldBe "https://img/banner.jpg"
        item.description shouldBe "An elf\n\nmage & friends."
        item.nextAiringAtMs shouldBe 1_700_000_000_000
        item.titles shouldBe listOf("Sousou no Frieren", "Frieren: Beyond Journey's End", "Frieren")
        AniListParser.page("not json").items shouldBe emptyList()
    }

    @Test
    fun `season query sends only what is set and hides adult titles by default`() {
        val body = AniListQueries.browse(
            CatalogQuery(CatalogSort.POPULARITY_DESC, season = CatalogSeason.FALL, year = 2026),
            page = 2,
            perPage = 30,
        )
        body shouldContain "\"season\":\"FALL\""
        body shouldContain "\"seasonYear\":2026"
        body shouldContain "\"sort\":[\"POPULARITY_DESC\"]"
        body shouldContain "\"isAdult\":false"
        body shouldContain "\"page\":2"
        body shouldNotContain "\"genre\""
        AniListQueries.browse(CatalogQuery(adult = true), 1, 20) shouldNotContain "isAdult\":false"
    }

    @Test
    fun `seasons follow AniList's calendar`() {
        AniListQueries.seasonOf(LocalDate.of(2026, 11, 29)) shouldBe (CatalogSeason.FALL to 2026)
        AniListQueries.seasonOf(LocalDate.of(2027, 1, 2)) shouldBe (CatalogSeason.WINTER to 2027)
        AniListQueries.seasonOf(LocalDate.of(2026, 7, 1)) shouldBe (CatalogSeason.SUMMER to 2026)
    }

    @Test
    fun `parses the airing schedule and recommendations`() {
        val schedule = """{"data":{"Page":{"pageInfo":{"hasNextPage":false},"airingSchedules":[
            {"id":9,"episode":5,"airingAt":1700003600,"media":$media},{"id":10,"episode":1,"media":$media}]}}}"""
        val (entries, more) = AniListParser.schedule(schedule)
        more shouldBe false
        entries shouldHaveSize 1
        entries.single().episode shouldBe 5
        entries.single().airingAtMs shouldBe 1_700_003_600_000

        val recs = """{"data":{"Media":{"recommendations":{"nodes":[{"mediaRecommendation":$media},
            {"mediaRecommendation":null}]}}}}"""
        AniListParser.recommendations(recs).map { it.id } shouldBe listOf(154587)
    }

    private class FakeHttp(val responses: ArrayDeque<MediaHttpResponse>) : MediaHttp {
        var calls = 0
        override suspend fun get(url: String, headers: Map<String, String>) = throw UnsupportedOperationException()
        override suspend fun postJson(url: String, body: String, headers: Map<String, String>): MediaHttpResponse {
            calls++
            return responses.removeFirst()
        }
    }

    @Test
    fun `answers are cached for six hours`() = runTest {
        var now = 0L
        val ok = """{"data":{"Page":{"pageInfo":{"hasNextPage":false},"media":[$media]}}}"""
        val http = FakeHttp(ArrayDeque(listOf(MediaHttpResponse(200, ok), MediaHttpResponse(200, ok))))
        val client = AniListCatalogClient(http, MemoryCatalogCache(), now = { now }, sleep = {})
        client.browse(CatalogQuery()).items shouldHaveSize 1
        now += 5 * 60 * 60_000L
        client.browse(CatalogQuery())
        http.calls shouldBe 1
        now += 2 * 60 * 60_000L
        client.browse(CatalogQuery())
        http.calls shouldBe 2
    }

    @Test
    fun `a 429 blocks requests until Retry-After and serves stale answers meanwhile`() = runTest {
        var now = 0L
        val ok = """{"data":{"Page":{"pageInfo":{"hasNextPage":false},"media":[$media]}}}"""
        val limited = MediaHttpResponse(429, "", mapOf("retry-after" to "60"))
        val http = FakeHttp(ArrayDeque(listOf(MediaHttpResponse(200, ok), limited, MediaHttpResponse(200, ok))))
        val client =
            AniListCatalogClient(http, MemoryCatalogCache(), now = { now }, sleep = { now += it }, ttlMs = 1000)

        client.browse(CatalogQuery()).items shouldHaveSize 1
        now += 2000
        // Stale cache stands in for the rate-limited answer.
        client.browse(CatalogQuery()).items shouldHaveSize 1
        // Nothing cached for this one and AniList is still blocking: fail fast without a request.
        shouldThrow<AniListRateLimited> { client.browse(CatalogQuery(sort = CatalogSort.SCORE_DESC)) }
        http.calls shouldBe 2
        now += 61_000
        client.browse(CatalogQuery(sort = CatalogSort.SCORE_DESC)).items shouldHaveSize 1
        http.calls shouldBe 3
    }
}
