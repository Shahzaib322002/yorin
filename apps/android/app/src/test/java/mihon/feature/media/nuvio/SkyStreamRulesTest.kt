package mihon.feature.media.nuvio

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldContain
import io.kotest.matchers.string.shouldEndWith
import io.kotest.matchers.string.shouldStartWith
import io.kotest.matchers.types.shouldBeInstanceOf
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Test
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/** The repository, `.sky` and composition rules of docs/CLOUDSTREAM_SKYSTREAM.md, as desktop checks them. */
class SkyStreamRulesTest {

    @Test
    fun `repositories and lists are told apart`() {
        SkyStream.classify(
            "https://r.example.test/x/repo.json",
            """{"name":"R","pluginLists":["https://r.example.test/p.json","dist/q.json","ftp://no"]}""",
        ) shouldBe SkyStream.Source.Repository(
            name = "R",
            description = null,
            lists = listOf("https://r.example.test/p.json", "https://r.example.test/x/dist/q.json"),
        )
        SkyStream.classify("https://r.example.test/p.json", """[{"packageName":"a.b.c"}]""")
            .shouldBeInstanceOf<SkyStream.Source.PluginList>()
        SkyStream.classify("https://r.example.test/p.json", """[{"url":"https://r.example.test/A.cs3"}]""")
            .shouldBeInstanceOf<SkyStream.Source.PluginList>()
        SkyStream.classify("https://r.example.test/m.json", """{"scrapers":[]}""") shouldBe SkyStream.Source.Nuvio
        SkyStream.classify("https://r.example.test/m.json", """[{"id":"a"}]""") shouldBe SkyStream.Source.Nuvio
        SkyStream.classify("https://r.example.test/m.json", "not json") shouldBe SkyStream.Source.Nuvio
        SkyStream.isCloudStreamLink(" CloudStreamRepo://r.example.test/repo.json") shouldBe true
        SkyStream.isCloudStreamLink("https://r.example.test/repo.json") shouldBe false
    }

    @Test
    fun `categories map to types`() {
        SkyStream.typesOf(emptyList()) shouldBe listOf("movie", "tv")
        SkyStream.typesOf(listOf("Movie", "TV Series")) shouldBe listOf("movie", "tv")
        SkyStream.typesOf(listOf("Asian-Drama")) shouldBe listOf("tv")
        SkyStream.typesOf(listOf("Anime", "Live")) shouldBe null
    }

    @Test
    fun `the Yorin form keeps SkyStream plugins only`() {
        val entries = Json.parseToJsonElement(
            """[
                {"name":"CS","internalName":"CS","url":"https://r.example.test/CS.cs3"},
                {"packageName":"a.b","name":"AB","version":2,"authors":["X","Y"],"categories":["Movie"],
                 "iconUrl":"javascript:x","url":"https://r.example.test/a.b.sky"},
                {"packageName":"a.b","name":"Again","url":"https://r.example.test/again.sky"},
                {"packageName":"no.url"},
                {"packageName":"c d!","url":"https://r.example.test/c.sky",
                 "providers":[{"id":"x y","name":"XY","baseUrl":"https://x.example.test"},{"id":"z"},{"name":"no id"}]}
            ]""",
        ).jsonArray
        val form = Json.parseToJsonElement(
            SkyStream.yorinForm("https://r.example.test/repo.json", null, "D", entries),
        ).jsonObject
        val manifest = NuvioManifest.parse(form.toString())
        manifest.name shouldBe "r.example.test"
        manifest.description shouldBe "D"
        manifest.isSkyStream shouldBe true
        manifest.providers.map { it.id } shouldBe listOf("a.b", "cd.xy", "cd.z")
        val ab = manifest.providers[0]
        ab.version shouldBe "2"
        ab.author shouldBe "X, Y"
        ab.logo shouldBe null
        ab.supports(NuvioMediaType.TV) shouldBe false
        ab.filename shouldBe "https://r.example.test/a.b.sky"
        val injected = ab.skystream!!
        injected["url"] shouldBe null
        injected["packageName"] shouldBe JsonPrimitive("a.b")
        manifest.providers[1].name shouldBe "XY"
        manifest.providers[1].skystream!!["baseUrl"] shouldBe JsonPrimitive("https://x.example.test")
        manifest.providers[2].name shouldBe "z"
        manifest.providers[2].skystream!!["providerId"] shouldBe JsonPrimitive("z")

        fun refused(json: String) = shouldThrow<NuvioRepositoryRefused> {
            SkyStream.yorinForm("https://r.example.test/repo.json", "R", null, Json.parseToJsonElement(json).jsonArray)
        }.reason
        refused("""[{"internalName":"A","url":"https://r.example.test/A.cs3"}]""") shouldBe
            NuvioRepositoryRefused.Reason.CLOUDSTREAM
        refused("""[{"packageName":"a","categories":["Anime"],"url":"https://r.example.test/a.sky"}]""") shouldBe
            NuvioRepositoryRefused.Reason.NO_MEDIA_PLUGINS
        NuvioRepositoryRefused(NuvioRepositoryRefused.Reason.CLOUDSTREAM).message shouldBe
            "This is a CloudStream repository. CloudStream extensions are Android code made for the CloudStream " +
            "app, and Yorin can't run them. Yorin runs Nuvio and SkyStream plugins."
        shouldThrow<NuvioManifestException> {
            SkyStream.yorinForm("https://r.example.test/repo.json", "R", null, Json.parseToJsonElement("[]").jsonArray)
        }
    }

