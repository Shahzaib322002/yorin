package mihon.feature.media.torbox

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withTimeoutOrNull
import mihon.feature.media.core.DebridRef
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.StreamOffer

/**
 * TorBox, a debrid service (docs/TORBOX.md): with an API key (encrypted with the Keystore, never in backups), the
 * add-ons' torrents TorBox has cached become "TB ⚡" web streams, listed with the web and debrid streams and before
 * every P2P torrent. Their link is fetched only when one plays.
 */
class TorBox(private val http: MediaHttp, private val keys: KeyStore) {

    /** Where the key lives; nothing else ever holds it. */
    interface KeyStore {
        fun get(): String?
        fun put(key: String)
        fun remove()
    }

    private val _connected = MutableStateFlow(keys.get() != null)
    val connected: StateFlow<Boolean> = _connected.asStateFlow()

    /** One client per key, so the torrents it found are remembered for the session. */
    @Volatile
    private var client: Pair<String, TorBoxClient>? = null

    private fun client(): TorBoxClient? {
        val key = keys.get()?.takeIf { it.isNotBlank() } ?: return null
        client?.takeIf { it.first == key }?.let { return it.second }
        return TorBoxClient(http, key).also { client = key to it }
    }

    /** Checks [key] with TorBox and keeps it when TorBox accepts it. */
    suspend fun connect(key: String): TorBoxAccount {
        val trimmed = key.trim()
        if (trimmed.isEmpty() || trimmed.any(Char::isWhitespace)) throw TorBoxException.Unauthorized()
        val account = TorBoxClient(http, trimmed).account()
        keys.put(trimmed)
        _connected.value = true
        return account
    }

    suspend fun account(): TorBoxAccount = (client() ?: throw TorBoxException.Unauthorized()).account()

    fun disconnect() {
        keys.remove()
        client = null
        _connected.value = false
    }

    /**
     * [offer] with the torrents TorBox has cached as TorBox streams (one batched check); [offer] unchanged without a
     * key, without torrents, or when TorBox fails or is slow.
     */
    suspend fun withCached(offer: StreamOffer): StreamOffer {
        if (offer.torrents.isEmpty()) return offer
        val client = client() ?: return offer
        val cached = try {
            withTimeoutOrNull(TorBoxClient.CHECK_TIMEOUT_MS + 1_000) {
                client.cached(offer.torrents.mapNotNull { it.torrent?.infoHash })
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            null
        } ?: return offer
        return apply(offer, cached)
    }

    /** A listed TorBox stream, its link fetched now; [episode] (season, number) picks the file of a season pack. */
    suspend fun start(stream: MediaStream, episode: Pair<Int, Int>?): MediaStream {
        val debrid = requireNotNull(stream.debrid) { "Not a TorBox stream" }
        val client = client() ?: throw TorBoxException.Unauthorized()
        val url = client.link(debrid.torrent.infoHash, debrid.torrent.fileIdx, stream.file?.filename, episode)
        return stream.copy(
            url = url,
            container = stream.container.takeIf { it != StreamContainer.UNKNOWN } ?: StreamContainer.sniff(url),
            headers = emptyMap(),
        )
    }

    companion object {
        /**
         * [offer] with every torrent whose hash is in [cached] moved from its torrents to its streams as a TorBox
         * stream ("TorBox · <add-on>", "TB ⚡", a `yorin-torbox://` placeholder URL); the rest stay torrents.
         */
        fun apply(offer: StreamOffer, cached: Set<String>): StreamOffer {
            if (cached.isEmpty()) return offer
            val (onTorBox, p2p) = offer.torrents.partition { stream ->
                stream.torrent?.infoHash?.let(TorBoxApi::normalizeHash)?.let { it in cached } == true
            }
            if (onTorBox.isEmpty()) return offer
            return offer.copy(
                streams = offer.streams + onTorBox.map(::stream),
                torrents = p2p,
                hiddenTorrents = (offer.hiddenTorrents - onTorBox.size).coerceAtLeast(0),
            )
        }

        /** The TorBox stream for a cached torrent. */
        fun stream(torrent: MediaStream): MediaStream {
            val ref = requireNotNull(torrent.torrent)
            return torrent.copy(
                url = "${TorBoxApi.PLACEHOLDER_SCHEME}://${ref.infoHash}/${ref.fileIdx ?: "-"}",
                label = TorBoxApi.label(torrent.label),
                detail = listOfNotNull("${TorBoxApi.DEBRID_CODE} ⚡", torrent.detail).joinToString(" · "),
                torrent = null,
                debrid = DebridRef(TorBoxApi.DEBRID_CODE, ref),
            )
        }
    }
}
