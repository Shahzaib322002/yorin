package mihon.feature.media.nuvio

import io.kotest.assertions.withClue
import io.kotest.matchers.collections.shouldBeEmpty
import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldContain
import io.kotest.matchers.types.shouldBeInstanceOf
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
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
import java.security.MessageDigest

/**
 * The shared Nuvio-format cases (`contracts/fixtures/nuvio/cases.json`) through the real runtime. Requests pass the
 * app's network guard first; then the fixture server (`server/routes.json`) answers them in place of the network.
 */
class NuvioFixturesTest {

    private val root: File = generateSequence(File(System.getProperty("user.dir")).absoluteFile) { it.parentFile }
        .map { File(it, "contracts/fixtures/nuvio") }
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

    private fun environment(limits: NuvioLimits = NuvioLimits(providerTimeoutMs = cases.long("providerTimeoutMs"))) =
        MediaTestSupport.quickJsReady.let {
            NuvioEnvironment(
                client = client,
                prelude = { File("src/main/assets/nuvio/prelude.js").readText() },
                cryptoJs = { File("src/main/assets/nuvio/crypto-js.js").readText() },
                skyStream = { File("src/main/assets/nuvio/skystream.js").readText() },
                limits = limits,
            )
        }

    private val manifestUrl get() = NuvioManifest.manifestUrl(cases.string("repoLink"))

    private fun fetched(url: String): String {
        val call = client.newCall(okhttp3.Request.Builder().url(url).build()).execute()
        call.code shouldBe 200
        return call.body.string()
    }

    private fun installed(): Pair<NuvioManifest, Map<String, NuvioProvider>> {
        val manifest = NuvioManifest.parse(fetched(manifestUrl))
        val providers = manifest.providers.associate { entry ->
            val code = fetched(NuvioManifest.providerUrl(manifestUrl, entry.filename)!!)
            entry.id to NuvioProvider(entry.id, entry.name, code, entry.wantsSeries)
        }
        return manifest to providers
    }

    @Test
    fun `the bundled scripts are the desktop's`() {
        sha256(File("src/main/assets/nuvio/crypto-js.js").readBytes()) shouldBe
            "ee02257ffbaf0a9b481c7039b0f3bb20c360c9674fe4be8b38ae709b2ea59bbe"
        val desktop = File(root, "../../../apps/desktop/crates/yorin-nuvio/src/prelude.js")
        if (desktop.isFile) File("src/main/assets/nuvio/prelude.js").readText() shouldBe desktop.readText()
    }

    @Test
    fun `the manifest reads as the cases say`() {
        manifestUrl shouldBe cases.string("manifestUrl")
        val (manifest, _) = installed()
        val want = cases["manifest"]!!.jsonObject
        manifest.name shouldBe want.string("name")
        manifest.version shouldBe want.string("version")
        manifest.providers.map { it.id } shouldBe want.strings("providerIds")
        want["providerUrls"]!!.jsonObject.forEach { (id, url) ->
            val entry = manifest.providers.first { it.id == id }
            NuvioManifest.providerUrl(manifestUrl, entry.filename) shouldBe url.jsonPrimitive.content
        }
        manifest.providers.forEach { p ->
            withClue(p.id) {
                !p.enabled shouldBe (p.id in want.strings("offByRepository"))
                p.disabledOn("desktop") shouldBe (p.id in want.strings("notOnDesktop"))
                p.disabledOn(NuvioManifest.PLATFORM) shouldBe (p.id in want.strings("notOnPhones"))
                p.wantsSeries shouldBe (p.id in want.strings("series"))
                !p.supports(NuvioMediaType.TV) shouldBe (p.id in want.strings("moviesOnly"))
            }
        }
    }

