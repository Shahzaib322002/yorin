package mihon.feature.media.runtime

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldContain
import io.kotest.matchers.string.shouldStartWith
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import mihon.feature.media.core.SkipSegment
import mihon.feature.media.core.SkipType
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.SubtitleRef
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assumptions.assumeTrue
import org.junit.jupiter.api.Test
import java.io.File

class MediaRuntimeTest {

    private val requested = mutableListOf<String>()
    private val opened = mutableListOf<MediaSourceHost>()

    @AfterEach
    fun close() = opened.forEach { it.close() }

    private val probeDir: File = createTempDir()

    private fun createTempDir(): File = kotlin.io.path.createTempDirectory("media-probe").toFile().apply {
        File(this, "challenge.html").writeText(
            "<html><head><title>Just a moment...</title></head><body><div id=\"cf-browser-verification\"></div></body></html>",
        )
        File(this, "ok.json").writeText("""{"ok":true}""")
        deleteOnExit()
    }

    private val routes = listOf(
        MediaTestSupport.Route("https://probe.test/cf", "challenge.html", status = 403),
        MediaTestSupport.Route(
            "https://probe.test/mitigated",
            "ok.json",
            headers = mapOf("cf-mitigated" to "challenge"),
        ),
        MediaTestSupport.Route("https://probe.test/ok", "ok.json"),
    )

    private fun load(
        script: String = PROBE,
        settings: MediaSettingsStore = InMemoryMediaSettingsStore(),
        callTimeoutMs: Long = 20_000,
    ): MediaSourceHost {
        val client = MediaTestSupport.client(MediaTestSupport.fixtureInterceptor(routes, probeDir, requested))
        return runBlocking {
            MediaSourceHost.load(
                MediaTestSupport.prelude,
                script,
                "probe",
                mediaSourceId("https://repo.test/media.json", "probe"),
                settings,
                MediaTestSupport.environment(client, callTimeoutMs),
            )
        }.also { opened += it }
    }

    // The prelude

    @Test
    fun `bundled prelude matches the extension repo's pin`() {
        val assets = File("src/main/assets/media")
        val prelude = File(assets, "media-prelude.js").readBytes()
        val pin = File(assets, "media-prelude.sha256").readText().trim().substringBefore(' ')
        MediaPrelude.sha256(prelude) shouldBe pin
        pin shouldBe MediaPrelude.SHA256
        MediaPrelude.verified(String(prelude)) // does not throw
        shouldThrow<MediaLoadException> { MediaPrelude.verified(String(prelude) + "\n") }
    }

    @Test
    fun `bundled prelude equals the extension repo checkout when one is next to this repo`() {
        val upstream = File("../../tachiyomi-ios-extensions/sdk/media/media-prelude.sha256")
        assumeTrue(upstream.exists())
        upstream.readText().trim().substringBefore(' ') shouldBe MediaPrelude.SHA256
    }

    // Registration

    @Test
    fun `describes a Zangetsu-format script and fills in what it leaves out`() {
        val host = load()
        host.description.format shouldBe "zangetsu"
        host.description.mediaApi shouldBe 1
        host.name shouldBe "Probe"
        host.description.settings.map { it.key } shouldContainExactly listOf("token", "quality")
        host.description.settings.first().isSecret shouldBe true
        runBlocking {
            host.getHome() shouldBe emptyList()
            host.getEpisodes("show-1").map { it.number } shouldBe listOf(1.0, 2.0)
            val detail = host.getDetail("show-1")
            detail.malId shouldBe 52991
            detail.item.title shouldBe "Show"
            detail.raw["subtitleSkewSeconds"]?.jsonPrimitive?.content shouldBe "1.5"
        }
    }

    @Test
    fun `runs a Zangetsu-format provider`() {
        val dir = File(MediaTestSupport.root, "en.testmedia")
        val spec = Json.parseToJsonElement(File(dir, "tests.json").readText()).jsonObject
        // The Zangetsu copy still requests the site's old domain
        val routes = MediaTestSupport.routes(spec).map {
            it.copy(url = it.url.replace("https://media.example.test", "https://old.media.example.test"))
        }
        val client = MediaTestSupport.client(MediaTestSupport.fixtureInterceptor(routes, dir, requested))
        val script = File(MediaTestSupport.root, "zangetsu/testmedia.js").readText()
        val host = runBlocking {
            MediaSourceHost.load(
                MediaTestSupport.prelude,
                script,
                "testmedia",
                1L,
                InMemoryMediaSettingsStore(),
                MediaTestSupport.environment(client),
            )
        }.also { opened += it }
        host.description.format shouldBe "zangetsu"
        val results = runBlocking { host.search("test show") }
        (results.isNotEmpty()) shouldBe true
        results.first().title shouldStartWith "Test Show"
    }

    @Test
    fun `refuses a script that is not a media source`() {
        shouldThrow<MediaLoadException> { load("function getInfo() { return {name: 'x'}; }") }
        shouldThrow<MediaLoadException> { load("this is not javascript") }
    }

