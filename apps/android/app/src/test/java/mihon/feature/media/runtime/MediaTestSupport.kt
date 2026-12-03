package mihon.feature.media.runtime

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.Locale

/** Fixture transport, environment and the Node harness's expectations (scripts/lib/media-runner.mjs). */
internal object MediaTestSupport {

    val root: File = File(javaClass.classLoader!!.getResource("mediasources/media.json")!!.toURI()).parentFile

    /** The bundled prelude; unit tests run with the app module as working directory. */
    val prelude: String by lazy { File("src/main/assets/media/media-prelude.js").readText() }

    private val SEGMENT = Regex("""\.(ts|m4s|aac|m4a|m4v|mp4|fmp4|cmfv|cmfa|mkv|webm)$""", RegexOption.IGNORE_CASE)

    data class Route(
        val url: String,
        val file: String,
        val status: Int = 200,
        val headers: Map<String, String> = emptyMap(),
    )

    fun routes(spec: JsonObject): List<Route> = (spec["routes"] as? JsonArray).orEmpty().map {
        val obj = it.jsonObject
        Route(
            url = obj["url"]!!.jsonPrimitive.content,
            file = obj["file"]!!.jsonPrimitive.content,
            status = obj["status"]?.jsonPrimitive?.content?.toInt() ?: 200,
            headers = (obj["headers"] as? JsonObject).orEmpty().mapValues { (_, v) -> v.jsonPrimitive.content },
        )
    }

    /** Exact URL routes (fragment ignored); anything else is a 404 naming the URL. Segment requests fail. */
    fun fixtureInterceptor(
        routes: List<Route>,
        directory: File,
        requested: MutableList<String>,
    ) = Interceptor { chain ->
        val request = chain.request()
        val url = request.url
        synchronized(requested) { requested += "${request.method} $url" }
        if (SEGMENT.containsMatchIn(url.encodedPath)) throw IOException("segment requested: $url")
        val route = routes.firstOrNull { it.url.substringBefore('#').toHttpUrlOrNull() == url }
        val (status, type, body) = if (route == null) {
            Triple(404, "text/plain", "No fixture for $url".toByteArray())
        } else {
            val type = when {
                route.file.endsWith(".json") -> "application/json"
                route.file.endsWith(".m3u8") -> "application/vnd.apple.mpegurl"
                route.file.endsWith(".vtt") -> "text/vtt"
                else -> "text/html; charset=utf-8"
            }
            Triple(route.status, type, File(directory, route.file).readBytes())
        }
        val builder = Response.Builder()
            .request(request)
            .protocol(Protocol.HTTP_1_1)
            .code(status)
            .message(if (status == 200) "OK" else "Status $status")
            .header("Content-Type", type)
        route?.headers?.forEach { (name, value) -> builder.addHeader(name, value) }
        builder.body(body.toResponseBody(type.toMediaType())).build()
    }

    fun client(interceptor: Interceptor): OkHttpClient = OkHttpClient.Builder().addInterceptor(interceptor).build()

    fun environment(
        client: OkHttpClient,
        callTimeoutMs: Long = 60_000,
        log: MutableList<String>? = null,
    ): MediaHostEnvironment {
        quickJsReady
        return MediaHostEnvironment(
            client = client,
            scope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
            callTimeoutMs = callTimeoutMs,
            log = { level, message -> log?.let { synchronized(it) { it += "$level: $message" } } },
        )
    }

    /** Points quickjs-kt at its desktop library from quickjs-kt-jvm, as JsExtensionConformanceTest does. */
    val quickJsReady by lazy {
        val os = System.getProperty("os.name").lowercase(Locale.ROOT)
        val arch = if (System.getProperty("os.arch") in setOf("aarch64", "arm64")) "aarch64" else "x64"
        val (platform, file) = when {
            "mac" in os -> "macos" to "libquickjs.dylib"
            "windows" in os -> "windows" to "libquickjs.dll"
            else -> "linux" to "libquickjs.so"
        }
        val directory = Files.createTempDirectory("quickjs").toFile().apply { deleteOnExit() }
        val library = File(directory, file).apply { deleteOnExit() }
        javaClass.classLoader!!.getResourceAsStream("jni/${platform}_$arch/$file")!!
            .use { input -> library.outputStream().use { input.copyTo(it) } }
        System.setProperty("com.dokar.quickjs.library.path", directory.absolutePath)
        System.setProperty("com.dokar.quickjs.library.name", file)
    }

    /** mediaArgs in media-runner.mjs: defaults so a case gives only what matters. */
    fun args(call: String, given: List<JsonElement>): List<JsonElement> {
        fun at(i: Int, default: JsonElement) = given.getOrNull(i) ?: default
        val empty = JsonObject(emptyMap())
        return when (call) {
            "search" -> listOf(at(0, JsonPrimitive("")), at(1, JsonPrimitive(1)), at(2, empty))
            "getHome" -> listOf(at(0, empty))
            "getHomePage" -> listOf(at(0, JsonPrimitive("")), at(1, JsonPrimitive(2)), at(2, empty))
            "getDetail", "getEpisodes", "getVideoSources" -> listOf(at(0, JsonPrimitive("")), at(1, empty))
            else -> given
        }
    }

