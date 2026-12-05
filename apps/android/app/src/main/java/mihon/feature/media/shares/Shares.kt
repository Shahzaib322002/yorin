package mihon.feature.media.shares

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.SubtitleRef
import mihon.feature.media.runtime.MediaDetail
import mihon.feature.media.runtime.MediaEpisode
import mihon.feature.media.runtime.MediaItem
import mihon.feature.media.runtime.MediaOptions
import mihon.feature.media.runtime.MediaProvider
import mihon.feature.media.runtime.MediaSourceInfo
import mihon.feature.media.servers.ServerHealth
import kotlin.coroutines.cancellation.CancellationException

/** Why a share call failed, in words the screens show as they are. */
sealed class ShareException(message: String) : Exception(message) {
    class Unauthorized : ShareException("Wrong username or password")
    class NotFound : ShareException("This folder isn't on the server any more")
    class NotWebDav : ShareException("No WebDAV share at this address")
    class Http(status: Int) : ShareException("The server answered HTTP $status")
    class InvalidAddress : ShareException("That doesn't look like a share address")
    class NoShare(share: String) : ShareException("The server has no share called $share")
    class Removed : ShareException("This shared folder was removed. Add it again in Extensions › Servers.")
    class PasswordMissing(name: String) :
        ShareException("Add $name again in Extensions › Servers: its password is gone.")
}

/** A shared folder as stored. No secrets: the password lives encrypted in [Shares.Passwords]. */
@Serializable
data class ShareRecord(
    val sourceId: Long,
    val kind: String,
    val name: String,
    /** WebDAV: the normalised base URL. SMB: `smb://host[:port]/share[/folder]`. */
    val url: String,
    val userName: String,
    val addedAt: Long,
) {
    val shareKind: ShareKind get() = ShareKind.from(kind)

    /** Host and path, without the scheme. */
    val location: String get() = ShareRules.decodePercent(url.substringAfter("://"))

    /** "WebDAV · host/path · user". */
    val subtitle: String
        get() = listOf(shareKind.displayName, location, userName).filter { it.isNotEmpty() }.joinToString(" · ")
}

/** A client for one WebDAV share. The password only travels in the `Authorization` header. */
class WebDavClient(
    private val http: MediaHttp,
    val base: String,
    private val user: String,
    private val password: String,
) {
    /** The auth header, for requests and for the player (empty for a share without an account). */
    fun headers(): Map<String, String> =
        ShareRules.basicAuth(user, password)?.let { mapOf("Authorization" to it) }.orEmpty()

    fun url(path: String, folder: Boolean = false): String = ShareRules.fileUrl(base, path, folder)

    /** A folder's folders and video files (`PROPFIND`, `Depth: 1`), with the shared rules applied. */
    suspend fun list(folder: String): List<ShareEntry> {
        val headers = headers() + mapOf("Depth" to "1")
        val response = http.propfind(url(folder, folder = true), WebDavPropfind.BODY, headers)
        return when (response.status) {
            in 200..299 -> try {
                WebDavPropfind.entries(response.body, base, folder)
            } catch (e: WebDavPropfind.NotMultistatus) {
                throw ShareException.NotWebDav()
            }
            401, 403 -> throw ShareException.Unauthorized()
            404 -> throw ShareException.NotFound()
            405, 501 -> throw ShareException.NotWebDav()
            else -> throw ShareException.Http(response.status)
        }
    }

    fun stream(entry: ShareEntry): MediaStream =
        shareStream(url(entry.path), entry.name, headers(), entry.subtitles.map { it to url(it.path) })

    override fun toString(): String = "WebDavClient($base, user $user)"
}

