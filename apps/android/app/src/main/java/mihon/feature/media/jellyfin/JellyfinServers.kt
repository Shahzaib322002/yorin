package mihon.feature.media.jellyfin

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.servers.ServerHealth
import java.util.UUID

/** A server account as stored. No secrets: the token lives encrypted in [JellyfinServers.Tokens]. */
@Serializable
data class ServerRecord(
    val sourceId: Long,
    val kind: String,
    val serverId: String,
    val name: String,
    val url: String,
    val userId: String,
    val userName: String,
    val addedAt: Long,
) {
    val serverKind: ServerKind get() = ServerKind.from(kind)

    val host: String get() = url.substringAfter("://").substringBefore('/').substringBefore(':')
}

/**
 * The servers the user added (Extensions › Servers): records in plain preferences, tokens encrypted with the Keystore,
 * one device id per install. Each signed-in account is one media source ([JellyfinProvider]).
 */
class JellyfinServers(
    private val http: MediaHttp,
    private val storage: Storage,
    private val tokens: Tokens,
    private val version: String,
    private val scope: CoroutineScope,
    val health: ServerHealth = ServerHealth(),
) {
    /** Where the plain values go (the server list and the device id). */
    interface Storage {
        var servers: String
        var deviceId: String
    }

    interface Tokens {
        fun get(sourceId: Long): String?
        fun put(sourceId: Long, token: String)
        fun remove(sourceId: Long)
    }

    private val json = Json { ignoreUnknownKeys = true }
    private val _servers = MutableStateFlow(read())
    val servers: StateFlow<List<ServerRecord>> = _servers.asStateFlow()
    private val providers = mutableMapOf<Long, JellyfinProvider>()

    private fun read(): List<ServerRecord> =
        runCatching { json.decodeFromString<List<ServerRecord>>(storage.servers) }.getOrDefault(emptyList())

    private fun write(list: List<ServerRecord>) {
        storage.servers = json.encodeToString(list)
        _servers.value = list
    }

    private fun clientInfo(): ClientInfo {
        val id = storage.deviceId.ifBlank {
            UUID.randomUUID().toString().replace("-", "").also { storage.deviceId = it }
        }
        return ClientInfo(client = "Yorin", device = "Yorin Android", deviceId = id, version = version)
    }

    fun record(sourceId: Long): ServerRecord? = _servers.value.firstOrNull { it.sourceId == sourceId }

    fun isServer(sourceId: Long): Boolean = record(sourceId) != null

    fun isSignedIn(sourceId: Long): Boolean = tokens.get(sourceId) != null

    /** The signed-in client for a server; throws when it was removed or its token is gone. */
    fun client(sourceId: Long): JellyfinClient {
        val record = record(sourceId) ?: throw JellyfinException.Http(404)
        val token = tokens.get(sourceId) ?: throw JellyfinException.SignedOut(record.name)
        return JellyfinClient(health.track(sourceId, http), record.url, record.serverKind, clientInfo())
            .signedIn(token, record.userId)
    }

    private val counted = mutableSetOf<Long>()

    /** Asks a signed-in server for its movie and show counts, once per session (again after a failure, which lands in [health]). */
    suspend fun loadCounts(sourceId: Long) {
        if (!isSignedIn(sourceId) || !synchronized(counted) { counted.add(sourceId) }) return
        runCatching { client(sourceId).counts() }
            .onSuccess { health.counts(sourceId, it.movies, it.shows) }
            .onFailure { synchronized(counted) { counted.remove(sourceId) } }
    }

    fun provider(sourceId: Long): JellyfinProvider? {
        if (!isServer(sourceId)) return null
        return synchronized(providers) { providers.getOrPut(sourceId) { JellyfinProvider(this, sourceId) } }
    }

    /** Signs in and adds the server (or refreshes its token when it is already added). */
    suspend fun add(address: String, username: String, password: String): ServerRecord {
        val base = JellyfinRules.normalizeServerUrl(address) ?: throw JellyfinException.InvalidAddress()
        val info = JellyfinClient(http, base, ServerKind.JELLYFIN, clientInfo()).systemInfo()
        val auth = JellyfinClient(http, base, info.kind, clientInfo()).authenticate(username.trim(), password)
        val serverId = auth.serverId ?: info.id
        val sourceId = JellyfinRules.sourceId(serverId, auth.userId)
        tokens.put(sourceId, auth.token)
        val record = ServerRecord(
            sourceId = sourceId,
            kind = info.kind.raw,
            serverId = serverId,
            name = info.name,
            url = base,
            userId = auth.userId,
            userName = auth.userName,
            addedAt = System.currentTimeMillis(),
        )
        write(_servers.value.filterNot { it.sourceId == sourceId } + record)
        synchronized(counted) { counted.remove(sourceId) }
        health.reachable(sourceId)
        return record
    }

    /** Signs out (best effort) and forgets the server. Titles in the library stay. */
    fun remove(sourceId: Long) {
        val client = runCatching { client(sourceId) }.getOrNull()
        tokens.remove(sourceId)
        synchronized(providers) { providers.remove(sourceId) }
        health.forget(sourceId)
        write(_servers.value.filterNot { it.sourceId == sourceId })
        if (client != null) scope.launch { client.logout() }
    }

    /** Runs a report in the background; a failure never reaches the player. */
    fun background(block: suspend () -> Unit) {
        scope.launch { runCatching { block() } }
    }
}
