package mihon.feature.media.stremio

import io.kotest.matchers.shouldBe
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.StreamPreferences
import mihon.feature.media.core.StreamRanker
import mihon.feature.media.core.VideoFileHints
import org.junit.jupiter.api.Test

class StremioStreamsTest {

    private val body = """
        {"streams":[
          {"name":"Add-on\n720p","title":"Show S01E02\n1.1 GB","url":"https://cdn.example/a/720.mp4",
           "behaviorHints":{"bingeGroup":"addon-720","notWebReady":true,
             "proxyHeaders":{"request":{"Referer":"https://site.example/","User-Agent":"UA"}}}},
          {"name":"Add-on 4K","url":"https://cdn.example/b/master.m3u8"},
          {"name":"Add-on","title":"Release.1080p.WEB","url":"https://cdn.example/c/stream",
           "behaviorHints":{"filename":"Release.1080p.WEB.mkv","videoSize":2000,"videoHash":"abc"},
           "subtitles":[{"id":"1","url":"https://subs.example/en.srt","lang":"eng"}]},
          {"title":"Official trailer","ytId":"dQw4w9WgXcQ"},
          {"title":"Watch on the site","externalUrl":"https://site.example/watch/1"},
          {"name":"Torrent 1080p","infoHash":"aaaa","fileIdx":1},
          {"name":"Torrent","infoHash":"bbbb"},
          {"name":"Magnet","url":"magnet:?xt=urn:btih:cccc"},
          {"name":"Nothing usable"}
        ]}
    """.trimIndent()

    @Test
    fun `urls play, trailers and external links become links, torrents are only counted`() {
        val offer = StremioStreams.offer("Add-on", StremioParser.streams(body))
        offer.hiddenTorrents shouldBe 3
        offer.streams.map { it.url } shouldBe listOf(
            "https://cdn.example/b/master.m3u8",
            "https://cdn.example/c/stream",
            "https://cdn.example/a/720.mp4",
        )
        offer.streams.map { it.label }.distinct() shouldBe listOf("Add-on")
        offer.links.map { it.url to it.trailer } shouldBe listOf(
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ" to true,
            "https://site.example/watch/1" to false,
        )
    }

    @Test
    fun `proxy headers, binge group, file hints and subtitles come along`() {
        val streams = StremioStreams.offer("Add-on", StremioParser.streams(body)).streams
        val mp4 = streams.first { it.url.endsWith("720.mp4") }
        mp4.headers shouldBe mapOf("Referer" to "https://site.example/", "User-Agent" to "UA")
        mp4.bingeGroup shouldBe "addon-720"
        mp4.quality shouldBe "720p"
        mp4.container shouldBe StreamContainer.MP4
        mp4.detail shouldBe "Show S01E02 · 1.1 GB"
        val mkv = streams.first { it.url.endsWith("/stream") }
        mkv.container shouldBe StreamContainer.MKV
        mkv.quality shouldBe "1080p"
        mkv.file shouldBe VideoFileHints("Release.1080p.WEB.mkv", 2000, "abc")
        mkv.subtitles.single().label shouldBe "English"
        streams.first { it.url.endsWith(".m3u8") }.quality shouldBe "2160p"
    }

    @Test
    fun `the next episode prefers the binge group the user is on`() {
        val a = MediaStream("https://x/1080.m3u8", quality = "1080p", label = "A", bingeGroup = "a-1080")
        val b = MediaStream("https://x/720.m3u8", quality = "720p", label = "A", bingeGroup = "a-720")
        val prefs = StreamPreferences(rememberedLabel = "A", supportsMkv = false)
        StreamRanker.rank(listOf(a, b), prefs).first().stream shouldBe a
        StreamRanker.rank(listOf(a, b), prefs.copy(bingeGroup = "a-720")).first().stream shouldBe b
        StremioStreams.preferGroup(listOf(a, b), "a-720") shouldBe listOf(b, a)
    }

    @Test
    fun `offers from several add-ons merge in order without duplicates`() {
        val first = StremioStreams.offer("One", StremioParser.streams(body))
        val second = StremioStreams.offer("Two", StremioParser.streams(body))
        val merged = first + second
        merged.streams.size shouldBe 3
        merged.hiddenTorrents shouldBe 6
    }

    @Test
    fun `subtitles from several add-ons are numbered per language`() {
        val refs = StremioStreams.subtitleRefs(
            StremioParser.subtitles(StremioFixtures.text("opensubtitles_subtitles.json")),
        )
        refs.size shouldBe 3
        refs.first().lang shouldBe "eng"
        refs.map { it.label }.distinct().size shouldBe refs.size
    }
}
