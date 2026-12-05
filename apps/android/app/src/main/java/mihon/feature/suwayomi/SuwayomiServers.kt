package mihon.feature.suwayomi

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import mihon.feature.media.core.MediaHttp
import okhttp3.OkHttpClient

/**
 * A Suwayomi server as stored. No secrets: the password lives encrypted in [SuwayomiServers.Passwords]. [sources] is
 * kept so library titles keep their source while the server is offline.
 */
@Serializable
data class SuwayomiServerRecord(
    val serverId: Long,
    val name: String,
    val url: String,
    val userName: String,
    val addedAt: Long,
    val sources: List<SuwayomiRemoteSource> = emptyList(),
) {
    /** "Suwayomi · host/path · user". */
    val subtitle: String
        get() = listOf("Suwayomi", url.substringAfter("://"), userName).filter { it.isNotEmpty() }.joinToString(" · ")
}

/**
 * Suwayomi servers (Sources › Your servers & folders): records in app-state preferences, passwords encrypted with the
 * Keystore. Each source installed on a server is one [SuwayomiSource] in [sources], which the source manager lists
 * with the installed extensions.
 */
class SuwayomiServers(
    private val http: MediaHttp,
    private val okHttp: OkHttpClient,
    private val storage: Storage,
    private val passwords: Passwords,
) {
    interface Storage {
        var servers: String
    }

    interface Passwords {
        fun get(serverId: Long): String?
        fun put(serverId: Long, password: String)
        fun remove(serverId: Long)
    }

    private val json = Json { ignoreUnknownKeys = true }
    private val _servers = MutableStateFlow(read())
    val servers: StateFlow<List<SuwayomiServerRecord>> = _servers.asStateFlow()
    private val _sources = MutableStateFlow(buildSources(_servers.value))
    val sources: StateFlow<List<SuwayomiSource>> = _sources.asStateFlow()

    private fun read(): List<SuwayomiServerRecord> =
        runCatching { json.decodeFromString<List<SuwayomiServerRecord>>(storage.servers) }.getOrDefault(emptyList())

    @Synchronized
    private fun write(list: List<SuwayomiServerRecord>) {
        storage.servers = json.encodeToString(list)
        _servers.value = list
        _sources.value = buildSources(list)
    }

    private fun buildSources(list: List<SuwayomiServerRecord>): List<SuwayomiSource> = list.flatMap { record ->
        val api = client(record)
        record.sources.map { SuwayomiSource(record.serverId, record.name, it, api, okHttp) }
    }

    fun record(serverId: Long): SuwayomiServerRecord? = _servers.value.firstOrNull { it.serverId == serverId }

    /** The server a Yorin source id belongs to, if it is a Suwayomi source. */
    fun source(sourceId: Long): SuwayomiSource? = _sources.value.firstOrNull { it.id == sourceId }

    fun client(record: SuwayomiServerRecord): SuwayomiClient =
        SuwayomiClient(http, record.url, record.userName, passwords.get(record.serverId).orEmpty())

    fun client(serverId: Long): SuwayomiClient = client(record(serverId) ?: throw SuwayomiException.Removed())

    /** Checks the address and login; returns what the server says it is. */
    suspend fun test(address: String, username: String, password: String): SuwayomiAbout {
        val url = SuwayomiRules.normalizeUrl(address) ?: throw SuwayomiException.InvalidAddress()
        return SuwayomiClient(http, url, username.trim(), password).about()
    }

    /** Checks the server, reads its sources and adds it (or replaces the one with the same address and user). */
    suspend fun add(name: String, address: String, username: String, password: String): SuwayomiServerRecord {
        val user = username.trim()
        val url = SuwayomiRules.normalizeUrl(address) ?: throw SuwayomiException.InvalidAddress()
        val api = SuwayomiClient(http, url, user, password)
        api.about()
        val sources = api.sources()
        val serverId = SuwayomiRules.serverId(url, user)
        val record = SuwayomiServerRecord(
            serverId = serverId,
            name = name.trim().ifEmpty { SuwayomiRules.defaultName(url) },
            url = url,
            userName = user,
            addedAt = record(serverId)?.addedAt ?: System.currentTimeMillis(),
            sources = sources,
        )
        if (user.isEmpty()) passwords.remove(serverId) else passwords.put(serverId, password)
        write(_servers.value.filterNot { it.serverId == serverId } + record)
        return record
    }

    /** Re-reads the server's sources (on its page and after extension changes). */
    suspend fun refreshSources(serverId: Long): SuwayomiServerRecord {
        val record = record(serverId) ?: throw SuwayomiException.Removed()
        val sources = client(record).sources()
        if (sources == record.sources) return record
        val updated = record.copy(sources = sources)
        write(_servers.value.map { if (it.serverId == serverId) updated else it })
        return updated
    }

    /** Forgets the server and its password. Library titles stay (as a missing source until it is added again). */
    fun remove(serverId: Long) {
        passwords.remove(serverId)
        write(_servers.value.filterNot { it.serverId == serverId })
    }
}
