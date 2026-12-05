package mihon.feature.media.nuvio

import com.dokar.quickjs.QuickJs
import com.dokar.quickjs.QuickJsException
import com.dokar.quickjs.binding.define
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import mihon.feature.jssources.JsNative
import mihon.feature.media.runtime.MediaBridgeHttp
import mihon.feature.media.runtime.MediaBridgeRequest
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import org.jsoup.Jsoup
import org.jsoup.nodes.Document
import org.jsoup.nodes.Element
import java.net.URI
import java.security.SecureRandom
import java.util.Base64
import java.util.IdentityHashMap
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/** The sandbox limits (docs/NUVIO_PLUGINS.md, "Sandbox and limits"). */
data class NuvioLimits(
    val providerTimeoutMs: Long = 15_000,
    val overallTimeoutMs: Long = 16_000,
    val memoryBytes: Long = 64L * 1024 * 1024,
    val maxRequests: Int = 50,
    val requestTimeoutMs: Long = 10_000,
    val maxResponseBytes: Long = 8L * 1024 * 1024,
    val maxStreams: Int = 100,
    val maxDocuments: Int = 64,
    val concurrency: Int = 6,
)

/** What a run needs from the app. [client] is the app's client; requests go through the media network guard. */
class NuvioEnvironment(
    val client: OkHttpClient,
    val prelude: () -> String,
    val cryptoJs: () -> String,
    /** The SkyStream adapter (`skystream.js`), which SkyStream plugins run behind. */
    val skyStream: () -> String,
    val limits: NuvioLimits = NuvioLimits(),
    /** `(provider id, level, message)`: the provider's console. */
    val log: (String, String, String) -> Unit = { _, _, _ -> },
)

/** What to find streams for: `getStreams(tmdbId, mediaType, season, episode)`. */
data class NuvioRequest(
    val tmdbId: String,
    val mediaType: NuvioMediaType,
    val season: Int? = null,
    val episode: Int? = null,
)

/** A provider ready to run: its id ([SCRAPER_ID], logs), name and code. */
data class NuvioProvider(val id: String, val name: String, val code: String, val wantsSeries: Boolean) {
    companion object {
        /** A stored script as it runs: a Nuvio script as it is, a SkyStream `plugin.js` behind the adapter. */
        fun from(id: String, entry: NuvioProviderEntry, script: String, environment: NuvioEnvironment) = NuvioProvider(
            id = id,
            name = entry.name,
            code = entry.skystream?.let { SkyStream.compose(it, script, environment.skyStream()) } ?: script,
            wantsSeries = entry.wantsSeries,
        )
    }
}

/**
 * Run globals besides the prelude's: the user's own TMDB key, when they saved one, and for SkyStream providers the
 * title to search for (`YORIN_TITLE`).
 */
data class NuvioGlobals(val tmdbApiKey: String? = null, val title: NuvioTitleHint? = null)

sealed class NuvioError(message: String) : Exception(message) {
    /** The provider threw or rejected: its message. */
    class Script(message: String) : NuvioError(message)
    class Load(message: String) : NuvioError("The provider could not be started: $message")
    class Timeout(seconds: Long) : NuvioError("The provider took longer than $seconds s")
    class InvalidResult(message: String) : NuvioError("The provider returned unexpected data: $message")
}

data class NuvioOutcome(val providerId: String, val result: Result<List<PluginStream>>)

/**
 * Runs Nuvio-format providers (docs/NUVIO_PLUGINS.md, "Running a provider"): one fresh QuickJS context per run with
 * the shared `prelude.js` and crypto-js 4.2.0, the provider as a CommonJS module, then `getStreams`. Nothing is kept
 * between runs. A failure, hang or junk only fails that provider's run.
 */
object NuvioRuntime {

    suspend fun run(
        environment: NuvioEnvironment,
        provider: NuvioProvider,
        request: NuvioRequest,
        globals: NuvioGlobals,
    ): List<PluginStream> {
        val json = withContext(Dispatchers.Default) { NuvioRun(environment, provider).execute(request, globals) }
        val list = try {
            Json.parseToJsonElement(json) as? JsonArray ?: throw NuvioError.InvalidResult("not a list")
        } catch (e: NuvioError) {
            throw e
        } catch (e: Exception) {
            throw NuvioError.InvalidResult(e.message.orEmpty())
        }
        return list.mapNotNull(NuvioStreams::normalize).take(environment.limits.maxStreams)
    }

