package mihon.feature.media.aniyomi

import eu.kanade.tachiyomi.animesource.model.Hoster
import eu.kanade.tachiyomi.animesource.model.Video
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Test

class AniyomiHostersTest {

    private val a = Hoster(hosterName = "A")
    private val b = Hoster(hosterName = "B")
    private val c = Hoster(hosterName = "C")
    private val d = Hoster(hosterName = "D", lazy = true)

    @Test
    fun `hosters still loading after the grace period are listed as rows to resolve later`(): Unit = runBlocking {
        val video = Video(videoUrl = "https://a/1.m3u8", videoTitle = "1080p")
        val failed = CompletableDeferred<List<Video>>().apply { completeExceptionally(RuntimeException("down")) }
        val rows = AniyomiHosters.rows(
            listOf(a, b, c, d, Hoster(hosterName = "E")),
            listOf(
                CompletableDeferred(listOf(video)),
                CompletableDeferred(),
                failed,
                null,
                CompletableDeferred(emptyList()),
            ),
            graceMs = 50,
        )
        rows shouldBe listOf(
            AniyomiHosters.Row.Listed(0, a, listOf(video)),
            AniyomiHosters.Row.Waiting(1, b),
            AniyomiHosters.Row.Waiting(3, d),
        )
    }

    @Test
    fun `the best video is the preferred one, then the source's order, and failures move on`(): Unit = runBlocking {
        val first = Video(videoUrl = "u1", videoTitle = "720p")
        val preferred = Video(videoUrl = "u2", videoTitle = "1080p", preferred = true)
        val third = Video(videoUrl = "u3", videoTitle = "480p")
        val order = AniyomiHosters.bestOrder(listOf(first, preferred, third))
        order shouldBe listOf(preferred, first, third)

        val asked = mutableListOf<String>()
        val resolved = AniyomiHosters.firstResolved(order) { video ->
            asked += video.videoUrl
            when (video.videoUrl) {
                "u2" -> throw RuntimeException("extractor broke")
                "u1" -> null
                else -> video.copy(videoUrl = "https://real/${video.videoUrl}")
            }
        }
        resolved?.videoUrl shouldBe "https://real/u3"
        asked shouldBe listOf("u2", "u1", "u3")
    }

    @Test
    fun `a resolved video without a URL doesn't count`(): Unit = runBlocking {
        val video = Video(videoUrl = "u")
        AniyomiHosters.firstResolved(listOf(video)) { it.copy(videoUrl = "null") } shouldBe null
    }

    @Test
    fun `refs survive encoding and find their hoster again`() {
        val ref = AniyomiHosters.Ref("/watch/ep-1?x=1|2", 1, "Stream|Tape", 3)
        AniyomiHosters.Ref.decode(ref.encode()) shouldBe ref
        val hosterRow = AniyomiHosters.Ref("/ep", 0, "A", null)
        AniyomiHosters.Ref.decode(hosterRow.encode()) shouldBe hosterRow
        AniyomiHosters.Ref.decode("garbage") shouldBe null

        AniyomiHosters.hosterIndex(listOf(a, b), AniyomiHosters.Ref("/ep", 1, "B", null)) shouldBe 1
        // The list changed order since: found by name.
        AniyomiHosters.hosterIndex(listOf(b, c, a), AniyomiHosters.Ref("/ep", 0, "A", null)) shouldBe 2
        AniyomiHosters.hosterIndex(listOf(b), AniyomiHosters.Ref("/ep", 0, "A", null)) shouldBe null
    }
}
