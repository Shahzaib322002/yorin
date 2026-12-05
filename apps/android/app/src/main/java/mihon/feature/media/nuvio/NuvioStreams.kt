package mihon.feature.media.nuvio

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.longOrNull
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamOffer
import mihon.feature.media.core.StreamRanker
import mihon.feature.media.stremio.StremioStream
import mihon.feature.media.stremio.StremioStreams
import mihon.feature.media.stremio.StremioSubtitle
import java.net.URLDecoder

/** A provider's stream, normalised (docs/NUVIO_PLUGINS.md, "Streams"). [url] is `http(s)://` or `magnet:`. */
data class PluginStream(
    val url: String,
    val name: String? = null,
    val title: String? = null,
    /** As given: "1080p", "4K", "720", "Auto"… */
    val quality: String? = null,
    /** As given: "1.4 GB", or a byte count as text. */
    val size: String? = null,
    val headers: Map<String, String> = emptyMap(),
    /** Set for torrents: the lower-case info hash. */
    val infoHash: String? = null,
    val fileIdx: Long? = null,
    /** `tracker:<url>` sources (a magnet's `tr=` and `sources`). */
    val sources: List<String> = emptyList(),
    val filename: String? = null,
    val language: String? = null,
    val seeders: Long? = null,
    val subtitles: List<PluginSubtitle> = emptyList(),
) {
    /** The shape the shared fixtures compare (`contracts/fixtures/nuvio/cases.json`). */
    fun toJson(): JsonObject = JsonObject(
        mapOf(
            "url" to JsonPrimitive(url),
            "name" to JsonPrimitive(name),
            "title" to JsonPrimitive(title),
            "quality" to JsonPrimitive(quality),
            "size" to JsonPrimitive(size),
            "headers" to JsonObject(headers.mapValues { JsonPrimitive(it.value) }),
            "infoHash" to JsonPrimitive(infoHash),
            "fileIdx" to JsonPrimitive(fileIdx),
            "sources" to JsonArray(sources.map { JsonPrimitive(it) }),
            "filename" to JsonPrimitive(filename),
            "language" to JsonPrimitive(language),
            "seeders" to JsonPrimitive(seeders),
            "subtitles" to JsonArray(
                subtitles.map {
                    JsonObject(
                        mapOf(
                            "url" to JsonPrimitive(it.url),
                            "lang" to JsonPrimitive(it.lang),
                            "label" to JsonPrimitive(it.label),
                        ),
                    )
                },
            ),
        ),
    )
}

data class PluginSubtitle(val url: String, val lang: String?, val label: String?)

/** Reads providers' stream objects leniently and turns them into the add-on stream path's input. */
object NuvioStreams {

    private val HEX = Regex("[0-9a-fA-F]{40}")
    private val BASE32 = Regex("[A-Za-z0-9]{32}")