    /**
     * Every provider in parallel (at most `limits.concurrency` at once) under `limits.overallTimeoutMs`; one still
     * running then answers [NuvioError.Timeout]. Outcomes keep the input order.
     */
    suspend fun runAll(
        environment: NuvioEnvironment,
        providers: List<Pair<NuvioProvider, NuvioGlobals>>,
        request: NuvioRequest,
    ): List<NuvioOutcome> = coroutineScope {
        val limits = environment.limits
        val started = System.currentTimeMillis()
        val permits = Semaphore(limits.concurrency.coerceAtLeast(1))
        providers.map { (provider, globals) ->
            async {
                val result = permits.withPermit {
                    val left = limits.overallTimeoutMs - (System.currentTimeMillis() - started)
                    val outcome = if (left <= 0) {
                        null
                    } else {
                        withTimeoutOrNull(left) {
                            try {
                                Result.success(run(environment, provider, request, globals))
                            } catch (e: CancellationException) {
                                throw e
                            } catch (e: Exception) {
                                Result.failure(e)
                            }
                        }
                    }
                    outcome ?: Result.failure(NuvioError.Timeout(limits.overallTimeoutMs / 1000))
                }
                NuvioOutcome(provider.id, result)
            }
        }.awaitAll()
    }
}

/** One run's QuickJS context and its side of the bridge the prelude builds on (`__native`). */
private class NuvioRun(private val environment: NuvioEnvironment, private val provider: NuvioProvider) {
    private val limits = environment.limits
    private val quickJs: QuickJs
    private val http = MediaBridgeHttp(environment.client, maxBodyBytes = limits.maxResponseBytes)
    private val html = NuvioHtml(limits.maxDocuments)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val answer = CompletableDeferred<String>()
    private val results = ConcurrentHashMap<Int, List<String?>>()
    private val requests = AtomicInteger(0)
    private val deadline = System.currentTimeMillis() + limits.providerTimeoutMs

    /** Kotlin reaches the shim through this global only; it isn't enumerable and gives a provider nothing new. */
    private val hostName = "__yorinNuvio" + randomHex()

    @Volatile
    private var timedOut = false

    @Volatile
    private var closed = false

    init {
        quickJs = JsNative.create()
    }

    suspend fun execute(request: NuvioRequest, globals: NuvioGlobals): String = coroutineScope {
        // At the deadline (or when the caller gives up) a running script is interrupted, endless loops included.
        val watchdog = launch(Dispatchers.Default) {
            try {
                delay(limits.providerTimeoutMs)
                timedOut = true
                answer.completeExceptionally(NuvioError.Timeout(limits.providerTimeoutMs / 1000))
                quickJs.interruptEvaluation()
            } catch (e: CancellationException) {
                // The run may close first: interrupting a closed context throws.
                if (!answer.isCompleted && !closed) runCatching { quickJs.interruptEvaluation() }
                throw e
            }
        }
        try {
            start(request, globals)
            answer.await()
        } finally {
            watchdog.cancel()
            withContext(NonCancellable) { close() }
        }
    }

    private suspend fun start(request: NuvioRequest, globals: NuvioGlobals) {
        quickJs.memoryLimit = limits.memoryBytes
        installNative()
        val config = buildJsonObject {
            put("providerId", provider.id)
            put(
                "globals",
                buildJsonObject {
                    globals.tmdbApiKey?.trim()?.takeIf(String::isNotEmpty)?.let { put("TMDB_API_KEY", it) }
                    put("SCRAPER_ID", provider.id)
                    put("SCRAPER_SETTINGS", JsonObject(emptyMap()))
                    globals.title?.takeIf { it.title.isNotBlank() }?.let { put("YORIN_TITLE", it.toJson()) }
                },
            )
        }
        evaluate(shim(hostName), "nuvio-host.js") { NuvioError.Load("bridge: $it") }
        evaluate("globalThis.__nuvioConfig = JSON.parse(${literal(config.toString())}); void 0", "config.js") {
            NuvioError.Load(it)
        }
        evaluate(environment.prelude() + "\n;void 0", "prelude.js") { NuvioError.Load("prelude: $it") }
        evaluate(environment.cryptoJs() + "\n;void 0", "crypto-js.js") { NuvioError.Load("crypto-js: $it") }
        // A provider that declares a global `getStreams` works too.
        val module = "$hostName.load(function (module, exports, require, __filename, __dirname) {\n" +
            provider.code +
            "\n;if (typeof getStreams === 'function' && !module.exports.getStreams && !exports.getStreams) " +
            "{ module.exports.getStreams = getStreams; }\n}); void 0"
        evaluate(module, "${provider.id}.js") { NuvioError.Script(it) }
        val mediaType = if (provider.wantsSeries && request.mediaType == NuvioMediaType.TV) {
            "series"
        } else {
            request.mediaType.value
        }
        val call = "$hostName.start(${literal(request.tmdbId)}, ${literal(mediaType)}, " +
            "${request.season ?: "undefined"}, ${request.episode ?: "undefined"}); void 0"
        evaluate(call, "run.js") { NuvioError.Script(it) }
    }