    @Test
    fun `a repository whose lists all fail is the first error`(): Unit = runBlocking {
        val body = """{"pluginLists":["https://r.example.test/a.json","https://r.example.test/b.json"]}"""
        val error = shouldThrow<IOException> {
            SkyStream.readRepository("https://r.example.test/repo.json", body) { url ->
                if (url.endsWith("a.json")) throw IOException("HTTP 404 from r.example.test") else "{}"
            }
        }
        error.message shouldBe "HTTP 404 from r.example.test"
        shouldThrow<NuvioRepositoryRefused> {
            SkyStream.loadRepository("cloudstreamrepo://r.example.test/repo.json") { error("no fetch expected") }
        }
    }

    @Test
    fun `sky files give their plugin js`() {
        fun zip(vararg files: Pair<String, ByteArray>): ByteArray {
            val out = ByteArrayOutputStream()
            ZipOutputStream(out).use { zip ->
                files.forEach { (name, data) ->
                    zip.putNextEntry(ZipEntry(name))
                    zip.write(data)
                    zip.closeEntry()
                }
            }
            return out.toByteArray()
        }
        SkyStream.pluginJs(zip("plugin.json" to "{}".toByteArray(), "plugin.js" to "var é;".toByteArray())) shouldBe
            "var é;"
        shouldThrow<IOException> { SkyStream.pluginJs(zip("plugin.json" to ByteArray(2))) }.message shouldBe
            "The .sky file has no plugin.js"
        shouldThrow<IOException> { SkyStream.pluginJs(zip("plugin.js" to byteArrayOf(0xC3.toByte()))) }.message shouldBe
            "plugin.js is not UTF-8 text"
        shouldThrow<IOException> { SkyStream.pluginJs(zip("plugin.js" to ByteArray(SkyStream.MAX_SKY_BYTES + 1))) }
            .message shouldBe "plugin.js is larger than 4 MB"
        shouldThrow<IOException> { SkyStream.pluginJs(ByteArray(10)) }.message shouldBe
            "The .sky file is not a ZIP archive"
    }

    @Test
    fun `composed code wraps the plugin`() {
        val code = SkyStream.compose(
            buildJsonObject {
                put("name", "P")
                put("baseUrl", "https://p.example.test")
            },
            "function search() {}",
            "/* adapter */",
        )
        code shouldStartWith "/* adapter */\n;(function (manifest) {\nfunction search() {}\n;module.exports = " +
            "__yorinSky.provider("
        code shouldContain "})({\"name\":\"P\",\"baseUrl\":\"https://p.example.test\"});"
        code shouldEndWith "});\n"
    }

    @Test
    fun `the title hint leaves out what it doesn't know`() {
        NuvioTitleHint("Example", year = 2020).toJson().toString() shouldBe """{"title":"Example","year":2020}"""
    }
}
