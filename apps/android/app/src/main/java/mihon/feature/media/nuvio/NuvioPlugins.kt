package mihon.feature.media.nuvio

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import mihon.feature.media.core.SharedStep
import mihon.feature.media.core.StreamLane
import mihon.feature.media.core.StreamOffer
import mihon.feature.media.runtime.MediaBridgeHttp
import mihon.feature.media.runtime.MediaBridgeRequest
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.Base64

/** The user's own TMDB API key (Plugins), encrypted at rest. */
interface NuvioKeyStore {
    fun get(): String?
    fun set(key: String?)
}

/** A provider as Extensions › Plugins lists it. */
data class PluginProviderView(
    val repoUrl: String,
    val entry: NuvioProviderEntry,
    /** The user's switch; always off when [offByRepository] or [unsupported]. */
    val enabled: Boolean,
    val offByRepository: Boolean,
    /** The repository says it doesn't work on Android. */
    val unsupported: Boolean,
    /** Its script is downloaded. */
    val ready: Boolean,
    /** Why its script could not be downloaded, or why its last run failed. */
    val error: String?,
) {
    val key: String get() = NuvioPlugins.key(repoUrl, entry.id)
}

data class PluginRepoView(val url: String, val manifest: NuvioManifest, val providers: List<PluginProviderView>) {
    val host: String get() = url.toHttpUrlOrNull()?.host ?: url
}

/** A repository fetched for the Add sheet, not added yet. */
data class PluginRepoPreview(val url: String, val manifest: NuvioManifest, val added: Boolean)

/** What a pasted link leads to: one repository, or a bundle's, with the bundle's repositories that failed. */
data class PluginLinkPreview(val repos: List<PluginRepoPreview>, val failures: List<Pair<String, String>>)

/**
 * Nuvio-format plugin repositories (docs/NUVIO_PLUGINS.md), and SkyStream repositories in their Yorin form, whose
 * providers are `.sky` files kept as their `plugin.js` (docs/CLOUDSTREAM_SKYSTREAM.md): their manifests and provider
 * scripts, stored under [directory] with each script's SHA-256 (checked again before every run), the user's
 * per-provider switches, and the providers' streams for movies and episodes. Plugins are third-party code the user
 * chose to install; they run sandboxed with the guarded network client only.
 */