    /** One stream object, or null when it has nothing playable. */
    fun normalize(element: JsonElement): PluginStream? {
        val v = element as? JsonObject ?: return null
        val rawUrl = v.text("url") ?: (v["url"] as? JsonObject)?.text("url") ?: v.text("link")
        val hints = v["behaviorHints"] as? JsonObject
        val headers = stringMap(v["headers"]).ifEmpty {
            stringMap(((hints?.get("proxyHeaders") as? JsonObject)?.get("request")))
        }.ifEmpty { stringMap(hints?.get("headers")) }
        val sources = (v["sources"] as? JsonArray).orEmpty()
            .mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }
            .toMutableList()
        val fileIdx = (v["fileIdx"] as? JsonPrimitive)?.takeIf { !it.isString }?.longOrNull?.takeIf { it >= 0 }
        val hash = v.text("infoHash")?.let(::infoHash) ?: rawUrl?.let(::magnetHash)
        val url = when {
            hash != null -> {
                rawUrl?.takeIf { it.lowercase().startsWith("magnet:") }?.let { magnet ->
                    magnet.substringAfter('?', "").split('&').forEach { pair ->
                        val key = pair.substringBefore('=')
                        if (key == "tr") sources += "tracker:${decode(pair.substringAfter('=', ""))}"
                    }
                }
                if (fileIdx != null) "magnet:?xt=urn:btih:$hash&so=$fileIdx" else "magnet:?xt=urn:btih:$hash"
            }
            rawUrl != null && isHttp(rawUrl) -> rawUrl
            else -> return null
        }
        val subtitles = (v["subtitles"] as? JsonArray).orEmpty().mapNotNull { item ->
            val s = item as? JsonObject ?: return@mapNotNull null
            val subUrl = s.text("url")?.takeIf(::isHttp) ?: return@mapNotNull null
            PluginSubtitle(subUrl, s.text("lang") ?: s.text("language"), s.text("label") ?: s.text("name"))
        }
        return PluginStream(
            url = url,
            name = v.text("name"),
            title = v.text("title") ?: v.text("description"),
            quality = v.text("quality") ?: v.text("resolution"),
            size = v.text("size"),
            headers = headers,
            infoHash = hash,
            fileIdx = fileIdx,
            sources = sources,
            filename = v.text("filename") ?: hints?.text("filename"),
            language = v.text("language"),
            seeders = (v["seeders"] as? JsonPrimitive)?.takeIf { !it.isString }?.longOrNull?.takeIf { it >= 0 },
            subtitles = subtitles,
        )
    }

    /** A v1 info hash: 40 hex or 32 base32 characters, lower-cased. */
    fun infoHash(raw: String): String? {
        val text = raw.trim()
        return text.takeIf { HEX.matches(it) || BASE32.matches(it) }?.lowercase()
    }

    private fun magnetHash(url: String): String? {
        val lower = url.lowercase()
        val start = lower.indexOf("urn:btih:").takeIf { it >= 0 } ?: return null
        return infoHash(lower.substring(start + "urn:btih:".length).substringBefore('&'))
    }

    /** "1080p", "4K", "720", "2160p HDR" → "1080p" for the ranker; null for "Auto" or unknown. */
    fun qualityLabel(quality: String): String? {
        val lower = quality.lowercase()
        if ("4k" in lower || "uhd" in lower) return "2160p"
        val digits = lower.split(Regex("[^0-9]+")).firstOrNull { it.length in 3..4 } ?: return null
        val height = digits.toIntOrNull()?.takeIf { it in 144..4320 } ?: return null
        return "${height}p"
    }

    /** "1.4 GB", "700MB", "1,2 GiB", or a plain byte count → bytes. */
    fun sizeBytes(size: String): Long? {
        val s = size.trim()
        s.toLongOrNull()?.let { return it.takeIf { n -> n > 0 } }
        val split = s.indexOfFirst(Char::isLetter).takeIf { it > 0 } ?: return null
        val number = s.substring(0, split).trim().replace(',', '.').toDoubleOrNull() ?: return null
        val multiplier = when (s.substring(split).trim().uppercase()) {
            "TB", "TIB" -> 1024.0 * 1024 * 1024 * 1024
            "GB", "GIB" -> 1024.0 * 1024 * 1024
            "MB", "MIB" -> 1024.0 * 1024
            "KB", "KIB" -> 1024.0
            else -> return null
        }
        return (number * multiplier).toLong()
    }

    /**
     * A plugin stream as a Stremio stream, so it gets the add-on treatment: request headers, subtitles, torrents kept
     * apart. The quality and seeders go in the description, where the add-on path reads them; the size becomes a line
     * of the title when the text doesn't say it.
     */
    fun toStremio(s: PluginStream): StremioStream {
        val quality = s.quality?.let(::qualityLabel)
        val bytes = s.size?.let(::sizeBytes)
        var title = s.title?.takeIf { it != s.name }
        if (bytes != null && s.size != null) {
            val shown = listOfNotNull(s.name, title).any { sizeBytes(it) != null || SIZE_IN_TEXT.containsMatchIn(it) }
            if (!shown) {
                val line = if (s.size.trim().toLongOrNull() != null) {
                    "%.2f GB".format(java.util.Locale.ROOT, bytes / (1024.0 * 1024 * 1024))
                } else {
                    s.size.trim()
                }
                title = if (title != null) "$title\n$line" else line
            }
        }
        val extra = listOfNotNull(quality, s.seeders?.let { "👤 $it" })
        return StremioStream(
            url = s.url,
            ytId = null,
            externalUrl = null,
            infoHash = s.infoHash,
            name = s.name,
            title = title,
            description = extra.joinToString(" ").ifEmpty { null },
            headers = s.headers,
            notWebReady = false,
            bingeGroup = null,
            filename = s.filename,
            videoSize = bytes,
            videoHash = null,
            subtitles = s.subtitles.map { StremioSubtitle(id = null, url = it.url, lang = it.lang) },
            fileIdx = s.fileIdx?.toInt(),
            sources = s.sources,
        )
    }

    /**
     * One provider's streams for the source picker, grouped under [providerName] like an add-on's. The explicit
     * `quality` wins over what the text says.
     */
    fun offer(providerName: String, streams: List<PluginStream>): StreamOffer {
        val offer = StremioStreams.offer(providerName, streams.map(::toStremio))
        val byUrl = streams.mapNotNull { s -> s.quality?.let(::qualityLabel)?.let { s.url to it } }.toMap()
        val byHash = streams.mapNotNull { s ->
            val hash = s.infoHash ?: return@mapNotNull null
            s.quality?.let(::qualityLabel)?.let { (hash to s.fileIdx?.toInt()) to it }
        }.toMap()
        fun ranked(list: List<MediaStream>) = list.withIndex()
            .sortedWith(compareBy({ -(StreamRanker.qualityHeight(it.value.quality) ?: 0) }, { it.index }))
            .map { it.value }
        return offer.copy(
            streams = ranked(offer.streams.map { it.copy(quality = byUrl[it.url] ?: it.quality, plugin = true) }),
            torrents = ranked(
                offer.torrents.map { t ->
                    val ref = t.torrent
                    t.copy(quality = ref?.let { byHash[it.infoHash to it.fileIdx] } ?: t.quality, plugin = true)
                },
            ),
        )
    }

    private val SIZE_IN_TEXT = Regex("""\d+(?:[.,]\d+)?\s*(?:[KMGT]i?B)\b""", RegexOption.IGNORE_CASE)

    private fun isHttp(url: String): Boolean {
        val lower = url.trim().lowercase()
        return lower.startsWith("https://") || lower.startsWith("http://")
    }

    private fun decode(text: String): String = runCatching { URLDecoder.decode(text, "UTF-8") }.getOrDefault(text)

    /** A string or number field; "[object …" strings are a provider bug and read as missing, as in Nuvio. */
    private fun JsonObject.text(key: String): String? {
        val value = this[key] as? JsonPrimitive ?: return null
        if (value is JsonNull) return null
        if (!value.isString) return value.content.takeIf { it != "true" && it != "false" }
        return value.content.trim().takeIf { it.isNotEmpty() && "[object" !in it }
    }

    private fun stringMap(element: JsonElement?): Map<String, String> {
        val obj = element as? JsonObject ?: return emptyMap()
        val out = sortedMapOf<String, String>()
        for ((key, raw) in obj) {
            val value = (raw as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content ?: continue
            val name = key.trim()
            if (name.isEmpty() || name.equals("range", ignoreCase = true) || value.isBlank()) continue
            if ('\r' in value || '\n' in value) continue
            out[name] = value
        }
        return out
    }
}
