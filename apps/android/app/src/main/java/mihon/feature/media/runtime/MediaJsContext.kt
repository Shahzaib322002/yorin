package mihon.feature.media.runtime

import com.dokar.quickjs.QuickJs
import com.dokar.quickjs.QuickJsException
import com.dokar.quickjs.binding.define
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import mihon.feature.jssources.JsHtmlHandles
import mihon.feature.jssources.JsNative
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import java.io.Closeable
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/** What a media context needs from the app. Tests pass a client that answers from fixtures. */
class MediaHostEnvironment(
    /** The app's client without its Cloudflare solver; the cookie jar is the one the WebView shares. */
    val client: OkHttpClient,
    val scope: CoroutineScope,
    /** The longest a single source call may take, all of its requests included (as on iOS). */
    val callTimeoutMs: Long = 60_000,
    /** `getVideoSources` resolves embeds and often decrypts, so it gets longer (as on iOS). */
    val videoSourcesTimeoutMs: Long = 90_000,
    val log: (level: String, message: String) -> Unit = { _, _ -> },
)

/**
 * One media source's QuickJS context (docs/MEDIA-HOST.md, Load sequence): `__mediaHost`, `__SOURCE_ID` and
 * `__settings`, then the prelude, then the script, then `__mediaRuntime.describe()`.
 *
 * As in the manga host ([mihon.feature.jssources.JsExtensionRuntime]), QuickJS can't hold Kotlin functions, so a small
 * shim builds `__mediaHost` on `__mnative` bindings and keeps the callbacks until Kotlin delivers results. Nothing
 * waits on the network while holding the context.
 */
