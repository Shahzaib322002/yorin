package mihon.feature.media.nuvio

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.assertions.withClue
import io.kotest.matchers.collections.shouldBeEmpty
import io.kotest.matchers.collections.shouldContainAll
import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldContain
import io.kotest.matchers.types.shouldBeInstanceOf
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import mihon.feature.media.runtime.MediaBridgeHttp
import mihon.feature.media.runtime.MediaBridgeRequest
import mihon.feature.media.runtime.MediaTestSupport
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File
import java.io.IOException
import java.util.zip.ZipInputStream

/**
 * The shared SkyStream-format cases (`contracts/fixtures/skystream/cases.json`): repositories read into the Yorin
 * form (CloudStream refused), `.sky` files opened, and plugins run behind the adapter through the real runtime.
 * Requests pass the app's network guard first; then the fixture server (`server/routes.json`) answers them.
 */
class SkyStreamFixturesTest {

    private val root: File = generateSequence(File(System.getProperty("user.dir")).absoluteFile) { it.parentFile }
        .map { File(it, "contracts/fixtures/skystream") }
        .first { it.isDirectory }

    private fun json(path: String) = Json.parseToJsonElement(File(root, path).readText()).jsonObject

    private val cases = json("cases.json")
    private val requested = mutableListOf<String>()

    private val server = Interceptor { chain ->
        val request = chain.request()
        synchronized(requested) { requested += request.url.toString() }
        val routes = json("server/routes.json")["routes"]!!.jsonArray.map { it.jsonObject }
        val route = routes.firstOrNull {
            it.string("method") == request.method && it.string("url") == request.url.toString()
        }
        val allowed = route?.get("requireHeaders")?.jsonObject.orEmpty()
            .all { (name, value) -> request.header(name) == value.jsonPrimitive.content }
        val (status, type, body) = when {
            route == null -> Triple(404, "text/plain", ByteArray(0))
            !allowed -> Triple(403, "text/plain", "missing header".toByteArray())
            else -> Triple(
                200,
                route.string("contentType"),
                File(File(root, "server"), route.string("file")).readBytes(),
            )
        }
        Response.Builder()
            .request(request)
            .protocol(Protocol.HTTP_1_1)
            .code(status)
            .message(if (status == 200) "OK" else "Status $status")
            .header("Content-Type", type)
            .body(body.toResponseBody(type.toMediaType()))
            .build()
    }

    private val client = OkHttpClient.Builder().addInterceptor(server).build()
    private val http = MediaBridgeHttp(client, maxBodyBytes = NuvioManifest.MAX_MANIFEST_BYTES)

    private fun environment(limits: NuvioLimits = NuvioLimits(providerTimeoutMs = cases.long("providerTimeoutMs"))) =
        MediaTestSupport.quickJsReady.let {
            NuvioEnvironment(
                client = client,
                prelude = { File("src/main/assets/nuvio/prelude.js").readText() },
                cryptoJs = { File("src/main/assets/nuvio/crypto-js.js").readText() },
                skyStream = { File(ADAPTER).readText() },
                limits = limits,
            )
        }

    /** What the app's fetch does: the guarded client, a 2xx or an [IOException]. */
    private suspend fun fetch(url: String): String {
        val response = http.send(MediaBridgeRequest(url = url))
        if (response.status !in 200..299) throw IOException("HTTP ${response.status} from $url")
        return response.body
    }

    private fun bytes(url: String): ByteArray {
        val call = client.newCall(okhttp3.Request.Builder().url(url).build()).execute()
        call.code shouldBe 200
        return call.body.bytes()
    }

    private suspend fun installed(env: NuvioEnvironment): Map<String, NuvioProvider> {
        val link = cases["repositories"]!!.jsonArray[0].jsonObject.string("link")
        val repo = SkyStream.loadRepository(link, ::fetch)
        return repo.manifest.providers.associate { entry ->
            val script = SkyStream.pluginJs(bytes(entry.filename))
            entry.id to NuvioProvider.from(entry.id, entry, script, env)
        }
    }

    @Test
    fun `the adapter is the desktop's`() {
        val desktop = File(root, "../../../apps/desktop/crates/yorin-nuvio/src/skystream.js")
        if (desktop.isFile) File(ADAPTER).readBytes().contentEquals(desktop.readBytes()) shouldBe true
    }