/** A share file as a player stream (WebDAV plays the server URL; SMB plays the loopback bridge's URL). */
fun shareStream(
    url: String,
    name: String,
    headers: Map<String, String>,
    subtitles: List<Pair<ShareSubtitle, String>>,
): MediaStream = MediaStream(
    url = url,
    label = name,
    container = when (ShareRules.extension(name)) {
        "mp4", "m4v", "mov" -> StreamContainer.MP4
        "mkv" -> StreamContainer.MKV
        else -> StreamContainer.UNKNOWN
    },
    headers = headers,
    kind = StreamKind.RAW,
    subtitles = subtitles.map { (sub, link) -> SubtitleRef(link, sub.lang ?: sub.name, sub.lang) },
)

/** One share's listings and streams, whatever its protocol. */
class ShareBrowser internal constructor(
    val record: ShareRecord,
    private val webdav: WebDavClient?,
    private val smb: SmbAccount?,
    private val bridge: SmbBridge,
    private val health: ServerHealth,
) {
    /** A folder's entries; the outcome lands in [health] (a [ShareException] means the server answered). */
    suspend fun list(path: String): List<ShareEntry> {
        val entries = try {
            webdav?.list(path) ?: SmbSessions.session(requireNotNull(smb)).list(path)
        } catch (e: CancellationException) {
            throw e
        } catch (e: ShareException.Unauthorized) {
            health.signedOut(record.sourceId)
            throw e
        } catch (e: ShareException) {
            health.reachable(record.sourceId)
            throw e
        } catch (e: Exception) {
            health.unreachable(record.sourceId)
            throw e
        }
        health.reachable(record.sourceId)
        return entries
    }

    /** The file's stream, with the subtitles next to it (best effort: one listing of its folder). */
    suspend fun streams(path: String): List<MediaStream> {
        val name = ShareRules.lastSegment(path)
        val sibling = runCatching { list(ShareRules.parentPath(path)) }.getOrNull()
            ?.firstOrNull { !it.folder && it.path == path }
        val entry = sibling ?: ShareEntry(name, path, false, null)
        webdav?.let { return listOf(it.stream(entry)) }
        val account = requireNotNull(smb)
        return withContext(Dispatchers.IO) {
            val url = bridge.url(account, path)
            val subtitles = entry.subtitles.map { it to bridge.url(account, it.path) }
            listOf(shareStream(url, name, emptyMap(), subtitles))
        }
    }
}

/**
 * Shared folders (Extensions › Servers): WebDAV and SMB shares from a NAS or a PC. Records in app-state preferences,
 * passwords encrypted with the Keystore. Each share is one media source ([ShareProvider]); a video file is a movie-like
 * title with one episode whose url is the file's path in the share.
 */