internal class MediaJsContext private constructor(
    val sourceKey: String,
    private val environment: MediaHostEnvironment,
) : Closeable {

    private val quickJs: QuickJs
    private val http = MediaBridgeHttp(environment.client)
    private val handles = JsHtmlHandles()
    private val lock = Any()
    private val calls = HashMap<Int, CompletableDeferred<String>>()
    private val results = ConcurrentHashMap<Int, List<String?>>()
    private val timers = ConcurrentHashMap<Int, Job>()
    private val nextId = AtomicInteger(1)

    /** Hosts whose challenge the user passed in the WebView → that WebView's User-Agent. */
    private val passedChallenges = ConcurrentHashMap<String, String>()

    @Volatile
    private var closed = false

    init {
        JsNative.ensureLoaded()
        quickJs = QuickJs.create(Dispatchers.Default)
    }

    private suspend fun start(prelude: String, script: String, settings: JsonObject): MediaDescription {
        installNative()
        evaluate(SHIM, "media-host.js")
        evaluate(
            "globalThis.__SOURCE_ID = ${literal(sourceKey)};" +
                " globalThis.__settings = JSON.parse(${literal(settingsJson(settings))});",
        )
        try {
            evaluate(prelude, "media-prelude.js")
        } catch (e: QuickJsException) {
            throw MediaLoadException("The media prelude failed to load: ${e.message}", e)
        }
        try {
            evaluate(script, "$sourceKey.js")
        } catch (e: QuickJsException) {
            throw MediaLoadException("$sourceKey failed to load: ${e.message}", e)
        }
        val json = try {
            evaluate("__mediaRuntime.describe()") as? String
        } catch (e: QuickJsException) {
            throw MediaLoadException("$sourceKey is not a media source: ${e.message}", e)
        } ?: throw MediaLoadException("describe() returned nothing")
        val description = MediaDescription.from(mediaJson.parseToJsonElement(json))
        if (description.mediaApi > MEDIA_API_LEVEL) {
            throw MediaLoadException("$sourceKey needs mediaApi ${description.mediaApi}; this app has $MEDIA_API_LEVEL")
        }
        return description
    }

    /** Replaces `__settings` with [values] for this source. */
    suspend fun setSettings(values: JsonObject) {
        evaluate("__mediaShim.settings(${literal(settingsJson(values))})")
    }

    /** The WebView's [userAgent] goes with this source's later requests to [host]; its cookies are in the shared jar. */
    fun challengePassed(host: String, userAgent: String?) {
        if (userAgent.isNullOrBlank()) {
            passedChallenges.remove(host.lowercase())
        } else {
            passedChallenges[host.lowercase()] =
                userAgent
        }
    }

    /** `__mediaRuntime.invoke(method, args)`; returns the result JSON or throws what [mediaInvokeError] maps. */
    suspend fun invoke(method: String, arguments: JsonArray): String {
        val id = nextId.getAndIncrement()
        val deferred = CompletableDeferred<String>()
        synchronized(lock) { calls[id] = deferred }
        try {
            try {
                evaluate("__mediaShim.invoke($id, ${literal(method)}, ${literal(arguments.toString())})")
            } catch (e: QuickJsException) {
                complete(id, e.message ?: e.toString(), null)
            }
            return deferred.await()
        } finally {
            finish(id)
        }
    }

    override fun close() {
        closed = true
        val pending = synchronized(lock) { calls.values.toList().also { calls.clear() } }
        pending.forEach { it.completeExceptionally(CancellationException("$sourceKey was unloaded")) }
        timers.values.forEach { it.cancel() }
        timers.clear()
        handles.clear()
        quickJs.close()
    }

    private fun complete(id: Int, error: String?, result: String?) {
        val deferred = synchronized(lock) { calls.remove(id) } ?: return
        if (error !=
            null
        ) {
            deferred.completeExceptionally(mediaInvokeError(error))
        } else {
            deferred.complete(result ?: "null")
        }
    }

    private fun finish(id: Int) {
        synchronized(lock) {
            calls.remove(id)
            if (calls.isEmpty()) handles.clear()
        }
    }

    // The bridge

    private fun installNative() {
        quickJs.define("__mnative") {
            function("http") { args -> startHttp(args.int(0), args.string(1)) }
            function("take") { args -> results.remove(args.int(0)) ?: listOf("No result", null) }
            function("setTimer") { args -> startTimer(args.int(0), (args[1] as Number).toLong()) }
            function("clearTimer") { args -> timers.remove(args.int(0))?.cancel() }
            function("aes") { args -> MediaAes.handle(args.string(0)) }
            function("log") { args -> environment.log(args.string(0), "[media.$sourceKey] ${args.string(1)}") }
            function("parseHtml") { args -> handles.parse(args.string(0), args.string(1)) }
            function("html") { args -> handles.call(args.string(0), args.int(1), args[2] as String?) }
            function("complete") { args -> complete(args.int(0), args[1] as String?, args[2] as String?) }
        }
    }

    private fun startHttp(id: Int, requestJson: String) {
        environment.scope.launch {
            results[id] = try {
                val request = mediaJson.decodeFromString(MediaBridgeRequest.serializer(), requestJson)
                val response = http.send(request) { url -> extraHeaders(url) }
                listOf(null, mediaJson.encodeToString(MediaBridgeResponse.serializer(), response))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                listOf(e.message ?: e::class.simpleName.orEmpty(), null)
            }
            deliver("__mediaShim.deliver($id)")
        }
    }

    private fun extraHeaders(url: HttpUrl): Map<String, String> {
        val userAgent = passedChallenges[url.host.lowercase()] ?: return emptyMap()
        return mapOf("User-Agent" to userAgent)
    }

    private fun startTimer(id: Int, ms: Long) {
        timers[id] = environment.scope.launch {
            delay(ms.coerceAtLeast(0))
            timers.remove(id)
            deliver("__mediaShim.fire($id)")
        }
    }

    private suspend fun deliver(code: String) {
        if (closed) return
        try {
            evaluate(code)
        } catch (e: QuickJsException) {
            environment.log("error", "[media.$sourceKey] ${e.message}")
        } catch (e: IllegalStateException) {
            // Closed while the result was on its way
        }
    }

    /** `__settings` is keyed by source id: `{ "<__SOURCE_ID>": { key: value } }`. */
    private fun settingsJson(values: JsonObject) = JsonObject(mapOf(sourceKey to values)).toString()

    private suspend fun evaluate(code: String, file: String = "call.js"): Any? = quickJs.evaluate<Any?>(
        code,
        file,
        false,
    )

    companion object {
        /** Loads [script] after [prelude]; throws [MediaLoadException]. */
        suspend fun load(
            prelude: String,
            script: String,
            sourceKey: String,
            settings: JsonObject,
            environment: MediaHostEnvironment,
        ): Pair<MediaJsContext, MediaDescription> {
            val context = MediaJsContext(sourceKey, environment)
            try {
                return context to context.start(prelude, script, settings)
            } catch (e: Throwable) {
                context.close()
                throw e
            }
        }

        private fun literal(text: String) = Json.encodeToString(String.serializer(), text)

        private fun Array<Any?>.int(index: Int) = (this[index] as Number).toInt()
        private fun Array<Any?>.string(index: Int) = this[index] as? String ?: this[index].toString()

        /** `__mediaHost` (mediaApi 1) on top of `__mnative`, and `__mediaShim`, the entry points Kotlin calls. */
        private val SHIM = """
            (() => {
              "use strict";
              const n = globalThis.__mnative;
              const waiting = new Map();
              const timers = new Map();
              let nextRequest = 1;
              let nextTimer = 1;
              class HostElement {
                constructor(handle) { this.handle = handle; }
                select(css) { return n.html("select", this.handle, css).map((h) => new HostElement(h)); }
                selectFirst(css) { return wrap(n.html("selectFirst", this.handle, css)); }
                text() { return n.html("text", this.handle, null); }
                ownText() { return n.html("ownText", this.handle, null); }
                wholeText() { return n.html("wholeText", this.handle, null); }
                html() { return n.html("html", this.handle, null); }
                outerHtml() { return n.html("outerHtml", this.handle, null); }
                attr(name) { return n.html("attr", this.handle, name); }
                hasAttr(name) { return n.html("hasAttr", this.handle, name); }
                absUrl(name) { return n.html("absUrl", this.handle, name); }
                tagName() { return n.html("tagName", this.handle, null); }
                id() { return n.html("id", this.handle, null); }
                hasClass(name) { return n.html("hasClass", this.handle, name); }
                data() { return n.html("data", this.handle, null); }
                val() { return n.html("val", this.handle, null); }
                parent() { return wrap(n.html("parent", this.handle, null)); }
                children() { return n.html("children", this.handle, null).map((h) => new HostElement(h)); }
                nextElementSibling() { return wrap(n.html("nextElementSibling", this.handle, null)); }
                previousElementSibling() { return wrap(n.html("previousElementSibling", this.handle, null)); }
                location() { return n.html("location", this.handle, null); }
              }
              const wrap = (handle) => (handle < 0 ? null : new HostElement(handle));
              globalThis.__mediaHost = Object.freeze({
                apiLevel: $MEDIA_API_LEVEL,
                http(requestJSON, callback) {
                  const id = nextRequest++;
                  waiting.set(id, callback);
                  try {
                    n.http(id, String(requestJSON));
                  } catch (e) {
                    waiting.delete(id);
                    const message = String(e && e.message ? e.message : e);
                    Promise.resolve().then(() => callback(message, null));
                  }
                },
                setTimer(ms, callback) {
                  const id = nextTimer++;
                  timers.set(id, callback);
                  n.setTimer(id, Math.max(0, Number(ms) || 0));
                  return id;
                },
                clearTimer(id) {
                  if (timers.delete(id)) n.clearTimer(id);
                },
                aes(requestJSON) { return n.aes(String(requestJSON)); },
                log(level, message) { n.log(String(level), String(message)); },
                parseHtml(html, baseUri) { return new HostElement(n.parseHtml(String(html), String(baseUri || ""))); },
              });
              globalThis.__mediaShim = Object.freeze({
                deliver(id) {
                  const callback = waiting.get(id);
                  waiting.delete(id);
                  const result = n.take(id);
                  if (callback) callback(result[0], result[1]);
                },
                fire(id) {
                  const callback = timers.get(id);
                  timers.delete(id);
                  if (callback) callback();
                },
                invoke(call, method, args) {
                  __mediaRuntime.invoke(method, args, (error, result) =>
                    n.complete(call, error === undefined || error === null ? null : String(error),
                      result === undefined ? null : result));
                },
                settings(json) {
                  globalThis.__settings = JSON.parse(json);
                },
              });
            })();
        """.trimIndent()
    }
}
