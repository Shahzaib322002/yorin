package mihon.feature.media.core

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class StreamFailoverTest {

    private fun stream(label: String, host: String, downloadId: String? = null) =
        MediaStream("https://$host/$label.m3u8", label = label, downloadId = downloadId)

    @Test
    fun `downloads first, then the remembered stream, then the rest with dead mirrors last`() {
        val ranked = listOf(
            stream("A", "dead.example"),
            stream("B", "ok.example"),
            stream("C", "ok.example"),
            stream("Saved", "dead.example", downloadId = "d"),
        )
        StreamFailover.order(ranked, rememberedLabel = "C") { "dead" in it.url }.map { it.label } shouldBe
            listOf("Saved", "C", "B", "A")
    }

    @Test
    fun `a remembered stream on a dead mirror waits its turn`() {
        val ranked = listOf(stream("A", "dead.example"), stream("B", "ok.example"))
        StreamFailover.order(ranked, rememberedLabel = "A") { "dead" in it.url }.map { it.label } shouldBe
            listOf("B", "A")
    }

    @Test
    fun `next skips tried urls and merge keeps the first copy of each url`() {
        val a = stream("A", "one.example")
        val b = stream("B", "two.example")
        StreamFailover.next(listOf(a, b), setOf(a.url)) shouldBe b
        StreamFailover.next(listOf(a, b), setOf(a.url, b.url)) shouldBe null
        StreamFailover.merge(listOf(a), listOf(a.copy(label = "dup"), b, b)) shouldBe listOf(a, b)
    }

    @Test
    fun `a host is dead after two failures in the window and comes back after a play or with time`() {
        var now = 0L
        val health = MirrorHealth(windowMs = 60_000, threshold = 2, now = { now })
        health.failed("https://cdn.example/a.m3u8")
        health.isDead("https://cdn.example/other.m3u8") shouldBe false
        health.failed("https://CDN.example:443/b.ts")
        health.isDead("https://cdn.example/c.m3u8") shouldBe true
        health.isDead("https://elsewhere.example/c.m3u8") shouldBe false

        health.played("https://cdn.example/c.m3u8")
        health.isDead("https://cdn.example/c.m3u8") shouldBe false

        health.failed("https://cdn.example/a")
        now = 30_000
        health.failed("https://cdn.example/a")
        health.isDead("https://cdn.example/a") shouldBe true
        now = 61_000
        health.isDead("https://cdn.example/a") shouldBe false
    }

    @Test
    fun `hosts are read without user info, port or path`() {
        MirrorHealth.host("https://user@Host.Example:8443/path?q#f") shouldBe "host.example"
        MirrorHealth.host("file:///sdcard/video.mp4") shouldBe null
        MirrorHealth.host("not a url") shouldBe null
    }
}
