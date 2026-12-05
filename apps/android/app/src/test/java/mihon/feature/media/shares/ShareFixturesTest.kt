package mihon.feature.media.shares

import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldNotContain
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.core.MediaHttpResponse
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows

/** `contracts/fixtures/webdav` against its answer key `expected.json`, as iOS and desktop check it. */
class ShareFixturesTest {

    private fun text(name: String): String =
        requireNotNull(javaClass.getResource("/webdav/$name")) { "missing fixture $name" }.readText()

    private val e = Json.parseToJsonElement(text("expected.json")).jsonObject

    private fun JsonObject.s(key: String): String = this[key]!!.jsonPrimitive.content
    private fun list(key: String) = e[key]!!.jsonArray.map { it.jsonObject }

    private fun entry(x: ShareEntry): JsonElement = JsonObject(
        mapOf(
            "name" to JsonPrimitive(x.name),
            "path" to JsonPrimitive(x.path),
            "folder" to JsonPrimitive(x.folder),
            "size" to (x.size?.let { JsonPrimitive(it) } ?: JsonNull),
            "subtitles" to JsonArray(
                x.subtitles.map {
                    JsonObject(
                        mapOf(
                            "name" to JsonPrimitive(it.name),
                            "path" to JsonPrimitive(it.path),
                            "lang" to (it.lang?.let(::JsonPrimitive) ?: JsonNull),
                        ),
                    )
                },
            ),
        ),
    )

    /** Numbers compared as longs (`8123456789` stays exact). */
    private fun norm(v: JsonElement): JsonElement = when (v) {
        is JsonObject -> JsonObject(v.mapValues { norm(it.value) })
        is JsonArray -> JsonArray(v.map(::norm))
        is JsonPrimitive -> if (!v.isString) v.contentOrNull?.toLongOrNull()?.let(::JsonPrimitive) ?: v else v
        else -> v
    }

    @Test
    fun `urls, names, ids and auth`() {
        for (c in list("sourceId")) {
            ShareRules.sourceId(ShareKind.from(c.s("kind")), c.s("url"), c.s("user")) shouldBe
                c["value"]!!.jsonPrimitive.long
        }
        for (c in list("normalizeShareUrl")) {
            ShareRules.normalizeWebDav(c.s("input")) shouldBe c["output"]!!.jsonPrimitive.contentOrNull
        }
        for (c in list("normalizeSmbUrl")) {
            val got = ShareRules.normalizeSmb(c.s("input"))
            got?.url shouldBe c["output"]!!.jsonPrimitive.contentOrNull
            if (got != null) {
                got.host shouldBe c.s("host")
                got.share shouldBe c.s("share")
                got.path shouldBe c.s("path")
            }
        }
        for (c in list("shareName")) ShareRules.shareName(c.s("url")) shouldBe c.s("name")
        for (c in list("basicAuth")) {
            ShareRules.basicAuth(c.s("user"), c.s("password")) shouldBe c["header"]!!.jsonPrimitive.contentOrNull
        }
        for (c in list("fileUrl")) {
            ShareRules.fileUrl(c.s("base"), c.s("path"), c["folder"]!!.jsonPrimitive.boolean) shouldBe c.s("url")
        }
        val propfind = e["propfind"]!!.jsonObject
        WebDavPropfind.BODY shouldBe propfind.s("body")
        WebDavPropfind.CONTENT_TYPE shouldBe propfind["headers"]!!.jsonObject.s("Content-Type")
    }