    /** Evaluates [code]; a failure becomes [error]'s exception, or a timeout when the watchdog stopped it. */
    private suspend fun evaluate(code: String, file: String, error: (String) -> NuvioError) {
        try {
            quickJs.evaluate<Any?>(code, file, false)
        } catch (e: QuickJsException) {
            throw failure(e.message.orEmpty(), error)
        }
    }

    private fun failure(message: String, error: (String) -> NuvioError): NuvioError = when {
        timedOut || "interrupted" in message -> NuvioError.Timeout(limits.providerTimeoutMs / 1000)
        "out of memory" in message.lowercase() ->
            NuvioError.Script("out of memory (the limit is ${limits.memoryBytes / (1024 * 1024)} MB)")
        else -> error(message.ifBlank { "Unknown JavaScript error" })
    }

    private suspend fun close() {
        closed = true
        scope.coroutineContext[kotlinx.coroutines.Job]?.let { job ->
            quickJs.interruptEvaluation()
            withTimeoutOrNull(2_000) { job.cancelAndJoin() }
        }
        html.clear()
        JsNative.close(quickJs)
    }

    private fun installNative() {
        quickJs.define("__knative") {
            function("fetch") { args -> startFetch(args.int(0), args.string(1)) }
            function("take") { args -> results.remove(args.int(0)) ?: listOf("No result", null) }
            function("setTimer") { args -> startTimer(args.int(0), (args[1] as Number).toLong()) }
            function("clearTimer") { args -> timers.remove(args.int(0))?.cancel() }
            function("complete") { args -> complete(args[0] as String?, args[1] as String?) }
            function("log") { args -> environment.log(provider.id, args.string(0), args.string(1).take(2000)) }
            function("randomBytes") { args ->
                val bytes = ByteArray((args[0] as Number).toInt().coerceIn(0, 65_536))
                random.nextBytes(bytes)
                bytes.map { it.toInt() and 0xff }
            }
            function("btoa") { args -> btoa(args.string(0)) }
            function("atob") { args -> atob(args.string(0)) }
            function("parseUrl") { args -> parseUrl(args.string(0), args[1] as String?) }
            function("parseHtml") { args -> html.parse(args.string(0)) }
            function("html") { args -> html.call(args.string(0), args.int(1), args.int(2), args[3] as String?) }
        }
    }

    private val timers = ConcurrentHashMap<Int, kotlinx.coroutines.Job>()

    private fun complete(error: String?, result: String?) {
        if (error != null) answer.completeExceptionally(NuvioError.Script(error)) else answer.complete(result ?: "[]")
    }

    private fun startFetch(id: Int, json: String) {
        if (requests.incrementAndGet() > limits.maxRequests) {
            throw IllegalStateException("fetch refused: more than ${limits.maxRequests} requests")
        }
        scope.launch {
            results[id] = try {
                val request = Json.parseToJsonElement(json) as JsonObject
                val asked = (request["timeoutMs"] as? JsonPrimitive)?.content?.toDoubleOrNull()?.toLong()
                    ?.takeIf { it >= 1 } ?: limits.requestTimeoutMs
                val left = deadline - System.currentTimeMillis()
                val timeout = minOf(asked, limits.requestTimeoutMs, left).coerceAtLeast(1)
                val headers = (request["headers"] as? JsonArray).orEmpty().mapNotNull { pair ->
                    val p = pair as? JsonArray ?: return@mapNotNull null
                    val name = (p.getOrNull(0) as? JsonPrimitive)?.content ?: return@mapNotNull null
                    val value = (p.getOrNull(1) as? JsonPrimitive)?.content ?: return@mapNotNull null
                    name to value
                }.toMap()
                val body = (request["body"] as? JsonPrimitive)?.takeIf { it.isString }?.content
                val response = http.send(
                    MediaBridgeRequest(
                        url = (request["url"] as JsonPrimitive).content,
                        method = (request["method"] as? JsonPrimitive)?.content ?: "GET",
                        headers = headers,
                        body = body,
                        timeoutMs = timeout,
                        followRedirects = (request["followRedirects"] as? JsonPrimitive)?.content != "false",
                    ),
                )
                val reply = buildJsonObject {
                    put("status", response.status)
                    put("url", response.url)
                    put(
                        "headers",
                        buildJsonArray {
                            response.headers.forEach { (k, v) ->
                                add(JsonArray(listOf(JsonPrimitive(k), JsonPrimitive(v))))
                            }
                        },
                    )
                    put("body", response.body)
                }
                listOf(null, reply.toString())
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                listOf(e.message ?: e::class.simpleName.orEmpty(), null)
            }
            deliver("$hostName.deliver($id)")
        }
    }

