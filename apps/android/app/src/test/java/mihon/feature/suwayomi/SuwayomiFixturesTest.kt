package mihon.feature.suwayomi

import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldNotContain
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.core.MediaHttpResponse
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows

/** `contracts/fixtures/suwayomi` against its answer key `expected.json`, as iOS and desktop check it. */
class SuwayomiFixturesTest {

    private fun text(name: String): String =
        requireNotNull(javaClass.getResource("/suwayomi/$name")) { "missing fixture $name" }.readText()

    private val e = Json.parseToJsonElement(text("expected.json")).jsonObject
    private val base = e.s("base")

    private fun JsonObject.s(key: String): String = this[key]!!.jsonPrimitive.content
    private fun JsonObject.sn(key: String): String? = this[key]?.jsonPrimitive?.contentOrNull
    private fun list(key: String) = e[key]!!.jsonArray.map { it.jsonObject }
    private fun data(name: String) = SuwayomiRules.data(200, text(name))

    @Test
    fun `addresses, ids and auth`() {
        for (c in list("normalizeUrl")) {
            SuwayomiRules.normalizeUrl(c.s("input")) shouldBe c.sn("output")
        }
        for (c in list("serverId")) {
            SuwayomiRules.serverId(c.s("url"), c.s("user")) shouldBe c["value"]!!.jsonPrimitive.long
        }
        for (c in list("sourceId")) {
            SuwayomiRules.sourceId(c["serverId"]!!.jsonPrimitive.long, c.s("remoteSourceId")) shouldBe
                c["value"]!!.jsonPrimitive.long
        }
        for (c in list("authHeader")) {
            SuwayomiRules.authHeader(c.s("user"), c.s("password")) shouldBe c.sn("value")
        }
        SuwayomiRules.GRAPHQL_PATH shouldBe e.s("graphqlPath")
    }

    @Test
    fun `about and sources`() {
        val about = SuwayomiRules.about(data("about.json"))
        about.name shouldBe e["about"]!!.jsonObject.s("name")
        about.version shouldBe e["about"]!!.jsonObject.s("version")

        val sources = SuwayomiRules.sources(data("sources.json"))
        sources.size shouldBe list("sources").size
        sources.zip(list("sources")).forEach { (got, want) ->
            got.id shouldBe want.s("id")
            got.name shouldBe want.s("name")
            got.lang shouldBe want.s("lang")
            got.displayName shouldBe want.s("displayName")
            got.iconUrl shouldBe want.sn("iconUrl")
            got.isNsfw shouldBe want["isNsfw"]!!.jsonPrimitive.boolean
            got.supportsLatest shouldBe want["supportsLatest"]!!.jsonPrimitive.boolean
        }
    }

    private fun checkManga(got: SuwayomiManga, want: JsonObject) {
        got.url shouldBe want.s("url")
        got.title shouldBe want.s("title")
        got.thumbnailUrl shouldBe want.sn("thumbnailUrl")
        got.status shouldBe want["status"]!!.jsonPrimitive.int
        got.genre shouldBe want.sn("genre")
        got.initialized shouldBe want["initialized"]!!.jsonPrimitive.boolean
        for (key in listOf("author", "artist", "description")) {
            if (key in want) {
                val value = when (key) {
                    "author" -> got.author
                    "artist" -> got.artist
                    else -> got.description
                }
                value shouldBe want.sn(key)
            }
        }
    }