    @Test
    fun `listings, search and titles`() {
        val listings = list("listings")
        for (c in listings) {
            val entries = WebDavPropfind.entries(text(c.s("file")), c.s("base"), c.s("folder"))
            norm(JsonArray(entries.map(::entry))) shouldBe norm(c["entries"]!!)
        }
        for (c in list("search")) {
            val listing = listings.first { it.s("file") == c.s("file") }
            val entries = WebDavPropfind.entries(text(c.s("file")), listing.s("base"), listing.s("folder"))
            ShareRules.search(entries, c.s("query")).map { it.name } shouldBe
                c["names"]!!.jsonArray.map { it.jsonPrimitive.content }
        }
        for (c in list("titles")) ShareRules.fileTitle(c.s("name")) shouldBe c.s("title")
        assertThrows<WebDavPropfind.NotMultistatus> { WebDavPropfind.parse("<html><body>Hi</body></html>") }
    }

    private class Stub(val status: Int, val body: String) : MediaHttp {
        val sent = mutableListOf<Triple<String, Map<String, String>, String>>()

        override suspend fun get(url: String, headers: Map<String, String>) = MediaHttpResponse(status, body)

        override suspend fun propfind(url: String, body: String, headers: Map<String, String>): MediaHttpResponse {
            sent += Triple(url, headers, body)
            return MediaHttpResponse(status, this.body)
        }
    }

    @Test
    fun `client lists with auth and maps errors`() = runTest {
        val stream = e["stream"]!!.jsonObject
        val stub = Stub(207, text(stream.s("file")))
        val client = WebDavClient(stub, stream.s("base"), "sample-user", "not-a-real-pass")
        val entries = client.list(stream.s("folder"))
        val (url, headers, body) = stub.sent.single()
        url shouldBe stream.s("base") + "/Movies/"
        headers["Depth"] shouldBe "1"
        headers["Authorization"] shouldBe "Basic c2FtcGxlLXVzZXI6bm90LWEtcmVhbC1wYXNz"
        body shouldBe WebDavPropfind.BODY
        url shouldNotContain "not-a-real-pass"
        client.toString() shouldNotContain "not-a-real-pass"
        val played = client.stream(entries.first { it.name == stream.s("name") })
        played.url shouldBe stream.s("url")
        played.subtitles.map { it.url to it.lang } shouldBe stream["subtitles"]!!.jsonArray.map {
            it.jsonObject.s("url") to it.jsonObject["lang"]!!.jsonPrimitive.contentOrNull
        }
        played.subtitles.map { ShareRules.extension(it.url).let { ext -> if (ext == "ssa") "ass" else ext } } shouldBe
            stream["subtitles"]!!.jsonArray.map { it.jsonObject.s("format") }

        for ((status, body, type) in listOf(
            Triple(401, "", ShareException.Unauthorized::class),
            Triple(404, "", ShareException.NotFound::class),
            Triple(405, "", ShareException.NotWebDav::class),
            Triple(200, "<html></html>", ShareException.NotWebDav::class),
            Triple(500, "", ShareException.Http::class),
        )) {
            val failing = WebDavClient(Stub(status, body), "https://nas.example.invalid/dav", "", "")
            val error = runCatching { failing.list("/") }.exceptionOrNull()
            (error?.let { it::class }) shouldBe type
            failing.headers() shouldBe emptyMap()
        }
    }

    @Test
    fun `byte ranges for the SMB bridge`() {
        SmbBridge.byteRange(null, 100) shouldBe (0L to 99L)
        SmbBridge.byteRange("bytes=10-", 100) shouldBe (10L to 99L)
        SmbBridge.byteRange("bytes=10-19", 100) shouldBe (10L to 19L)
        SmbBridge.byteRange("bytes=-30", 100) shouldBe (70L to 99L)
        SmbBridge.byteRange("bytes=90-500", 100) shouldBe (90L to 99L)
        SmbBridge.byteRange("bytes=100-", 100) shouldBe null
        SmbBridge.byteRange("items=0-1", 100) shouldBe null
        SmbAccount(ShareRules.normalizeSmb("nas.local/Media/Movies")!!, "u", "secret").let {
            it.remote("/A/b.mkv") shouldBe "Movies\\A\\b.mkv"
            it.remote("/") shouldBe "Movies"
            it.toString() shouldNotContain "secret"
        }
    }
}