    // Results

    @Test
    fun `maps normalised video sources to MediaCore streams`() {
        val streams = runBlocking { load().getVideoSources("ep-1") }
        streams.size shouldBe 2
        val hls = streams[0]
        hls.url shouldBe "https://cdn.test/v/master.m3u8"
        hls.container shouldBe StreamContainer.HLS
        hls.quality shouldBe "auto"
        hls.kind shouldBe StreamKind.DUB
        hls.headers shouldBe mapOf("Referer" to "https://probe.test/", "Origin" to "https://probe.test")
        hls.subtitles shouldBe listOf(SubtitleRef("https://cdn.test/en.vtt", "English", "en"))
        hls.skips shouldBe listOf(SkipSegment(SkipType.OP, 1500, 90000), SkipSegment(SkipType.ED, 1300000, 1390000))
        streams[1].container shouldBe StreamContainer.MP4
        streams[1].kind shouldBe StreamKind.SUB
        streams[1].quality shouldBe "720p"
    }

    // Bridge: timers, AES, settings

    @Test
    fun `timers fire in order and cleared timers never fire`() {
        val items = runBlocking { load().search("timers") }
        items.map { it.id } shouldBe listOf("a", "b")
    }

    @Test
    fun `aesDecrypt goes through the host's javax crypto`() {
        val items = runBlocking { load().search("aes") }
        items.map { it.title } shouldBe listOf("6bc1bee22e409f96e93d7e117393172a", "hello media")
    }

    @Test
    fun `settings reach the script and secrets are stored as secrets`() {
        val stored = mutableMapOf<String, Pair<JsonElement, Boolean>>()
        val store = object : MediaSettingsStore {
            override fun values() = stored.mapValues { it.value.first }
            override fun set(key: String, value: JsonElement?, secret: Boolean) {
                if (value == null) stored.remove(key) else stored[key] = value to secret
            }
            override fun clear() = stored.clear()
        }
        store.set("quality", JsonPrimitive("1080p"), secret = false)
        val host = load(settings = store)
        runBlocking {
            host.search("settings").single().title shouldBe "1080p|none"
            host.setSetting("token", JsonPrimitive("s3cret"))
            stored["token"]!!.second shouldBe true
            stored["quality"]!!.second shouldBe false
            host.search("settings").single().title shouldBe "1080p|s3cret"
            host.setSetting("quality", null)
            host.search("settings").single().title shouldBe "none|s3cret"
        }
        host.settingValues().keys shouldBe setOf("token")
    }

    // Errors

    @Test
    fun `a Cloudflare page becomes ChallengeRequired, never a solve`() {
        val host = load()
        val error = shouldThrow<ChallengeRequired> { runBlocking { host.search("challenge") } }
        error.host shouldBe "probe.test"
        error.url shouldBe "https://probe.test/"
        shouldThrow<ChallengeRequired> { runBlocking { host.search("mitigated") } }
        // Only one request each: nothing retried or solved
        requested.count { it.endsWith("/cf") } shouldBe 1
    }

    @Test
    fun `maps invoke error strings`() {
        (mediaInvokeError("challenge: example.org is showing a Cloudflare or captcha check") as ChallengeRequired)
            .url shouldBe "https://example.org/"
        val error = mediaInvokeError("TestMedia search failed: boom\nError: boom\n at x") as SourceError
        error.message shouldBe "TestMedia search failed: boom"
        error.details shouldBe "Error: boom\n at x"
    }

    @Test
    fun `a source error carries the source's message`() {
        val error = shouldThrow<SourceError> { runBlocking { load().search("throw") } }
        error.message shouldBe "Probe search failed: probe exploded"
    }

    @Test
    fun `local addresses are refused by the prelude and the host`() {
        val error = shouldThrow<SourceError> { runBlocking { load().search("local") } }
        error.message!! shouldContain "refused"
        requested.none { "127.0.0.1" in it } shouldBe true
    }

    @Test
    fun `a call that never finishes times out`() {
        val host = load(callTimeoutMs = 300)
        val error = shouldThrow<MediaCallTimeout> { runBlocking { host.search("hang") } }
        error.method shouldBe "search"
    }

    @Test
    fun `cancelling a call leaves the context usable`() {
        val host = load()
        runBlocking {
            val pending = async { host.search("hang") }
            delay(100)
            pending.cancel()
            withTimeout(5_000) { host.search("timers").map { it.id } } shouldBe listOf("a", "b")
        }
    }

    @Test
    fun `the HTML parser is available to SDK code`() {
        runBlocking { load().search("html").single().title } shouldBe "Hello"
    }