    /** checkMediaExpectations in media-runner.mjs. */
    fun check(call: String, result: JsonElement, expect: JsonObject): List<String> {
        val failures = mutableListOf<String>()
        val list = result as? JsonArray
        val obj = result as? JsonObject
        val episodes: JsonArray? = when (call) {
            "getDetail" -> obj?.get("episodes") as? JsonArray ?: JsonArray(emptyList())
            "getEpisodes" -> list ?: JsonArray(emptyList())
            else -> null
        }
        for ((name, wanted) in expect) {
            when (name) {
                "minResults" -> if (list == null || list.size < wanted.jsonPrimitive.content.toInt()) {
                    failures += "expected at least $wanted result(s), got ${list?.size}"
                }
                "firstTitleMatches" -> {
                    val title = (list?.firstOrNull() as? JsonObject)?.text("title").orEmpty()
                    if (!Regex(wanted.jsonPrimitive.content, RegexOption.IGNORE_CASE).containsMatchIn(title)) {
                        failures += "first title \"$title\" does not match /$wanted/i"
                    }
                }
                "titleMatches" -> {
                    val title = obj?.text("title").orEmpty()
                    if (!Regex(wanted.jsonPrimitive.content, RegexOption.IGNORE_CASE).containsMatchIn(title)) {
                        failures += "title \"$title\" does not match /$wanted/i"
                    }
                }
                "hasEpisodes" -> if (episodes.isNullOrEmpty() == wanted.jsonPrimitive.booleanOrNull) {
                    failures += "expected episodes = $wanted, got ${episodes?.size ?: 0}"
                }
                "malId" -> {
                    val malId = obj?.get("malId")
                    if (!equal(malId, wanted)) failures += "malId = $malId, expected $wanted"
                }
                "count" -> {
                    val size = (episodes ?: list)?.size
                    if (size != wanted.jsonPrimitive.content.toInt()) failures += "expected $wanted item(s), got $size"
                }
                "monotonic" -> {
                    val numbers = episodes.orEmpty().map {
                        (it as JsonObject)["number"]!!.jsonPrimitive.doubleOrNull
                            ?: Double.NaN
                    }
                    val bad = numbers.indices.firstOrNull { it > 0 && !(numbers[it] > numbers[it - 1]) }
                    if (wanted.jsonPrimitive.booleanOrNull == true && (numbers.isEmpty() || bad != null)) {
                        failures += "episode numbers are not increasing (at $bad)"
                    }
                }
                "someHls" -> {
                    val some = list.orEmpty().any { (it as JsonObject).text("container") == "hls" }
                    if (some != wanted.jsonPrimitive.booleanOrNull) failures += "expected someHls = $wanted"
                }
                "headersHaveReferer" -> if (wanted.jsonPrimitive.booleanOrNull == true) {
                    val all = !list.isNullOrEmpty() && list.all { source ->
                        ((source as JsonObject)["headers"] as? JsonObject).orEmpty().any { (key, value) ->
                            key.equals("referer", true) &&
                                (value as? JsonPrimitive)?.contentOrNull?.isNotEmpty() == true
                        }
                    }
                    if (!all) failures += "every source should carry a Referer header"
                }
                "subtitleLangs" -> {
                    val langs = list.orEmpty().flatMap { source ->
                        ((source as JsonObject)["subtitles"] as? JsonArray).orEmpty().mapNotNull {
                            (it as JsonObject).text("lang")
                        }
                    }.toSet()
                    val missing = (wanted as JsonArray).map { it.jsonPrimitive.content }.filter { it !in langs }
                    if (missing.isNotEmpty()) failures += "missing subtitle language(s) $missing; have $langs"
                }
                "paths" -> failures += checkPaths(result, wanted.jsonObject)
                "error" -> Unit
                else -> failures += "unknown expectation $name"
            }
        }
        return failures
    }

    /** checkExpectations in expect.mjs: dotted paths to a value or {contains}/{gt}. */
    private fun checkPaths(
        result: JsonElement,
        expect: JsonObject,
    ): List<String> = expect.keys.sorted().mapNotNull { path ->
        val expected = expect[path]!!
        val actual = resolve(result, path)
        val operation = (expected as? JsonObject)?.entries?.singleOrNull()
        when (operation?.key) {
            "contains" -> {
                val text = (actual as? JsonPrimitive)?.takeIf { it.isString }?.content
                val part = operation.value.jsonPrimitive.content
                if (text != null && part in text) null else "$path = $actual should contain $part"
            }
            "gt" -> {
                val number = (actual as? JsonPrimitive)?.doubleOrNull
                val bound = operation.value.jsonPrimitive.content.toDouble()
                if (number != null && number > bound) null else "$path = $actual should be > $bound"
            }
            else -> if (equal(actual, expected)) null else "$path = $actual, expected $expected"
        }
    }

    private fun resolve(value: JsonElement, path: String): JsonElement? {
        if (path.isEmpty()) return value
        var current: JsonElement? = value
        for (key in path.split('.')) {
            current = when (val c = current) {
                is JsonArray -> if (key ==
                    "length"
                ) {
                    JsonPrimitive(c.size)
                } else {
                    key.toIntOrNull()?.let { c.getOrNull(it) }
                }
                is JsonObject -> c[key]?.takeIf { it !is JsonNull }
                else -> null
            }
        }
        return current
    }

    private fun equal(actual: JsonElement?, expected: JsonElement): Boolean {
        if (actual == null) return false
        if (actual is JsonPrimitive && expected is JsonPrimitive && !actual.isString && !expected.isString) {
            val a = actual.doubleOrNull ?: actual.booleanOrNull?.let { if (it) 1.0 else 0.0 }
            val b = expected.doubleOrNull ?: expected.booleanOrNull?.let { if (it) 1.0 else 0.0 }
            return a != null && a == b
        }
        return actual == expected
    }

    private fun JsonObject.text(key: String) = (this[key] as? JsonPrimitive)?.contentOrNull
}