    @Test
    fun `browse, manga, chapters and pages`() {
        val browse = SuwayomiRules.browse(base, data("browse.json"))
        val wantBrowse = e["browse"]!!.jsonObject
        browse.hasNextPage shouldBe wantBrowse["hasNextPage"]!!.jsonPrimitive.boolean
        browse.mangas.size shouldBe wantBrowse["mangas"]!!.jsonArray.size
        browse.mangas.zip(wantBrowse["mangas"]!!.jsonArray.map { it.jsonObject }).forEach { (g, w) -> checkManga(g, w) }

        checkManga(SuwayomiRules.mangaDetails(base, data("manga.json")), e["manga"]!!.jsonObject)

        val chapters = SuwayomiRules.chapters(data("chapters.json"))
        val wantChapters = list("chapters")
        chapters.size shouldBe wantChapters.size
        chapters.zip(wantChapters).forEach { (got, want) ->
            got.url shouldBe want.s("url")
            got.name shouldBe want.s("name")
            got.chapterNumber.toDouble() shouldBe want["chapterNumber"]!!.jsonPrimitive.double
            got.scanlator shouldBe want.sn("scanlator")
            got.dateUpload shouldBe want["dateUpload"]!!.jsonPrimitive.long
        }

        SuwayomiRules.pages(base, data("pages.json")) shouldBe e["pages"]!!.jsonArray.map { it.jsonPrimitive.content }
    }

    @Test
    fun extensions() {
        val got = SuwayomiRules.extensions(base, data("extensions.json"))
        val want = list("extensions")
        got.size shouldBe want.size
        got.zip(want).forEach { (g, w) ->
            g.pkgName shouldBe w.s("pkgName")
            g.name shouldBe w.s("name")
            g.isInstalled shouldBe w["isInstalled"]!!.jsonPrimitive.boolean
            g.hasUpdate shouldBe w["hasUpdate"]!!.jsonPrimitive.boolean
            g.iconUrl shouldBe w.sn("iconUrl")
        }
    }

    @Test
    fun errors() {
        assertThrows<SuwayomiException.GraphQl> { data("error.json") }.message shouldBe e.s("errorMessage")
        assertThrows<SuwayomiException.Unauthorized> { SuwayomiRules.data(401, "") }.message shouldBe
            "Wrong username or password"
        assertThrows<SuwayomiException.Unauthorized> { SuwayomiRules.data(403, "{}") }
        assertThrows<SuwayomiException.NotASuwayomiServer> { SuwayomiRules.data(200, "<html>Router</html>") }
            .message shouldBe "No Suwayomi server at this address"
    }

    private class Recorder(private val answer: String, private val status: Int = 200) : MediaHttp {
        var url = ""
        var body = ""
        var headers = emptyMap<String, String>()

        override suspend fun get(url: String, headers: Map<String, String>): MediaHttpResponse =
            throw UnsupportedOperationException()

        override suspend fun postJson(url: String, body: String, headers: Map<String, String>): MediaHttpResponse {
            this.url = url
            this.body = body
            this.headers = headers
            return MediaHttpResponse(status, answer)
        }
    }

    @Test
    fun `the client posts GraphQL with LongString variables and Basic auth`() = runTest {
        val http = Recorder(text("browse.json"))
        val auth = list("authHeader").first()
        val client = SuwayomiClient(http, base, auth.s("user"), auth.s("password"))
        val page = client.browse("7000000000000000001", SuwayomiBrowseType.SEARCH, 2, "moon")
        page.mangas.first().url shouldBe "412"
        http.url shouldBe base + e.s("graphqlPath")
        http.headers["Authorization"] shouldBe auth.s("value")
        val body = Json.parseToJsonElement(http.body).jsonObject
        body.s("query") shouldBe SuwayomiRules.BROWSE
        val variables = body["variables"]!!.jsonObject
        (variables["source"] as JsonPrimitive).isString shouldBe true
        variables.s("source") shouldBe "7000000000000000001"
        variables.s("type") shouldBe "SEARCH"
        variables["page"]!!.jsonPrimitive.int shouldBe 2
        variables.s("query") shouldBe "moon"
        client.toString() shouldNotContain auth.s("password")

        val anonymous = Recorder(text("about.json"))
        SuwayomiClient(anonymous, base, "", "").about().version shouldBe "v2.4.2373"
        anonymous.headers.containsKey("Authorization") shouldBe false
        val denied = runCatching { SuwayomiClient(Recorder("", 401), base, "u", "p").about() }.exceptionOrNull()
        (denied is SuwayomiException.Unauthorized) shouldBe true
    }
}