    @Test
    fun `fetch sees lower-case headers, cookies and status as the bridge promises`() {
        val client = OkHttpClient.Builder().addInterceptor(
            Interceptor { chain ->
                okhttp3.Response.Builder().request(chain.request()).protocol(okhttp3.Protocol.HTTP_1_1)
                    .code(404).message("Not Found")
                    .addHeader("X-Thing", "a").addHeader("X-Thing", "b")
                    .addHeader("Set-Cookie", "a=1; Path=/").addHeader("Set-Cookie", "b=2; Path=/")
                    .body("body".toByteArray().toResponseBody(null))
                    .build()
            },
        ).build()
        val host = runBlocking {
            MediaSourceHost.load(
                MediaTestSupport.prelude,
                PROBE,
                "probe",
                2L,
                InMemoryMediaSettingsStore(),
                MediaTestSupport.environment(client),
            )
        }.also { opened += it }
        val result =
            runBlocking { host.invoke("search", listOf(JsonPrimitive("fetch"), JsonPrimitive(1), JsonPrimitive(""))) }
        val obj = result.jsonArray.single().jsonObject
        obj["title"]!!.jsonPrimitive.content shouldBe "404|a, b|a=1; Path=/,b=2; Path=/|Ym9keQ==|false"
    }

    companion object {
        /** A Zangetsu-format probe: plain global functions over the prelude's globals. */
        private val PROBE = """
            function getInfo() { return { name: "Probe", lang: "en", baseUrl: "https://probe.test", type: "anime", version: "1.0.0" }; }
            function getSettings() {
              return [
                { key: "token", label: "Token", type: "secret", default: "" },
                { key: "quality", label: "Quality", type: "enum", default: "720p", options: [{ value: "720p", label: "720p" }, { value: "1080p", label: "1080p" }] },
              ];
            }
            const item = (t) => ({ id: t, title: t, url: t });
            async function search(query) {
              if (query === "timers") {
                const order = [];
                await new Promise((resolve) => {
                  setTimeout(() => order.push("b"), 40);
                  setTimeout(() => order.push("a"), 5);
                  const cancelled = setTimeout(() => order.push("never"), 10);
                  clearTimeout(cancelled);
                  setTimeout(resolve, 80);
                });
                return order.map(item);
              }
              if (query === "aes") {
                const hex = await aesDecrypt({ mode: "cbc", keyHex: "2b7e151628aed2a6abf7158809cf4f3c",
                  ivHex: "000102030405060708090a0b0c0d0e0f", dataB64: "dkmrrIEZskbO6Y6bEukZfQ==", padding: "none", output: "hex" });
                const text = await aesDecrypt({ mode: "ecb", keyHex: "000102030405060708090a0b0c0d0e0f", ivHex: "",
                  dataB64: "${pkcs7Vector()}" });
                return [item(hex), item(text)];
              }
              if (query === "settings") {
                const bag = __settings[__SOURCE_ID] || {};
                return [item((bag.quality || "none") + "|" + (bag.token || "none"))];
              }
              if (query === "challenge") { await fetch("https://probe.test/cf"); return []; }
              if (query === "mitigated") { await fetch("https://probe.test/mitigated"); return []; }
              if (query === "throw") throw new Error("probe exploded");
              if (query === "local") { await fetch("http://127.0.0.1:8080/"); return []; }
              if (query === "hang") return new Promise(() => {});
              if (query === "html") return [item(__host.parseHtml("<p class='x'>Hello</p>", "https://probe.test/").selectFirst("p.x").text())];
              if (query === "fetch") {
                const r = await fetch("https://probe.test/anything", { responseType: "base64", followRedirects: false });
                return [item([r.status, r.headers["x-thing"], r.setCookie.join(","), r.body, r.ok].join("|"))];
              }
              return [];
            }
            async function getDetail(url) {
              return { id: url, title: "Show", url, malId: 52991, subtitleSkewSeconds: 1.5,
                episodes: [{ id: "e1", number: 1, title: "One", url: "ep-1" }, { id: "e2", number: 2, title: "Two", url: "ep-2" }] };
            }
            async function getVideoSources(url) {
              return [
                { url: "https://cdn.test/v/master.m3u8", headers: { Referer: "https://probe.test/", Origin: "https://probe.test" }, kind: "dub",
                  subtitles: [{ url: "https://cdn.test/en.vtt", lang: "en", label: "English" }],
                  skips: [{ type: "intro", start: 1.5, end: 90 }, { type: "outro", start: 1300, end: 1390 }] },
                { url: "https://cdn.test/v/file.mp4", quality: "720p", headers: { Referer: "https://probe.test/" } },
                { title: "no url, dropped" },
              ];
            }
        """.trimIndent()

        /** "hello media" encrypted with AES-128-ECB/PKCS#7 under key 000102…0f. */
        private fun pkcs7Vector(): String {
            val cipher = javax.crypto.Cipher.getInstance("AES/ECB/PKCS5Padding")
            cipher.init(
                javax.crypto.Cipher.ENCRYPT_MODE,
                javax.crypto.spec.SecretKeySpec(ByteArray(16) { it.toByte() }, "AES"),
            )
            return java.util.Base64.getEncoder().encodeToString(cipher.doFinal("hello media".toByteArray()))
        }
    }
}