class NuvioPlugins(
    private val directory: File,
    client: OkHttpClient,
    private val environment: NuvioEnvironment,
    private val keys: NuvioKeyStore,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val manifestHttp = MediaBridgeHttp(client, maxBodyBytes = NuvioManifest.MAX_MANIFEST_BYTES)
    private val scriptHttp = MediaBridgeHttp(client, maxBodyBytes = NuvioManifest.MAX_PROVIDER_BYTES)
    private val mutex = Mutex()
    private val stateFile = File(directory, "state.json")
    private val scripts = File(directory, "scripts")
    private val list = MutableStateFlow<List<PluginRepoView>?>(null)

    /** Runs at once over every lookup, as in [NuvioRuntime.runAll]. */
    private val runs = Semaphore(NuvioLimits().concurrency)
    private val runErrors = MutableStateFlow<Map<String, String>>(emptyMap())
    private val cache = HashMap<Triple<String, NuvioRequest, NuvioTitleHint?>, Pair<Long, Result<List<PluginStream>>>>()

    @Volatile
    private var state: Stored? = null

    /** Null until loaded. */
    val repos: StateFlow<List<PluginRepoView>?> = list.asStateFlow()

    var tmdbApiKey: String?
        get() = keys.get()?.takeIf(String::isNotBlank)
        set(value) = keys.set(value?.trim()?.takeIf(String::isNotEmpty))

    suspend fun start() {
        mutex.withLock { loaded() }
    }

    /**
     * Reads the repositories behind what the user pasted: a Nuvio or SkyStream repository, a GitHub repository page,
     * or a bundle listing repositories ([PluginLinks]). Throws [NuvioManifestException] (a CloudStream repository is
     * [NuvioRepositoryRefused]) or [IOException]; in a bundle, a repository that can't be read is a failure line and
     * the others are still offered.
     */
    suspend fun preview(link: String): PluginLinkPreview {
        if (SkyStream.isCloudStreamLink(link)) throw NuvioRepositoryRefused(NuvioRepositoryRefused.Reason.CLOUDSTREAM)
        val added = mutex.withLock { loaded().repos.map { it.url }.toSet() }
        return when (val resolved = PluginLinks.resolve(link, NuvioManifest::manifestUrl, ::fetchManifest)) {
            is PluginLinks.Resolved.Single -> {
                val repo = SkyStream.readRepository(resolved.url, resolved.body, ::fetchManifest)
                PluginLinkPreview(listOf(PluginRepoPreview(repo.url, repo.manifest, repo.url in added)), emptyList())
            }
            is PluginLinks.Resolved.Bundle -> coroutineScope {
                val permits = Semaphore(4)
                val results = resolved.urls.map { url ->
                    async {
                        permits.withPermit {
                            try {
                                Result.success(SkyStream.loadRepository(url, ::fetchManifest))
                            } catch (e: CancellationException) {
                                throw e
                            } catch (e: Exception) {
                                Result.failure(e)
                            }
                        }
                    }
                }.awaitAll()
                val repos = results.mapNotNull { it.getOrNull() }
                    .map { PluginRepoPreview(it.url, it.manifest, it.url in added) }
                if (repos.isEmpty()) {
                    throw PluginLinkException(PluginLinkException.Reason.EMPTY_BUNDLE, link.trim())
                }
                val failures = resolved.urls.zip(results).mapNotNull { (url, result) ->
                    result.exceptionOrNull()?.let { url to (it.message ?: it::class.simpleName.orEmpty()) }
                }
                PluginLinkPreview(repos, failures)
            }
        }
    }

    /** Adds (or updates) the repository and downloads its providers. */
    suspend fun add(link: String) = install(SkyStream.loadRepository(link, ::fetchManifest))

    /**
     * Reads the repository again (a SkyStream repository's lists too) and downloads every provider again; switches
     * are kept.
     */
    suspend fun update(url: String) = install(SkyStream.readRepository(url, fetchManifest(url), ::fetchManifest))

    suspend fun remove(url: String) = mutex.withLock {
        val current = loaded()
        current.providers.filter { it.repoUrl == url }.forEach { scriptFile(it.repoUrl, it.id).delete() }
        save(
            current.copy(
                repos = current.repos.filterNot { it.url == url },
                providers = current.providers.filterNot { it.repoUrl == url },
            ),
        )
        forget()
    }

    suspend fun setEnabled(provider: PluginProviderView, enabled: Boolean) = mutex.withLock {
        val current = loaded()
        save(
            current.copy(
                providers = current.providers.map {
                    if (it.repoUrl == provider.repoUrl && it.id == provider.entry.id) it.copy(enabled = enabled) else it
                },
            ),
        )
        forget()
    }

    /** Whether any provider would run for [type]. */
    suspend fun anyRunnable(type: NuvioMediaType): Boolean = mutex.withLock { runnable(type).isNotEmpty() }

    /**
     * Every enabled provider's streams for [request], each grouped under its name like an add-on's: remembered answers
     * first, the rest run in parallel under the overall deadline. A failing provider adds nothing; its error shows on
     * its row in Plugins.
     */
    suspend fun offer(request: NuvioRequest, title: NuvioTitleHint? = null): StreamOffer {
        val runnable = mutex.withLock { runnable(request.mediaType) }
        if (runnable.isEmpty()) return StreamOffer.EMPTY
        val tmdbKey = tmdbApiKey
        val done = LinkedHashMap<String, Result<List<PluginStream>>>()
        val toRun = mutableListOf<Pair<NuvioProvider, NuvioGlobals>>()
        val at = now()
        synchronized(cache) {
            cache.entries.removeAll { (_, value) ->
                at - value.first >= if (value.second.isSuccess) RESULT_TTL_MS else ERROR_TTL_MS
            }
        }
        val hints = HashMap<String, NuvioTitleHint?>()
        for ((repoUrl, entry, stored) in runnable) {
            val id = key(repoUrl, entry.id)
            // Only SkyStream providers search by name; the title is part of what their answer depends on.
            val hint = title.takeIf { entry.skystream != null }
            hints[id] = hint
            val remembered = synchronized(cache) { cache[Triple(id, request, hint)] }
            if (remembered != null) {
                done[id] = remembered.second
                continue
            }
            val code = withContext(Dispatchers.IO) { scriptFile(repoUrl, entry.id).takeIf(File::isFile)?.readText() }
            if (code == null || sha256(code) != stored.sha256) {
                done[id] = Result.failure(IOException(CHANGED_SCRIPT))
                continue
            }
            toRun += NuvioProvider.from(id, entry, code, environment) to NuvioGlobals(tmdbKey, hint)
        }
        if (toRun.isNotEmpty()) {
            NuvioRuntime.runAll(environment, toRun, request).forEach { outcome ->
                val cacheKey = Triple(outcome.providerId, request, hints[outcome.providerId])
                synchronized(cache) { cache[cacheKey] = now() to outcome.result }
                done[outcome.providerId] = outcome.result
                outcome.result.exceptionOrNull()?.let { environment.log(outcome.providerId, "warn", "${it.message}") }
            }
        }
        val failed = done.mapNotNull { (key, result) -> result.exceptionOrNull()?.let { key to it.message.orEmpty() } }
        runErrors.update { errors -> errors + failed - done.filterValues { it.isSuccess }.keys }
        publish()
        return runnable.fold(StreamOffer.EMPTY) { offer, (repoUrl, entry) ->
            val streams = done[key(repoUrl, entry.id)]?.getOrNull() ?: return@fold offer
            offer + NuvioStreams.offer(entry.name, streams)
        }
    }

    /**
     * One lane per provider that runs for one of [types], named after it; a provider that doesn't take the request's
     * type answers nothing. The request ([request], with the title SkyStream
     * providers search for) is worked out when the first lane needs it; null means there is nothing to ask. [keyPrefix]
     * names the episode the lanes are for.
     */
    suspend fun lanes(
        types: Set<NuvioMediaType>,
        keyPrefix: String,
        request: SharedStep<Pair<NuvioRequest, NuvioTitleHint?>?>,
    ): List<StreamLane> = mutex.withLock {
        types.flatMap(::runnable).distinctBy { (repoUrl, entry) -> key(repoUrl, entry.id) }
    }.map { (repoUrl, entry, stored) ->
        val id = key(repoUrl, entry.id)
        StreamLane(key = "plugin:$id|$keyPrefix", name = entry.name) {
            val (asked, title) = request.get() ?: return@StreamLane StreamOffer.EMPTY
            if (!entry.supports(asked.mediaType)) return@StreamLane StreamOffer.EMPTY
            val code = withContext(Dispatchers.IO) { scriptFile(repoUrl, entry.id).takeIf(File::isFile)?.readText() }
            if (code == null || sha256(code) != stored.sha256) throw IOException(CHANGED_SCRIPT)
            val globals = NuvioGlobals(tmdbApiKey, title.takeIf { entry.skystream != null })
            val result = try {
                runs.withPermit {
                    Result.success(
                        NuvioRuntime.run(environment, NuvioProvider.from(id, entry, code, environment), asked, globals),
                    )
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Result.failure(e)
            }
            val error = result.exceptionOrNull()
            error?.let { environment.log(id, "warn", "${it.message}") }
            runErrors.update { errors -> if (error == null) errors - id else errors + (id to error.message.orEmpty()) }
            publish()
            NuvioStreams.offer(entry.name, result.getOrThrow())
        }
    }

    /** TMDB's `/find` with the user's own key; null without a key or a match. */
    suspend fun tmdbFromImdb(imdbId: String, type: NuvioMediaType): String? {
        val key = tmdbApiKey ?: return null
        val url = "https://api.themoviedb.org/3/find/$imdbId".toHttpUrlOrNull()?.newBuilder()
            ?.addQueryParameter("api_key", key)
            ?.addQueryParameter("external_source", "imdb_id")
            ?.build() ?: return null
        val body = fetchManifest(url.toString())
        val list = if (type == NuvioMediaType.MOVIE) "movie_results" else "tv_results"
        val first = (json.parseToJsonElement(body) as? JsonObject)?.get(list) as? JsonArray
        return ((first?.firstOrNull() as? JsonObject)?.get("id") as? JsonPrimitive)?.content?.takeIf { id ->
            id.isNotEmpty() && id.all(Char::isDigit)
        }
    }

    private suspend fun install(repository: PluginRepository) {
        val (url, text, manifest) = repository
        val known = mutex.withLock { loaded().providers.filter { it.repoUrl == url } }
        val permits = Semaphore(6)
        val rows = coroutineScope {
            manifest.providers.map { entry ->
                async { permits.withPermit { download(url, entry, known.firstOrNull { it.id == entry.id }) } }
            }.awaitAll()
        }
        mutex.withLock {
            val current = loaded()
            val previous = current.repos.firstOrNull { it.url == url }
            val repo = StoredRepo(
                url = url,
                manifestJson = text,
                position = previous?.position ?: ((current.repos.maxOfOrNull { it.position } ?: -1) + 1),
                addedAt = previous?.addedAt ?: now(),
                updatedAt = now(),
            )
            val ids = manifest.providers.map { it.id }.toSet()
            current.providers.filter { it.repoUrl == url && it.id !in ids }.forEach { scriptFile(url, it.id).delete() }
            save(
                current.copy(
                    repos = (current.repos.filterNot { it.url == url } + repo).sortedBy { it.position },
                    providers = current.providers.filterNot { it.repoUrl == url } + rows,
                ),
            )
            forget()
        }
    }

    /** One provider's script: the new one, or the previous one with why the download failed. */
    private suspend fun download(url: String, entry: NuvioProviderEntry, previous: StoredProvider?): StoredProvider {
        val enabled = previous?.enabled ?: defaultEnabled(entry)
        return try {
            val scriptUrl = NuvioManifest.providerUrl(url, entry.filename)
                ?: throw IOException("${entry.filename} is not a usable file name")
            val code = if (entry.skystream != null) {
                val sky = fetch(scriptHttp, scriptUrl, base64 = true)
                SkyStream.pluginJs(Base64.getDecoder().decode(sky))
            } else {
                fetch(scriptHttp, scriptUrl)
            }
            withContext(Dispatchers.IO) {
                scripts.mkdirs()
                scriptFile(url, entry.id).writeText(code)
            }
            StoredProvider(url, entry.id, enabled, sha256(code), entry.version, now(), null)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            (previous ?: StoredProvider(url, entry.id, enabled, null, null, null, null))
                .copy(enabled = enabled, error = e.message ?: e::class.simpleName)
        }
    }

    private suspend fun fetchManifest(url: String) = fetch(manifestHttp, url)

    /** The body as text, or as base64 when [base64] (a `.sky` file). */
    private suspend fun fetch(http: MediaBridgeHttp, url: String, base64: Boolean = false): String {
        val response = http.send(
            MediaBridgeRequest(
                url = url,
                headers = mapOf("Accept" to "application/json, application/javascript, text/plain, */*"),
                timeoutMs = FETCH_TIMEOUT_MS,
                responseType = if (base64) "base64" else "text",
            ),
        )
        val host = url.toHttpUrlOrNull()?.host ?: url
        if (response.status !in 200..299) throw IOException("HTTP ${response.status} from $host")
        return response.body
    }

    private fun runnable(type: NuvioMediaType): List<Triple<String, NuvioProviderEntry, StoredProvider>> {
        val current = loaded()
        return current.repos.flatMap { repo ->
            val manifest = runCatching { NuvioManifest.parse(repo.manifestJson) }.getOrNull()
                ?: return@flatMap emptyList()
            manifest.providers.mapNotNull { entry ->
                val stored = current.providers.firstOrNull { it.repoUrl == repo.url && it.id == entry.id }
                    ?: return@mapNotNull null
                val usable = stored.enabled && stored.sha256 != null && entry.enabled &&
                    !entry.disabledOn(NuvioManifest.PLATFORM) && entry.supports(type)
                if (usable) Triple(repo.url, entry, stored) else null
            }
        }
    }

    private fun forget() = synchronized(cache) { cache.clear() }

    private fun loaded(): Stored {
        state?.let { return it }
        val read = runCatching { json.decodeFromString(Stored.serializer(), stateFile.readText()) }.getOrNull()
            ?: Stored()
        state = read
        publish()
        return read
    }

    private fun save(stored: Stored) {
        directory.mkdirs()
        val temp = File(directory, "state.json.tmp")
        temp.writeText(json.encodeToString(Stored.serializer(), stored))
        if (!temp.renameTo(stateFile)) {
            stateFile.writeText(temp.readText())
            temp.delete()
        }
        state = stored
        publish()
    }

    private fun publish() {
        val current = state ?: return
        val errors = runErrors.value
        list.value = current.repos.sortedBy { it.position }.mapNotNull { repo ->
            val manifest = runCatching { NuvioManifest.parse(repo.manifestJson) }.getOrNull() ?: return@mapNotNull null
            PluginRepoView(
                url = repo.url,
                manifest = manifest,
                providers = manifest.providers.map { entry ->
                    val stored = current.providers.firstOrNull { it.repoUrl == repo.url && it.id == entry.id }
                    val usable = entry.enabled && !entry.disabledOn(NuvioManifest.PLATFORM)
                    PluginProviderView(
                        repoUrl = repo.url,
                        entry = entry,
                        enabled = usable && (stored?.enabled ?: defaultEnabled(entry)),
                        offByRepository = !entry.enabled,
                        unsupported = entry.disabledOn(NuvioManifest.PLATFORM),
                        ready = stored?.sha256 != null,
                        error = stored?.error ?: errors[key(repo.url, entry.id)],
                    )
                },
            )
        }
    }

    private fun scriptFile(repoUrl: String, id: String) = File(scripts, sha256(key(repoUrl, id)).take(32) + ".js")

    @Serializable
    private data class Stored(
        val repos: List<StoredRepo> = emptyList(),
        val providers: List<StoredProvider> = emptyList(),
    )

    @Serializable
    private data class StoredRepo(
        val url: String,
        val manifestJson: String,
        val position: Long,
        val addedAt: Long,
        val updatedAt: Long,
    )

    @Serializable
    private data class StoredProvider(
        val repoUrl: String,
        val id: String,
        val enabled: Boolean,
        val sha256: String?,
        val version: String?,
        val fetchedAt: Long?,
        val error: String?,
    )

    companion object {
        private const val RESULT_TTL_MS = 10 * 60_000L
        private const val ERROR_TTL_MS = 60_000L
        private const val FETCH_TIMEOUT_MS = 20_000L
        private const val CHANGED_SCRIPT = "The script changed since it was downloaded: update the repository"
        private val json = Json { ignoreUnknownKeys = true }

        /** `<manifest URL>#<id>`: [SCRAPER_ID] and the key of the provider's answers. */
        fun key(repoUrl: String, id: String) = "$repoUrl#$id"

        /** A new provider's switch: what the repository says, never on where it can't run. */
        fun defaultEnabled(entry: NuvioProviderEntry) = entry.enabled && !entry.disabledOn(NuvioManifest.PLATFORM)

        fun sha256(text: String): String =
            MessageDigest.getInstance("SHA-256").digest(text.toByteArray()).joinToString("") { "%02x".format(it) }
    }
}
