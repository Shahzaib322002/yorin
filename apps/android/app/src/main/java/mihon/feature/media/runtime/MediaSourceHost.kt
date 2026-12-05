package mihon.feature.media.runtime

import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import mihon.feature.media.core.MediaStream
import java.io.Closeable

/**
 * One loaded media source: a JS source in its QuickJS context ([JsMediaSourceHost]) or an installed Aniyomi
 * extension source. Every call is a suspend function that may throw [ChallengeRequired], [SourceError] or
 * [MediaCallTimeout].
 *
 * [key] is the source's own id (`id` in the repository), [id] the app-wide stable id.
 */
interface MediaSourceHost : Closeable, MediaProvider {
    val id: Long
    val key: String
    val description: MediaDescription

    override val info: MediaSourceInfo get() = description.info
    override val name: String get() = description.info.name

    suspend fun getInfo(): MediaSourceInfo

    suspend fun getHome(options: MediaOptions = MediaOptions()): List<MediaHomeRow>

    suspend fun getHomePage(rowId: String, page: Int, options: MediaOptions = MediaOptions()): List<MediaItem>

    suspend fun search(query: String, page: Int = 1, options: MediaOptions = MediaOptions()): List<MediaItem>

    suspend fun getEpisodes(url: String, options: MediaOptions = MediaOptions()): List<MediaEpisode>

    suspend fun getSettings(): List<MediaSettingDef>

    /** The stored values of the declared settings (secrets decrypted). */
    fun settingValues(): Map<String, JsonElement>

    /** Stores [value] (null resets it to the source's default). */
    suspend fun setSetting(key: String, value: JsonElement?)

    /**
     * After the user passed [host]'s check in the WebView: its cookies are already in the shared jar; [userAgent], the
     * WebView's, goes with this source's later requests to that host.
     */
    fun challengePassed(host: String, userAgent: String?)

    companion object {
        /**
         * Loads [script] after [prelude] in a new context, with [settings]' values as `__settings`. Throws
         * [MediaLoadException].
         */
        suspend fun load(
            prelude: String,
            script: String,
            key: String,
            id: Long,
            settings: MediaSettingsStore,
            environment: MediaHostEnvironment,
        ): JsMediaSourceHost {
            val (context, description) = MediaJsContext.load(
                prelude = prelude,
                script = script,
                sourceKey = key,
                settings = JsonObject(settings.values()),
                environment = environment,
            )
            return JsMediaSourceHost(
                id,
                key,
                description,
                context,
                settings,
                environment.callTimeoutMs,
                environment.videoSourcesTimeoutMs,
            )
        }
    }
}

/**
 * The Kotlin face of a JS source's QuickJS context; cancelling the caller abandons the call (the script's pending
 * work finishes in the background and its result is dropped).
 */
class JsMediaSourceHost internal constructor(
    override val id: Long,
    override val key: String,
    override val description: MediaDescription,
    private val context: MediaJsContext,
    private val settings: MediaSettingsStore,
    private val callTimeoutMs: Long,
    private val videoSourcesTimeoutMs: Long,
) : MediaSourceHost {

    override suspend fun getInfo(): MediaSourceInfo = MediaSourceInfo.from(call("getInfo"))

    override suspend fun getHome(options: MediaOptions): List<MediaHomeRow> =
        MediaHomeRow.list(call("getHome", options.toJson()))

    override suspend fun getHomePage(rowId: String, page: Int, options: MediaOptions): List<MediaItem> =
        MediaItem.list(call("getHomePage", JsonPrimitive(rowId), JsonPrimitive(page), options.toJson()))

    override suspend fun search(query: String, page: Int, options: MediaOptions): List<MediaItem> =
        MediaItem.list(call("search", JsonPrimitive(query), JsonPrimitive(page), options.toJson()))

    override suspend fun getDetail(url: String, options: MediaOptions): MediaDetail =
        MediaDetail.from(call("getDetail", JsonPrimitive(url), options.toJson()))

    override suspend fun episodesOf(url: String, options: MediaOptions): List<MediaEpisode> =
        if ("getEpisodes" in description.methods) getEpisodes(url, options) else emptyList()

    override suspend fun getEpisodes(url: String, options: MediaOptions): List<MediaEpisode> =
        MediaEpisode.list(call("getEpisodes", JsonPrimitive(url), options.toJson()))

    override suspend fun getVideoSources(episodeUrl: String, options: MediaOptions): List<MediaStream> =
        mediaStreams(call("getVideoSources", JsonPrimitive(episodeUrl), options.toJson()))

    override suspend fun getSettings(): List<MediaSettingDef> = MediaSettingDef.list(call("getSettings"))

    override fun settingValues(): Map<String, JsonElement> {
        val declared = description.settings.map { it.key }.toSet()
        return settings.values().filterKeys { it in declared }
    }

    /** Also hands the new `__settings` to the script. */
    override suspend fun setSetting(key: String, value: JsonElement?) {
        val definition = description.settings.firstOrNull { it.key == key }
        settings.set(key, value, secret = definition?.isSecret == true)
        context.setSettings(JsonObject(settingValues()))
    }

    override fun challengePassed(host: String, userAgent: String?) = context.challengePassed(host, userAgent)

    /** Calls [method] with raw JSON [args] and returns the raw JSON result. */
    suspend fun invoke(method: String, args: List<JsonElement>): JsonElement {
        val timeout = if (method == "getVideoSources") videoSourcesTimeoutMs else callTimeoutMs
        return try {
            withTimeout(timeout) {
                mediaJson.parseToJsonElement(context.invoke(method, JsonArray(args)))
            }
        } catch (e: TimeoutCancellationException) {
            throw MediaCallTimeout(method, timeout)
        }
    }

    private suspend fun call(method: String, vararg args: JsonElement): JsonElement = invoke(method, args.toList())

    override fun close() = context.close()
}
