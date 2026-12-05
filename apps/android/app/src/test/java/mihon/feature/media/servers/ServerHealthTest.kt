package mihon.feature.media.servers

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.core.MediaHttpResponse
import mihon.feature.media.jellyfin.JellyfinParser
import org.junit.jupiter.api.Test
import java.io.IOException

class ServerHealthTest {

    private fun answering(status: Int) = MediaHttp { _, _ -> MediaHttpResponse(status, "{}") }

    @Test
    fun `answers and failures land in the map`() = runTest {
        val health = ServerHealth()
        health.track(1, answering(200)).get("u", emptyMap())
        health.states.value[1] shouldBe ServerStatus.SignedIn()

        health.track(1, answering(401)).get("u", emptyMap())
        health.states.value[1] shouldBe ServerStatus.SignedOut

        health.track(1, answering(503)).get("u", emptyMap())
        health.states.value[1] shouldBe ServerStatus.Unreachable

        val down = MediaHttp { _, _ -> throw IOException("no route") }
        shouldThrow<IOException> { health.track(2, down).get("u", emptyMap()) }
        health.states.value[2] shouldBe ServerStatus.Unreachable
    }

    @Test
    fun `an answer keeps the counts the server told`() = runTest {
        val health = ServerHealth()
        health.counts(1, 1240, 86)
        health.track(1, answering(200)).get("u", emptyMap())
        health.states.value[1] shouldBe ServerStatus.SignedIn(1240, 86)
        health.forget(1)
        health.states.value[1] shouldBe null
    }

    @Test
    fun `Jellyfin counts parse, a missing field is null`() {
        val json = Json.parseToJsonElement("""{"MovieCount":1240,"SeriesCount":86,"EpisodeCount":3000}""")
        JellyfinParser.counts(json).let { (it.movies to it.shows) shouldBe (1240 to 86) }
        JellyfinParser.counts(Json.parseToJsonElement("""{"MovieCount":5}""")).shows shouldBe null
    }
}
