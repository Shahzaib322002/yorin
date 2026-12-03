package mihon.feature.media.core

import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldContain
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Test

class AniListAiringTest {

    @Test
    fun `countdowns read like iOS`() {
        val minute = 60_000L
        AniListAiring.countdown(30_000) shouldBe "<1m"
        AniListAiring.countdown(-5 * minute) shouldBe "<1m"
        AniListAiring.countdown(12 * minute) shouldBe "12m"
        AniListAiring.countdown((4 * 60 + 12) * minute) shouldBe "4h 12m"
        AniListAiring.countdown(((2 * 24 + 4) * 60 + 59) * minute) shouldBe "2d 4h"
    }

    @Test
    fun `parses next airing episodes and skips titles without one`() {
        val body = """{"data":{"Page":{"media":[
            {"id":1,"nextAiringEpisode":{"episode":12,"airingAt":1700000000}},
            {"id":2,"nextAiringEpisode":null}
        ]}}}"""
        AniListAiring.parse(body) shouldBe listOf(NextAiring(1, 12, 1_700_000_000_000))
        AniListAiring.parse("nope") shouldBe emptyList()
    }

    @Test
    fun `posts the ids as GraphQL variables and is empty on failure`() = runTest {
        var sent = ""
        val ok = AniListAiring(
            object : MediaHttp {
                override suspend fun get(url: String, headers: Map<String, String>) = MediaHttpResponse(404, "")
                override suspend fun postJson(
                    url: String,
                    body: String,
                    headers: Map<String, String>,
                ): MediaHttpResponse {
                    sent = body
                    return MediaHttpResponse(500, "")
                }
            },
        )
        ok.nextAiring(listOf(5, 5, 7)) shouldBe emptyList()
        sent shouldContain "\"ids\":[5,7]"
        AniListAiring { _, _ -> MediaHttpResponse(200, "") }.nextAiring(listOf(1)) shouldBe emptyList()
    }
}