    private fun startTimer(id: Int, ms: Long) {
        timers[id] = scope.launch {
            delay(ms.coerceIn(0, limits.providerTimeoutMs + 1_000))
            timers.remove(id)
            deliver("$hostName.fire($id)")
        }
    }

    private suspend fun deliver(code: String) {
        if (closed || answer.isCompleted) return
        try {
            quickJs.evaluate<Any?>("$code; void 0", "deliver.js", false)
        } catch (e: QuickJsException) {
            val message = e.message.orEmpty()
            if ("interrupted" in message || "out of memory" in message.lowercase()) {
                answer.completeExceptionally(failure(message) { NuvioError.Script(it) })
            } else {
                environment.log(provider.id, "error", message)
            }
        } catch (_: IllegalStateException) {
            // Closed while the result was on its way
        }
    }

    companion object {
        private val random = SecureRandom()

        private fun randomHex(): String = ByteArray(8).also(random::nextBytes).joinToString("") { "%02x".format(it) }

        private fun literal(text: String) = Json.encodeToString(String.serializer(), text)

        private fun Array<Any?>.int(index: Int) = (this[index] as Number).toInt()
        private fun Array<Any?>.string(index: Int) = this[index] as? String ?: this[index].toString()

        fun btoa(text: String): String {
            val bytes = ByteArray(text.length) { i ->
                val code = text[i].code
                require(code <= 0xff) { "btoa: the string contains characters outside of Latin1" }
                code.toByte()
            }
            return Base64.getEncoder().encodeToString(bytes)
        }

        fun atob(text: String): String {
            val cleaned = text.filterNot(Char::isWhitespace).trimEnd('=')
            val bytes = try {
                Base64.getDecoder().decode(cleaned)
            } catch (_: IllegalArgumentException) {
                throw IllegalArgumentException("atob: the string is not correctly encoded")
            }
            return String(CharArray(bytes.size) { (bytes[it].toInt() and 0xff).toChar() })
        }

        /** The parts `URL` needs, as JSON, or null when [href] isn't a URL (against [base]). */
        fun parseUrl(href: String, base: String?): String? {
            val http = if (base.isNullOrEmpty()) href.toHttpUrlOrNull() else base.toHttpUrlOrNull()?.resolve(href)
            if (http != null) {
                val explicitPort = http.port != okhttp3.HttpUrl.defaultPort(http.scheme)
                val portText = if (explicitPort) http.port.toString() else ""
                return buildJsonObject {
                    put("href", http.toString())
                    put("protocol", "${http.scheme}:")
                    put("username", http.encodedUsername)
                    put("password", http.encodedPassword)
                    put("hostname", http.host)
                    put("port", portText)
                    put("pathname", http.encodedPath)
                    put("search", http.encodedQuery?.let { "?$it" } ?: "")
                    put("hash", http.encodedFragment?.let { "#$it" } ?: "")
                    put("origin", "${http.scheme}://${http.host}${if (explicitPort) ":${http.port}" else ""}")
                }.toString()
            }
            // Other schemes (data:, magnet:…): enough for a provider to read them.
            val uri = runCatching {
                if (base.isNullOrEmpty()) URI(href) else URI(base).resolve(href)
            }.getOrNull()?.takeIf { it.scheme != null } ?: return null
            return buildJsonObject {
                put("href", uri.toString())
                put("protocol", "${uri.scheme}:")
                put("username", "")
                put("password", "")
                put("hostname", uri.host ?: "")
                put("port", if (uri.port >= 0) uri.port.toString() else "")
                put("pathname", uri.rawPath ?: uri.rawSchemeSpecificPart.substringBefore('?'))
                put("search", uri.rawQuery?.let { "?$it" } ?: "")
                put("hash", uri.rawFragment?.let { "#$it" } ?: "")
                put("origin", "null")
            }.toString()
        }

        /**
         * `__native` (what the prelude builds the provider's globals from) on top of the `__knative` bindings, and the
         * hidden entry points Kotlin calls. QuickJS can't hold Kotlin callbacks, so the shim keeps them until Kotlin
         * delivers results, as the media host does.
         */
        private fun shim(hostName: String) = """
            (() => {
              "use strict";
              const K = globalThis.__knative;
              const waiting = new Map();
              const timers = new Map();
              let next = 1;
              const doc = (op) => (d, n, arg) => K.html(op, d, n, arg === undefined ? null : String(arg));
              globalThis.__native = {
                fetch(json, callback) {
                  const id = next++;
                  waiting.set(id, callback);
                  try {
                    K.fetch(id, String(json));
                  } catch (e) {
                    waiting.delete(id);
                    throw e;
                  }
                },
                setTimer(ms, callback) {
                  const id = next++;
                  timers.set(id, callback);
                  K.setTimer(id, Math.max(0, Number(ms) || 0));
                  return id;
                },
                clearTimer(id) {
                  if (timers.delete(id)) K.clearTimer(id);
                },
                log: (level, message) => K.log(String(level), String(message)),
                randomBytes: (count) => K.randomBytes(Math.max(0, Number(count) || 0)),
                btoa: (text) => K.btoa(String(text)),
                atob: (text) => K.atob(String(text)),
                parseUrl: (href, base) => K.parseUrl(String(href), base == null || base === "" ? null : String(base)),
                parseHtml: (html) => K.parseHtml(String(html)),
                select: doc("select"),
                text: doc("text"),
                html: doc("html"),
                outerHtml: doc("outerHtml"),
                attr: doc("attr"),
                attributes: doc("attributes"),
                tagName: doc("tagName"),
                data: doc("data"),
                val: doc("val"),
                parent: doc("parent"),
                children: doc("children"),
                next: doc("next"),
                prev: doc("prev"),
                root: doc("root"),
              };
              Object.defineProperty(globalThis, "$hostName", {
                enumerable: false,
                value: Object.freeze({
                  deliver(id) {
                    const callback = waiting.get(id);
                    waiting.delete(id);
                    const result = K.take(id);
                    if (callback) callback(result[0], result[1]);
                  },
                  fire(id) {
                    const callback = timers.get(id);
                    timers.delete(id);
                    if (callback) callback();
                  },
                  load(factory) {
                    globalThis.__nuvio.load(factory);
                  },
                  start(tmdbId, mediaType, season, episode) {
                    globalThis.__nuvio.run(tmdbId, mediaType, season, episode, (error, result) =>
                      K.complete(error == null ? null : String(error), result == null ? null : String(result)));
                  },
                }),
              });
              try { delete globalThis.__knative; } catch (e) {}
            })();
            void 0;
        """.trimIndent()
    }
}