    @Test
    fun `every case passes`(): Unit = runBlocking {
        val env = environment()
        val (_, providers) = installed()
        for (case in cases["cases"]!!.jsonArray.map { it.jsonObject }) {
            val name = case.string("name")
            val provider = providers.getValue(case.string("provider"))
            val key = (case["globals"] as? JsonObject)?.get("TMDB_API_KEY")?.jsonPrimitive?.content
            val started = System.currentTimeMillis()
            val request = request(case["request"]!!.jsonObject)
            val result = runCatching { NuvioRuntime.run(env, provider, request, NuvioGlobals(key)) }
            val error = case["error"] as? JsonObject
            withClue(name) {
                if (error != null) {
                    val failure = result.exceptionOrNull()
                    when (error.string("kind")) {
                        "timeout" -> {
                            failure.shouldBeInstanceOf<NuvioError.Timeout>()
                            val elapsed = System.currentTimeMillis() - started
                            (elapsed < env.limits.providerTimeoutMs + 1_000) shouldBe true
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
                    streams.size shouldBe expected.size
                    expected.zip(streams).forEachIndexed { index, (want, got) ->
                        val actual = got.toJson()
                        want.jsonObject.forEach { (field, value) ->
                            withClue("stream $index, field $field: $actual") {
                                val gotValue = actual[field] ?: JsonNull
                                normalised(gotValue) shouldBe normalised(value)
                            }
                        }
                    }
                }
            }
        }
        // Nothing reached the network but example.test hosts: the probes were refused before any request.
        requested.filterNot { ".example.test/" in it }.shouldBeEmpty()
    }

    @Test
    fun `providers run in parallel and failures stay on their row`(): Unit = runBlocking {
        val env = environment(NuvioLimits(providerTimeoutMs = 3_000, overallTimeoutMs = 1_500))
        val (_, providers) = installed()
        val ids = listOf("example-slow", "example-json", "example-loop", "example-throws", "example-junk")
        val started = System.currentTimeMillis()
        val outcomes = NuvioRuntime.runAll(
            env,
            ids.map { providers.getValue(it) to NuvioGlobals("fixture-key") },
            NuvioRequest("1001", NuvioMediaType.MOVIE),
        )
        (System.currentTimeMillis() - started < 2_500) shouldBe true
        outcomes.map { it.providerId } shouldBe ids
        outcomes[0].result.exceptionOrNull().shouldBeInstanceOf<NuvioError.Timeout>()
        outcomes[1].result.getOrThrow().size shouldBe 2
        outcomes[2].result.exceptionOrNull().shouldBeInstanceOf<NuvioError.Timeout>()
        outcomes[3].result.exceptionOrNull().shouldBeInstanceOf<NuvioError.Script>()
        outcomes[4].result.getOrThrow().size shouldBe 1
    }

    @Test
    fun `bad providers fail on their own`(): Unit = runBlocking {
        val env = environment(NuvioLimits(providerTimeoutMs = 3_000, memoryBytes = 16L * 1024 * 1024))
        val request = NuvioRequest("1001", NuvioMediaType.MOVIE)
        suspend fun fails(code: String) =
            runCatching { NuvioRuntime.run(env, NuvioProvider("bad", "Bad", code, false), request, NuvioGlobals()) }
                .exceptionOrNull()
        fails("function getStreams( {").shouldBeInstanceOf<NuvioError.Script>()
        fails("module.exports = {};")!!.message.orEmpty() shouldContain "getStreams"
        fails("module.exports = { getStreams: () => 42 };").shouldBeInstanceOf<NuvioError.Script>()
        fails("module.exports = { getStreams: () => { const a = []; for (;;) a.push('x'.repeat(1e6)); } };")
            .shouldBeInstanceOf<NuvioError>()
        val code = "function getStreams() { return [{ url: 'https://a.test/x.mp4' }]; }"
        val global = NuvioRuntime.run(
            env,
            NuvioProvider("global", "Global", code, false),
            request,
            NuvioGlobals(),
        )
        global.size shouldBe 1
    }

    @Test
    fun `plugins install, run and keep torrents apart`(@TempDir directory: File): Unit = runBlocking {
        val plugins = NuvioPlugins(
            directory = directory,
            client = client,
            // Room for a busy machine: the slow and looping providers are switched off below, so nothing waits this long.
            environment = environment(NuvioLimits(providerTimeoutMs = 8_000, overallTimeoutMs = 10_000)),
            keys = object : NuvioKeyStore {
                override fun get() = "fixture-key"
                override fun set(key: String?) = Unit
            },
        )
        plugins.add(cases.string("repoLink"))
        val repo = plugins.repos.value!!.single()
        repo.url shouldBe cases.string("manifestUrl")
        repo.providers.first { it.entry.id == "example-off" }.enabled shouldBe false
        repo.providers.first { it.entry.id == "example-mobile-only" }.enabled shouldBe true
        repo.providers.filter { it.entry.id != "example-off" }.all { it.ready } shouldBe true
        // The slow and looping providers are switched off so the list answers quickly.
        repo.providers.filter { it.entry.id in setOf("example-slow", "example-loop") }
            .forEach { plugins.setEnabled(it, false) }
        val offer = plugins.offer(NuvioRequest("1001", NuvioMediaType.MOVIE))
        // Example Mobile Only runs the JSON script: its streams are the same URLs, listed once.
        offer.streams.map { it.label }.toSet() shouldBe
            setOf("Example JSON", "Example HTML", "Example Junk", "Example Sandbox")
        offer.streams.first { it.url.endsWith("index.m3u8") }.headers["Referer"] shouldBe "https://embed.example.test/"
        offer.streams.first { it.url.endsWith("master.m3u8") }.quality shouldBe "1080p"
        offer.hiddenTorrents shouldBe 2
        offer.torrents.size shouldBe 2
        offer.torrents.first().quality shouldBe "2160p"
        plugins.repos.value!!.single().providers.first { it.entry.id == "example-throws" }.error!! shouldContain "404"

        // A script changed on disk doesn't run.
        File(directory, "scripts").listFiles()!!.forEach { it.appendText("\n// changed") }
        plugins.update(repo.url)
        plugins.offer(NuvioRequest("1001", NuvioMediaType.MOVIE)).streams.isNotEmpty() shouldBe true
        File(directory, "scripts").listFiles()!!.forEach { it.appendText("\n// changed") }
        // Any switch forgets the remembered answers.
        plugins.setEnabled(repo.providers.first { it.entry.id == "example-junk" }, true)
        plugins.offer(NuvioRequest("1001", NuvioMediaType.MOVIE)).streams.shouldBeEmpty()

        plugins.remove(repo.url)
        plugins.repos.value!!.shouldBeEmpty()
    }

    private fun request(v: JsonObject) = NuvioRequest(
        tmdbId = v.string("tmdbId"),
        mediaType = NuvioMediaType.parse(v.string("mediaType"))!!,
        season = (v["season"] as? JsonPrimitive)?.intOrNull,
        episode = (v["episode"] as? JsonPrimitive)?.intOrNull,
    )

    /** Numbers compare by value whatever their JSON spelling. */
    private fun normalised(value: kotlinx.serialization.json.JsonElement): Any? = when (value) {
        is JsonNull -> null
        is JsonPrimitive -> if (value.isString) value.content else value.content.toDoubleOrNull() ?: value.content
        is JsonArray -> value.map(::normalised)
        is JsonObject -> value.mapValues { normalised(it.value) }
    }

    private fun JsonObject.string(key: String) = getValue(key).jsonPrimitive.content
    private fun JsonObject.long(key: String) = getValue(key).jsonPrimitive.long
    private fun JsonObject.strings(key: String) = getValue(key).jsonArray.map { it.jsonPrimitive.content }

    private fun sha256(data: ByteArray) =
        MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it) }
}
