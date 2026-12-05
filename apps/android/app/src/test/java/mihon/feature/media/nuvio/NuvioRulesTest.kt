package mihon.feature.media.nuvio

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import mihon.feature.media.core.TorrentMagnet
import org.junit.jupiter.api.Test

/** The manifest, URL, stream and title rules of docs/NUVIO_PLUGINS.md, as desktop checks them. */
class NuvioRulesTest {

    @Test
    fun `links become manifest URLs`() {
        NuvioManifest.manifestUrl("https://repo.example.test/plugins/") shouldBe
            "https://repo.example.test/plugins/manifest.json"
        NuvioManifest.manifestUrl("https://repo.example.test/plugins") shouldBe
            "https://repo.example.test/plugins/manifest.json"
        NuvioManifest.manifestUrl("https://repo.example.test/x/manifest.json#top") shouldBe
            "https://repo.example.test/x/manifest.json"
        NuvioManifest.manifestUrl("repo.example.test/p?ref=main") shouldBe
            "https://repo.example.test/p/manifest.json?ref=main"
        NuvioManifest.manifestUrl("https://github.com/someone/plugins/blob/main/manifest.json") shouldBe
            "https://raw.githubusercontent.com/someone/plugins/main/manifest.json"
        shouldThrow<NuvioManifestException> { NuvioManifest.manifestUrl("ftp://repo.example.test/m.json") }
    }

    @Test
    fun `provider files resolve against the manifest`() {
        val m = "https://repo.example.test/plugins/manifest.json"
        NuvioManifest.providerUrl(m, "providers/a.js") shouldBe "https://repo.example.test/plugins/providers/a.js"
        NuvioManifest.providerUrl(m, "/providers/a.js") shouldBe "https://repo.example.test/plugins/providers/a.js"
        NuvioManifest.providerUrl("https://repo.example.test/p/manifest.json?token=1", "a.js") shouldBe
            "https://repo.example.test/p/a.js"
        NuvioManifest.providerUrl(m, "https://cdn.example.test/b.js") shouldBe "https://cdn.example.test/b.js"
        NuvioManifest.providerUrl(m, "file:///etc/passwd") shouldBe null
        NuvioManifest.providerUrl(m, "../../secret.js") shouldBe null
    }

    @Test
    fun `manifests parse leniently`() {
        val m = NuvioManifest.parse(
            """{"name":"Repo","version":"1.0.0","scrapers":[
                {"id":"a","name":"A","filename":"providers/a.js","supportedTypes":["movie","series"],
                 "disabledPlatforms":["android"]},
                {"id":"b","name":"B","supportedPlatforms":["ios"]},
                {"id":"a","name":"Again","filename":"x.js"},
                {"id":"bad id!","name":"X","filename":"x.js"},
                {"id":"c","name":"C","filename":"c.js","enabled":false}
            ]}""",
        )
        m.providers.map { it.id } shouldBe listOf("a", "b", "c")
        val a = m.providers[0]
        (a.wantsSeries && a.supports(NuvioMediaType.TV) && a.supports(NuvioMediaType.MOVIE)) shouldBe true
        a.disabledOn(NuvioManifest.PLATFORM) shouldBe true
        m.providers[1].filename shouldBe "b.js"
        m.providers[1].disabledOn(NuvioManifest.PLATFORM) shouldBe true
        NuvioPlugins.defaultEnabled(m.providers[2]) shouldBe false
        NuvioManifest.parse("[]").providers.size shouldBe 0
        shouldThrow<NuvioManifestException> { NuvioManifest.parse("""{"name":"x"}""") }
    }

    @Test
    fun `streams read leniently`() {
        fun stream(json: String) = NuvioStreams.normalize(Json.parseToJsonElement(json))
        val hash = "0123456789abcdef0123456789abcdef01234567"
        val magnet = stream(
            """{"url":"magnet:?xt=urn:btih:${hash.uppercase()}&tr=udp%3A%2F%2Ft.example.test%3A80","fileIdx":2}""",
        )!!
        magnet.url shouldBe "magnet:?xt=urn:btih:$hash&so=2"
        magnet.sources shouldBe listOf("tracker:udp://t.example.test:80")
        val hinted = """{"url":"https://a.test/a.mp4","behaviorHints":{"proxyHeaders":{"request":{"Origin":"o"}}}}"""
        stream(hinted)!!.headers shouldBe mapOf("Origin" to "o")
        stream("""{"url":"javascript:alert(1)"}""") shouldBe null
        stream("\"https://a.example.test\"") shouldBe null
        NuvioStreams.qualityLabel("4K HDR") shouldBe "2160p"
        NuvioStreams.qualityLabel("720") shouldBe "720p"
        NuvioStreams.qualityLabel("Auto") shouldBe null
        NuvioStreams.sizeBytes("1.5 GB") shouldBe 1_610_612_736L
        NuvioStreams.sizeBytes("700MB") shouldBe 734_003_200L
    }

    @Test
    fun `plugin streams play like add-on streams`() {
        val http = PluginStream(
            url = "https://cdn.example.test/a.m3u8",
            name = "Provider A",
            title = "Example Movie (2020)\nServer 1",
            quality = "1080",
            size = "1.4 GB",
            headers = mapOf("Referer" to "https://embed.example.test/"),
        )
        val offer = NuvioStreams.offer("Provider A", listOf(http))
        val played = offer.streams.single()
        played.label shouldBe "Provider A"
        played.quality shouldBe "1080p"
        played.headers["Referer"] shouldBe "https://embed.example.test/"
        played.file?.videoSize shouldBe 1_503_238_553L

        val hash = "0123456789abcdef0123456789abcdef01234567"
        val torrent = http.copy(url = "magnet:?xt=urn:btih:$hash", infoHash = hash, seeders = 42)
        val torrents = NuvioStreams.offer("Provider A", listOf(torrent))
        torrents.streams.size shouldBe 0
        torrents.hiddenTorrents shouldBe 1
        torrents.torrents.single().torrent!!.infoHash shouldBe TorrentMagnet.infoHash(hash)
        torrents.torrents.single().torrent!!.seeders shouldBe 42
    }

    @Test
    fun `titles are asked by TMDB id`(): Unit = runBlocking {
        val noLookup: suspend (String) -> String? = { error("no lookup expected") }
        val fight = mapOf("tmdb" to "550")
        val movie = NuvioTitles.request(NuvioMediaType.MOVIE, fight, "movie/tt0137523", 0.0, 1.0, noLookup)
        movie shouldBe NuvioRequest("550", NuvioMediaType.MOVIE)
        NuvioTitles.request(NuvioMediaType.TV, emptyMap(), "series/tt0903747:2:5", 0.0, 1.0) { "1396" } shouldBe
            NuvioRequest("1396", NuvioMediaType.TV, 2, 5)
        NuvioTitles.request(NuvioMediaType.TV, mapOf("tmdb" to "1396"), "src/ep-7", 0.0, 7.0, noLookup) shouldBe
            NuvioRequest("1396", NuvioMediaType.TV, 1, 7)
        NuvioTitles.request(NuvioMediaType.MOVIE, emptyMap(), "movie/tt0137523", 0.0, 1.0) { null } shouldBe null
        NuvioTitles.request(NuvioMediaType.MOVIE, emptyMap(), "src/123", 0.0, 1.0, noLookup) shouldBe null
    }
}