/** HTML documents of one run (cheerio's `load`), with stable node ids: the document is 0. */
private class NuvioHtml(private val maxDocuments: Int) {
    private class Doc(val document: Document) {
        val nodes = arrayListOf<Element>(document)
        val ids = IdentityHashMap<Element, Int>().apply { put(document, 0) }

        fun id(element: Element): Int = ids.getOrPut(element) {
            nodes.add(element)
            nodes.size - 1
        }
    }

    private val docs = HashMap<Int, Doc>()
    private var next = 0

    @Synchronized
    fun parse(html: String): Int {
        if (docs.size >= maxDocuments) throw IllegalStateException("too many HTML documents in one run")
        next++
        docs[next] = Doc(Jsoup.parse(html, ""))
        return next
    }

    @Synchronized
    fun call(op: String, d: Int, n: Int, arg: String?): Any? {
        val doc = docs[d] ?: throw IllegalStateException("This HTML document is no longer available")
        if (op == "root") return 0
        val element = doc.nodes.getOrNull(n) ?: throw IllegalStateException("This HTML node is no longer available")
        return when (op) {
            "select" -> element.select(arg.orEmpty()).map(doc::id)
            "text" -> element.text()
            "html" -> element.html()
            "outerHtml" -> element.outerHtml()
            "attr" -> if (element.hasAttr(arg.orEmpty())) element.attr(arg.orEmpty()) else null
            "attributes" -> element.attributes().map { listOf(it.key, it.value) }
            "tagName" -> element.tagName()
            "data" -> element.data()
            "val" -> element.`val`()
            "parent" -> element.parent()?.let(doc::id) ?: -1
            "children" -> element.children().map(doc::id)
            "next" -> element.nextElementSibling()?.let(doc::id) ?: -1
            "prev" -> element.previousElementSibling()?.let(doc::id) ?: -1
            else -> throw IllegalStateException("Unknown HTML operation $op")
        }
    }

    @Synchronized
    fun clear() = docs.clear()
}
