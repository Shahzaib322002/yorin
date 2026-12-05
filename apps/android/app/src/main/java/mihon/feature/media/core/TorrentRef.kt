package mihon.feature.media.core

/**
 * What a torrent stream from an add-on needs to play (desktop `yorin_stremio::TorrentRef`): the info hash, the
 * add-on's `fileIdx` and its `sources` (`tracker:<url>`, `dht:<hash>`), plus the seeders its text gives.
 */
data class TorrentRef(
    /** 40 lower-case hex characters. */
    val infoHash: String,
    val fileIdx: Int? = null,
    val sources: List<String> = emptyList(),
    val seeders: Int? = null,
)

/** A torrent a debrid service has cached: [service] is its short code ("TB" for TorBox). */
data class DebridRef(val service: String, val torrent: TorrentRef)

/** Info hashes and magnet links as add-ons give them, and the seeders and size their text shows. */
object TorrentMagnet {

    private val HEX = Regex("^[0-9a-fA-F]{40}$")

    /** 40 hex characters (any case) or 32 base32 characters, with or without `urn:btih:` → lower-case hex. */
    fun infoHash(raw: String): String? {
        val value = raw.trim().removePrefix("urn:btih:").removePrefix("URN:BTIH:")
        if (HEX.matches(value)) return value.lowercase()
        if (value.length == 32) return base32(value)?.joinToString("") { "%02x".format(it) }
        return null
    }

    /** The info hash of a `magnet:` URL (`xt=urn:btih:…`). */
    fun hashOfMagnet(url: String): String? {
        if (!url.startsWith("magnet:?", ignoreCase = true)) return null
        return params(url).filter { it.first.equals("xt", true) }.firstNotNullOfOrNull { infoHash(it.second) }
    }

    /** The `tr=` trackers of a `magnet:` URL, decoded. */
    fun trackersOfMagnet(url: String): List<String> =
        params(url).filter { it.first.equals("tr", true) }.map { it.second }

    /** The identity a torrent stream carries as its URL: never played, only told apart from other streams. */
    fun identity(infoHash: String, fileIdx: Int?): String =
        "magnet:?xt=urn:btih:$infoHash" + (fileIdx?.let { "&so=$it" } ?: "")

    /** "👤 52" (most torrent add-ons) or "Seeders: 52" / "seeds 52". */
    fun seeders(text: String): Int? {
        fun digitsAfter(rest: String): Int? =
            rest.trimStart { it.isWhitespace() || it == ':' }.takeWhile { it in '0'..'9' }.toIntOrNull()
        val person = text.indexOf("👤")
        if (person >= 0) digitsAfter(text.substring(person + 2))?.let { return it }
        val lower = text.lowercase()
        return listOf("seeders", "seeds").firstNotNullOfOrNull { word ->
            lower.indexOf(word).takeIf { it >= 0 }?.let { digitsAfter(lower.substring(it + word.length)) }
        }
    }

    /** "💾 1.2 GB", "700 MB", "4.37 GiB" → bytes. */
    fun sizeBytes(text: String): Long? {
        val words = text.split(Regex("\\s+")).filter(String::isNotEmpty)
        return words.zipWithNext().firstNotNullOfOrNull { (number, unit) ->
            val n = number.removePrefix("💾").replace(',', '.').toDoubleOrNull() ?: return@firstNotNullOfOrNull null
            val multiplier = when (unit.trimEnd { !it.isLetter() }.uppercase()) {
                "TB", "TIB" -> 1024.0 * 1024 * 1024 * 1024
                "GB", "GIB" -> 1024.0 * 1024 * 1024
                "MB", "MIB" -> 1024.0 * 1024
                else -> return@firstNotNullOfOrNull null
            }
            (n * multiplier).toLong()
        }
    }

    private fun params(url: String): List<Pair<String, String>> {
        val query = url.substringAfter('?', "")
        if (query.isEmpty()) return emptyList()
        return query.split('&').mapNotNull { part ->
            val eq = part.indexOf('=')
            if (eq <= 0) null else part.substring(0, eq) to decode(part.substring(eq + 1))
        }
    }

    private fun decode(value: String): String = try {
        java.net.URLDecoder.decode(value, "UTF-8")
    } catch (_: IllegalArgumentException) {
        value
    }

    private fun base32(value: String): ByteArray? {
        var bits = 0L
        var count = 0
        val out = ArrayList<Byte>(20)
        for (c in value.uppercase()) {
            val v = when (c) {
                in 'A'..'Z' -> c - 'A'
                in '2'..'7' -> c - '2' + 26
                else -> return null
            }
            bits = (bits shl 5) or v.toLong()
            count += 5
            if (count >= 8) {
                count -= 8
                out += (bits shr count).toByte()
                bits = bits and ((1L shl count) - 1)
            }
        }
        return out.takeIf { it.size == 20 }?.toByteArray()
    }
}