class Shares(
    private val http: MediaHttp,
    private val storage: Storage,
    private val passwords: Passwords,
    private val bridge: SmbBridge,
    val health: ServerHealth = ServerHealth(),
) {
    interface Storage {
        var shares: String
    }

    interface Passwords {
        fun get(sourceId: Long): String?
        fun put(sourceId: Long, password: String)
        fun remove(sourceId: Long)
    }

    private val json = Json { ignoreUnknownKeys = true }
    private val _shares = MutableStateFlow(read())
    val shares: StateFlow<List<ShareRecord>> = _shares.asStateFlow()
    private val providers = mutableMapOf<Long, ShareProvider>()

    private fun read(): List<ShareRecord> =
        runCatching { json.decodeFromString<List<ShareRecord>>(storage.shares) }.getOrDefault(emptyList())

    private fun write(list: List<ShareRecord>) {
        storage.shares = json.encodeToString(list)
        _shares.value = list
    }

    fun record(sourceId: Long): ShareRecord? = _shares.value.firstOrNull { it.sourceId == sourceId }

    fun isShare(sourceId: Long): Boolean = record(sourceId) != null

    /** False when a share with an account lost its password (add it again). */
    fun hasPassword(record: ShareRecord): Boolean = record.userName.isEmpty() || passwords.get(record.sourceId) != null

    fun browser(sourceId: Long): ShareBrowser {
        val record = record(sourceId) ?: throw ShareException.Removed()
        val password = passwords.get(sourceId)
        if (password == null && record.userName.isNotEmpty()) throw ShareException.PasswordMissing(record.name)
        return browser(record, password.orEmpty())
    }

    private fun browser(record: ShareRecord, password: String): ShareBrowser = when (record.shareKind) {
        ShareKind.WEBDAV ->
            ShareBrowser(record, WebDavClient(http, record.url, record.userName, password), null, bridge, health)
        ShareKind.SMB -> {
            val address = ShareRules.normalizeSmb(record.url) ?: throw ShareException.InvalidAddress()
            ShareBrowser(record, null, SmbAccount(address, record.userName, password), bridge, health)
        }
    }

    fun provider(sourceId: Long): ShareProvider? {
        if (!isShare(sourceId)) return null
        return synchronized(providers) { providers.getOrPut(sourceId) { ShareProvider(this, sourceId) } }
    }

    /** Checks the share (lists its top folder with these details) and adds it, or updates its password. */
    suspend fun add(kind: ShareKind, address: String, username: String, password: String): ShareRecord {
        val user = username.trim()
        val url = when (kind) {
            ShareKind.WEBDAV -> ShareRules.normalizeWebDav(address)
            ShareKind.SMB -> ShareRules.normalizeSmb(address)?.url
        } ?: throw ShareException.InvalidAddress()
        val sourceId = ShareRules.sourceId(kind, url, user)
        val record = ShareRecord(sourceId, kind.raw, ShareRules.shareName(url), url, user, System.currentTimeMillis())
        browser(record, password).list("/")
        if (user.isEmpty() && password.isEmpty()) passwords.remove(sourceId) else passwords.put(sourceId, password)
        write(_shares.value.filterNot { it.sourceId == sourceId } + record)
        health.reachable(sourceId)
        return record
    }

    /** Forgets the share and its password. Titles in the library stay. */
    fun remove(sourceId: Long) {
        passwords.remove(sourceId)
        synchronized(providers) { providers.remove(sourceId) }
        health.forget(sourceId)
        write(_shares.value.filterNot { it.sourceId == sourceId })
    }
}

/** One share as a media source: a title is a file's path, and its only episode is the file itself. */
class ShareProvider(private val shares: Shares, val sourceId: Long) : MediaProvider {

    private val record get() = shares.record(sourceId)

    override val name: String get() = record?.name ?: "Shared folder"

    override val info: MediaSourceInfo
        get() = MediaSourceInfo(
            name = name,
            lang = "",
            baseUrl = null,
            logo = null,
            type = listOf("movie"),
            version = null,
            raw = JsonObject(emptyMap()),
        )

    override suspend fun getDetail(url: String, options: MediaOptions): MediaDetail {
        val record = record ?: throw ShareException.Removed()
        val file = ShareRules.lastSegment(url)
        return MediaDetail(
            item = MediaItem(
                id = url,
                title = ShareRules.fileTitle(file),
                url = url,
                cover = null,
                englishTitle = null,
                type = "movie",
                year = null,
                genres = emptyList(),
                subCount = null,
                dubCount = null,
                raw = JsonObject(emptyMap()),
            ),
            description = "${record.name} · ${record.shareKind.displayName}\n$url",
            status = null,
            genres = emptyList(),
            studios = emptyList(),
            episodes = listOf(
                MediaEpisode(
                    id = url,
                    number = 1.0,
                    title = file,
                    url = url,
                    thumbnail = null,
                    raw = buildJsonObject {},
                ),
            ),
            malId = null,
            anilistId = null,
            tmdbId = null,
            tmdbIsTv = false,
            raw = buildJsonObject {},
        )
    }

    override suspend fun episodesOf(url: String, options: MediaOptions): List<MediaEpisode> = emptyList()

    override suspend fun getVideoSources(episodeUrl: String, options: MediaOptions): List<MediaStream> =
        shares.browser(sourceId).streams(episodeUrl)
}
