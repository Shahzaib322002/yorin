package mihon.feature.media.runtime

import eu.kanade.tachiyomi.network.awaitSuccess
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import mihon.feature.media.aniyomi.AniyomiExtensionManager
import mihon.feature.media.aniyomi.GitHubRepoLinks
import okhttp3.CacheControl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import shiori.domain.media.model.MediaSourceRepo
import shiori.domain.media.repository.MediaSourceRepoRepository
import java.io.File

/** Downloads repository indexes, scripts and icons. */
fun interface MediaRepoFetcher {
    suspend fun fetch(url: String): ByteArray
}

/** Fetches past every cache (HTTP cache and CDN): `FORCE_NETWORK` plus a throwaway query parameter. */
class OkHttpMediaRepoFetcher(
    private val client: OkHttpClient,
    private val now: () -> Long = System::currentTimeMillis,
) : MediaRepoFetcher {
    override suspend fun fetch(url: String): ByteArray = withContext(Dispatchers.IO) {
        val parsed = url.toHttpUrl()
        MediaNetworkGuard.check(parsed)
        val busted = parsed.newBuilder().addQueryParameter("_", now().toString()).build()
        val request = Request.Builder().url(busted).cacheControl(CacheControl.FORCE_NETWORK).build()
        client.newCall(request).awaitSuccess().use { it.body.bytes() }
    }
}

/** An installed, loaded media source. */
class InstalledMediaSource internal constructor(
    val entry: MediaRepoEntry,
    val host: MediaSourceHost,
    val icon: File?,
    /** SHA-256 of the installed script: checked against the repo (ours) or pinned on first use (Zangetsu). */
    val sha256: String,
) {
    val id: Long get() = entry.sourceId
    val verified: Boolean get() = entry.verified
}

/**
 * Media source repositories and installed media sources. Repositories live in the media database's
 * `media_source_repo` table; each installed source in `files/media-sources/sources/<sourceId>/` as `source.js`,
 * `manifest.json` (the repo entry and the script's SHA-256) and `icon.png`.
 *
 * Our `media.json` pins every script by SHA-256 and a mismatch is refused. A Zangetsu repo has no hashes: its script is
 * trusted on first use (the hash is pinned at install), shown as unverified, and a later download with a different hash
 * but no newer version is refused.
 */