    @Test
    fun `repositories read as the cases say`(): Unit = runBlocking {
        for (case in cases["repositories"]!!.jsonArray.map { it.jsonObject }) {
            val link = case.string("link")
            val result = runCatching { SkyStream.loadRepository(link, ::fetch) }
            withClue(link) {
                val error = (case["error"] as? JsonPrimitive)?.content
                if (error != null) {
                    val refused = result.exceptionOrNull().shouldBeInstanceOf<NuvioRepositoryRefused>()
                    refused.reason shouldBe when (error) {
                        "cloudstream" -> NuvioRepositoryRefused.Reason.CLOUDSTREAM
                        "noMediaPlugins" -> NuvioRepositoryRefused.Reason.NO_MEDIA_PLUGINS
                        else -> error("unknown error $error")
                    }
                    return@withClue
                }
                val repo = result.getOrThrow()
                val want = case["expect"]!!.jsonObject
                repo.url shouldBe case.string("url")
                repo.manifest.name shouldBe want.string("name")
                repo.manifest.format shouldBe want.string("format")
                repo.manifest.isSkyStream shouldBe true
                (want["description"] as? JsonPrimitive)?.let { repo.manifest.description shouldBe it.content }
                repo.manifest.providers.map { it.id } shouldBe want.strings("providerIds")
                val form = Json.parseToJsonElement(repo.text).jsonObject
                (want["providers"] as? JsonObject)?.forEach { (id, expected) ->
                    val scraper = form["scrapers"]!!.jsonArray.map { it.jsonObject }.first { it.string("id") == id }
                    subset(id, expected.jsonObject, scraper)
                    val entry = repo.manifest.providers.first { it.id == id }
                    entry.skystream shouldBe scraper["skystream"]
                    val types = scraper["supportedTypes"]!!.jsonArray.map { it.jsonPrimitive.content }
                    entry.supports(NuvioMediaType.MOVIE) shouldBe ("movie" in types)
                    entry.supports(NuvioMediaType.TV) shouldBe ("tv" in types)
                }
            }
        }
    }

    @Test
    fun `sky files hold the plugin sources`() {
        val repo = File(root, "repo")
        File(repo, "plugins").listFiles()!!.filter(File::isDirectory).forEach { folder ->
            val pkg = Json.parseToJsonElement(File(folder, "plugin.json").readText()).jsonObject.string("packageName")
            val sky = File(repo, "dist/$pkg.sky").readBytes()
            withClue("$pkg: run pack.py") {
                SkyStream.pluginJs(sky) shouldBe File(folder, "plugin.js").readText()
                val json = ZipInputStream(sky.inputStream()).use { zip ->
                    generateSequence { zip.nextEntry }.first { it.name == "plugin.json" }
                    zip.readBytes().decodeToString()
                }
                json shouldBe File(folder, "plugin.json").readText()
            }
        }
        shouldThrow<IOException> { SkyStream.pluginJs("not a zip".toByteArray()) }
    }

    @Test
    fun `every case passes`(): Unit = runBlocking {
        val env = environment()
        val providers = installed(env)
        for (case in cases["cases"]!!.jsonArray.map { it.jsonObject }) {
            val name = case.string("name")
            val provider = providers.getValue(case.string("provider"))
            val title = (case["title"] as? JsonObject)?.let { t ->
                NuvioTitleHint(
                    title = t.string("title"),
                    originalTitle = (t["originalTitle"] as? JsonPrimitive)?.content,
                    year = (t["year"] as? JsonPrimitive)?.intOrNull,
                    tmdbId = (t["tmdbId"] as? JsonPrimitive)?.content,
                    imdbId = (t["imdbId"] as? JsonPrimitive)?.content,
                )
            }
            val started = System.currentTimeMillis()
            val result = runCatching {
                NuvioRuntime.run(env, provider, request(case["request"]!!.jsonObject), NuvioGlobals(title = title))
            }
            val error = case["error"] as? JsonObject
            withClue(name) {
                if (error != null) {
                    val failure = result.exceptionOrNull()
                    when (error.string("kind")) {
                        "timeout" -> {
                            failure.shouldBeInstanceOf<NuvioError.Timeout>()
                            (System.currentTimeMillis() - started < env.limits.providerTimeoutMs + 1_000) shouldBe true
                        }
                        "script" -> {
                            failure.shouldBeInstanceOf<NuvioError.Script>()
                            failure.message.orEmpty() shouldContain error.string("contains")
                        }
                        else -> error("unknown error kind")
                    }
                } else {
                    val streams = result.getOrThrow()
                    val expected = case["streams"]!!.jsonArray
                    withClue(streams.toString()) { streams.size shouldBe expected.size }
                    expected.zip(streams).forEachIndexed { index, (want, got) ->
                        subset("stream $index", want.jsonObject, got.toJson())
                    }
                }
            }
        }
        requested.filterNot { ".example.test/" in it }.shouldBeEmpty()
    }

    @Test
    fun `SkyStream repositories install, update and run with the title`(@TempDir directory: File): Unit = runBlocking {
        val plugins = NuvioPlugins(
            directory = directory,
            client = client,
            environment = environment(NuvioLimits(providerTimeoutMs = 8_000, overallTimeoutMs = 10_000)),
            keys = object : NuvioKeyStore {
                override fun get(): String? = null
                override fun set(key: String?) = Unit
            },
        )
        val cloudStream = cases["repositories"]!!.jsonArray[2].jsonObject.string("link")
        runCatching { plugins.preview(cloudStream) }.exceptionOrNull().shouldBeInstanceOf<NuvioRepositoryRefused>()
        val link = cases["repositories"]!!.jsonArray[0].jsonObject.string("link")
        plugins.preview(link).repos.single().manifest.isSkyStream shouldBe true
        plugins.add(link)
        val repo = plugins.repos.value!!.single()
        repo.manifest.isSkyStream shouldBe true
        repo.providers.all { it.ready && it.error == null } shouldBe true
        repo.providers.first { it.entry.id == "test.yorin.sky.slow" }.let { plugins.setEnabled(it, false) }

        val request = NuvioRequest("1001", NuvioMediaType.MOVIE)
        val title = NuvioTitleHint("Example Movie", year = 2020, tmdbId = "1001", imdbId = "tt0001001")
        val offer = plugins.offer(request, title)
        offer.streams.map { it.label }.toSet() shouldContainAll setOf("Sky JSON", "Sky HTML")
        plugins.repos.value!!.single().providers.first { it.entry.id == "test.yorin.sky.fails" }.error!! shouldContain
            "The site is offline"
        // Without the title there is nothing to search for.
        plugins.offer(request).streams.shouldBeEmpty()

        plugins.update(repo.url)
        plugins.repos.value!!.single().providers.map { it.entry.id } shouldBe repo.providers.map { it.entry.id }
        plugins.offer(request, title).streams.isNotEmpty() shouldBe true
        plugins.remove(repo.url)
        plugins.repos.value!!.shouldBeEmpty()
    }

    /** Only the expected fields are compared; numbers by value, and an expected `null` must be missing or null. */
    private fun subset(context: String, expected: JsonObject, actual: JsonObject) {
        expected.forEach { (field, want) ->
            val got = actual[field] ?: JsonNull
            if (field == "skystream" && want is JsonObject) {
                subset("$context.$field", want, got.jsonObject)
            } else {
                withClue("$context, field $field: $actual") { normalised(got) shouldBe normalised(want) }
            }
        }
    }

    private fun request(v: JsonObject) = NuvioRequest(
        tmdbId = v.string("tmdbId"),
        mediaType = NuvioMediaType.parse(v.string("mediaType"))!!,
        season = (v["season"] as? JsonPrimitive)?.intOrNull,
        episode = (v["episode"] as? JsonPrimitive)?.intOrNull,
    )

    private fun normalised(value: JsonElement): Any? = when (value) {
        is JsonNull -> null
        is JsonPrimitive -> if (value.isString) value.content else value.content.toDoubleOrNull() ?: value.content
        is JsonArray -> value.map(::normalised)
        is JsonObject -> value.mapValues { normalised(it.value) }
    }

    private fun JsonObject.string(key: String) = getValue(key).jsonPrimitive.content
    private fun JsonObject.long(key: String) = getValue(key).jsonPrimitive.long
    private fun JsonObject.strings(key: String) = getValue(key).jsonArray.map { it.jsonPrimitive.content }

    private companion object {
        const val ADAPTER = "src/main/assets/nuvio/skystream.js"
    }
}