class MediaSourceManager(
    private val directory: File,
    private val repos: MediaSourceRepoRepository,
    private val fetcher: MediaRepoFetcher,
    private val environment: MediaHostEnvironment,
    private val prelude: () -> String,
    private val settings: (sourceId: Long) -> MediaSettingsStore,
    private val scope: CoroutineScope,
    autoLoad: Boolean = true,
    /** Installed Aniyomi extensions join [installed]; their repositories are added and refreshed here too. */
    private val aniyomi: AniyomiExtensionManager? = null,
) {
    data class Broken(val sourceId: Long, val name: String, val reason: String)

    @Serializable
    private data class Manifest(val entry: MediaRepoEntry, val sha256: String)

    private val mutex = Mutex()
    private val repoList = MutableStateFlow<List<MediaSourceRepo>>(emptyList())
    private val indexes = MutableStateFlow<Map<String, MediaRepoIndex>>(emptyMap())
    private val errors = MutableStateFlow<Map<String, String>>(emptyMap())
    private val installedMap = MutableStateFlow<Map<Long, InstalledMediaSource>?>(null)
    private val brokenMap = MutableStateFlow<Map<Long, Broken>>(emptyMap())

    val repositories: StateFlow<List<MediaSourceRepo>> = repoList.asStateFlow()

    /** Repository URL → why its last refresh failed. */
    val repositoryErrors: StateFlow<Map<String, String>> = errors.asStateFlow()

    /** Null until the installed sources have loaded. */
    val installed: StateFlow<Map<Long, InstalledMediaSource>?> = if (aniyomi == null) {
        installedMap.asStateFlow()
    } else {
        combine(installedMap, aniyomi.sources) { js, anime -> js?.let { anime + it } }
            .stateIn(scope, SharingStarted.Eagerly, null)
    }
    val broken: StateFlow<Map<Long, Broken>> = brokenMap.asStateFlow()

    /** Every entry of every repository, from the last refresh. Aniyomi repositories list theirs in [aniyomi]. */
    val available: Flow<List<MediaRepoEntry>> =
        combine(repoList, indexes) { list, map -> list.flatMap { map[it.url]?.entries.orEmpty() } }

    /** Repository entries newer than the installed source with the same id. */
    val updates: Flow<List<MediaRepoEntry>> = combine(available, installedMap) { entries, installed ->
        entries.filter { entry -> installed?.get(entry.sourceId)?.let { entry.isNewerThan(it.entry) } == true }
    }

    init {
        if (autoLoad) scope.launch(Dispatchers.IO) { start() }
    }

    /** Loads repositories and installed sources. Idempotent. No repository is built in. */
    suspend fun start() {
        repoList.value = repos.getAll()
        loadInstalled()
        aniyomi?.awaitLoaded()
    }

    fun source(sourceId: Long): MediaSourceHost? =
        installedMap.value?.get(sourceId)?.host ?: aniyomi?.sources?.value?.get(sourceId)?.host

    // Repositories

    /** Fetches [url], detects its format and stores it. Throws [MediaRepoFormatException] for anything else. */
    suspend fun addRepository(url: String): MediaRepoIndex {
        val resolved = url.trim().let { GitHubRepoLinks.indexUrl(it) ?: it }
        val data = fetcher.fetch(resolved)
        val anime = aniyomiStore(resolved, data)
        if (anime != null) {
            repos.upsert(MediaSourceRepo(anime.indexUrl, anime.name, MediaRepoFormat.ANIYOMI.kind, anime.signingKey))
            repoList.value = repos.getAll()
            aniyomi?.repositoriesChanged()
            return MediaRepoIndex(anime.indexUrl, MediaRepoFormat.ANIYOMI, anime.name, emptyList(), anime.count)
        }
        val index = MediaRepoParser.parse(resolved, data.toString(Charsets.UTF_8))
        repos.upsert(MediaSourceRepo(index.url, index.name, index.format.kind, null))
        repoList.value = repos.getAll()
        indexes.update { it + (index.url to index) }
        return index
    }

    private data class AnimeStore(val indexUrl: String, val name: String, val signingKey: String, val count: Int)

    /** The Aniyomi repository [data] is, or null when it's another format (which then reports its own error). */
    private suspend fun aniyomiStore(url: String, data: ByteArray): AnimeStore? {
        val manager = aniyomi ?: return null
        if (MediaRepoParser.detect(data.toString(Charsets.UTF_8)) != null) return null
        return try {
            manager.read(url, data).let {
                AnimeStore(it.indexUrl, it.name, it.signingKey, it.extensions.orEmpty().size)
            }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: Exception) {
            null
        }
    }

    /** Forgets [url]; sources installed from it stay installed. */
    suspend fun removeRepository(url: String) {
        repos.delete(url)
        repoList.value = repos.getAll()
        indexes.update { it - url }
        errors.update { it - url }
        aniyomi?.forget(url)
    }

    /** Re-reads every repository. A failing one keeps its last index and reports in [repositoryErrors]. */
    suspend fun refresh() {
        repoList.value = repos.getAll()
        repoList.value.forEach { repo ->
            try {
                if (repo.kind == MediaRepoFormat.ANIYOMI.kind) {
                    aniyomi?.refresh(repo)
                    errors.update { it - repo.url }
                    return@forEach
                }
                val index = fetchIndex(repo.url)
                if (index.format.kind != repo.kind || index.name != repo.name) {
                    repos.upsert(repo.copy(name = index.name, kind = index.format.kind))
                }
                indexes.update { it + (repo.url to index) }
                errors.update { it - repo.url }
            } catch (e: Exception) {
                errors.update { it + (repo.url to (e.message ?: e.toString())) }
            }
        }
        repoList.value = repos.getAll()
    }

    private suspend fun fetchIndex(url: String): MediaRepoIndex =
        MediaRepoParser.parse(url, fetcher.fetch(url).toString(Charsets.UTF_8))

    // Sources

    /**
     * Downloads, checks and loads [entry], replacing any installed version. Nothing is written unless the script
     * passes its check and loads.
     */
    suspend fun install(entry: MediaRepoEntry): InstalledMediaSource = withContext(Dispatchers.IO) {
        if (entry.mediaApi > MEDIA_API_LEVEL) {
            throw MediaLoadException("${entry.name} needs mediaApi ${entry.mediaApi}; this app has $MEDIA_API_LEVEL")
        }
        val data = fetcher.fetch(entry.scriptUrl)
        val digest = MediaPrelude.sha256(data)
        val expected = entry.sha256
        if (expected != null &&
            !digest.equals(expected, ignoreCase = true)
        ) {
            throw MediaChecksumException(expected, digest)
        }
        mutex.withLock {
            val current = installedMap.value?.get(entry.sourceId)
            if (expected == null && current != null && current.sha256 != digest && !entry.isNewerThan(current.entry)) {
                throw MediaChecksumException(current.sha256, digest)
            }
            val host = load(entry, data.toString(Charsets.UTF_8))
            val folder = folder(entry.sourceId).apply { mkdirs() }
            File(folder, SCRIPT).writeAtomically(data)
            File(folder, MANIFEST).writeAtomically(
                mediaJson.encodeToString(Manifest.serializer(), Manifest(entry, digest)).toByteArray(),
            )
            val icon = File(folder, ICON)
            val iconData = entry.iconUrl?.let { runCatching { fetcher.fetch(it) }.getOrNull() }
            if (iconData != null) icon.writeAtomically(iconData) else icon.delete()
            InstalledMediaSource(entry, host, icon.takeIf { it.exists() }, digest).also { replace(entry.sourceId, it) }
        }
    }

    /** Installs the newest available entry for [sourceId]; returns null when there is none newer. */
    suspend fun update(sourceId: Long, available: List<MediaRepoEntry>): InstalledMediaSource? {
        val current = installedMap.value?.get(sourceId) ?: return null
        val newer = available.filter { it.sourceId == sourceId && it.isNewerThan(current.entry) }
            .maxWithOrNull { a, b ->
                if (a.isNewerThan(b)) {
                    1
                } else if (b.isNewerThan(a)) {
                    -1
                } else {
                    0
                }
            }
            ?: return null
        return install(newer)
    }

    suspend fun uninstall(sourceId: Long) = withContext(Dispatchers.IO) {
        mutex.withLock {
            folder(sourceId).deleteRecursively()
            settings(sourceId).clear()
            replace(sourceId, null)
        }
    }

    private suspend fun loadInstalled() = mutex.withLock {
        val loaded = mutableMapOf<Long, InstalledMediaSource>()
        val broken = mutableMapOf<Long, Broken>()
        File(directory, SOURCES).listFiles()?.filter { it.isDirectory }?.forEach { folder ->
            val id = folder.name.toLongOrNull() ?: return@forEach
            if (installedMap.value?.containsKey(id) == true) {
                loaded[id] = installedMap.value!![id]!!
                return@forEach
            }
            var name = folder.name
            // Throwable: one bad source must not keep the others from loading
            try {
                val manifest = mediaJson.decodeFromString(Manifest.serializer(), File(folder, MANIFEST).readText())
                name = manifest.entry.name
                val data = File(folder, SCRIPT).readBytes()
                val digest = MediaPrelude.sha256(data)
                if (digest != manifest.sha256) throw MediaChecksumException(manifest.sha256, digest)
                val host = load(manifest.entry, data.toString(Charsets.UTF_8))
                loaded[id] =
                    InstalledMediaSource(manifest.entry, host, File(folder, ICON).takeIf { it.exists() }, digest)
            } catch (e: Throwable) {
                environment.log("error", "Couldn't load media source ${folder.name}: ${e.message}")
                broken[id] = Broken(id, name, e.message ?: e.toString())
            }
        }
        brokenMap.value = broken
        installedMap.value = loaded
    }

    private suspend fun load(entry: MediaRepoEntry, script: String): MediaSourceHost = MediaSourceHost.load(
        prelude = prelude(),
        script = script,
        key = entry.key,
        id = entry.sourceId,
        settings = settings(entry.sourceId),
        environment = environment,
    )

    private fun replace(sourceId: Long, source: InstalledMediaSource?) {
        val previous = installedMap.value?.get(sourceId)
        installedMap.update { map ->
            if (source ==
                null
            ) {
                map.orEmpty() - sourceId
            } else {
                map.orEmpty() + (sourceId to source)
            }
        }
        brokenMap.update { it - sourceId }
        if (previous != null && previous.host !== source?.host) previous.host.close()
    }

    private fun folder(sourceId: Long) = File(File(directory, SOURCES), sourceId.toString())

    private fun File.writeAtomically(data: ByteArray) {
        parentFile?.mkdirs()
        val temporary = File(parentFile, "$name.tmp")
        temporary.writeBytes(data)
        if (!temporary.renameTo(this)) {
            temporary.delete()
            throw IllegalStateException("Couldn't write $path")
        }
    }

    companion object {
        private const val SOURCES = "sources"
        private const val SCRIPT = "source.js"
        private const val MANIFEST = "manifest.json"
        private const val ICON = "icon.png"
    }
}
