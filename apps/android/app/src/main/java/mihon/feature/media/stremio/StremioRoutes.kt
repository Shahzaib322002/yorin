package mihon.feature.media.stremio

import mihon.feature.media.core.VideoFileHints
import java.net.URI
import java.net.URLEncoder

/** Thrown when pasted text can't be an add-on URL. */
class StremioUrlException(message: String) : Exception(message)

/** Add-on URLs and request paths: `<base>/<resource>/<type>/<id>[/<extra>].json`. */
object StremioRoutes {

    private const val MANIFEST = "/manifest.json"

    /**
     * The manifest URL for what the user pasted: `stremio://` becomes `https://`, a missing scheme gets `https://`,
     * and `/manifest.json` is added when it isn't there. Throws [StremioUrlException].
     */
    fun manifestUrl(input: String): String {
        var text = input.trim()
        if (text.isEmpty()) throw StremioUrlException("Paste an add-on URL")
        text = when {
            text.startsWith("stremio://", ignoreCase = true) -> "https://" + text.substring("stremio://".length)
            text.startsWith("http://", ignoreCase = true) || text.startsWith("https://", ignoreCase = true) -> text
            "://" in text -> throw StremioUrlException("Not an add-on URL")
            else -> "https://$text"
        }
        val uri = try {
            URI(text)
        } catch (_: Exception) {
            throw StremioUrlException("Not an add-on URL")
        }
        if (uri.host.isNullOrBlank()) throw StremioUrlException("Not an add-on URL")
        val withoutQuery = text.substringBefore('#').substringBefore('?').trimEnd('/')
        val query = text.substringBefore('#').substringAfter('?', "").let { if (it.isEmpty()) "" else "?$it" }
        val path = if (withoutQuery.endsWith(MANIFEST, ignoreCase = true)) withoutQuery else withoutQuery + MANIFEST
        return path + query
    }

    /** The base every resource hangs off: the manifest URL without `/manifest.json` (and without its query). */
    fun baseUrl(manifestUrl: String): String =
        manifestUrl.substringBefore('?').removeSuffix(MANIFEST).trimEnd('/')

    /** `<base>/configure`, the add-on's own settings page. */
    fun configureUrl(manifestUrl: String): String = baseUrl(manifestUrl) + "/configure"

    /**
     * A resource request. [id] and every extra value are URL-encoded (`:` stays, as Stremio ids use it); extras go
     * in one path segment as `name=value&name=value`.
     */
    fun resource(
        manifestUrl: String,
        resource: String,
        type: String,
        id: String,
        extra: List<Pair<String, String>> = emptyList(),
    ): String {
        val base = baseUrl(manifestUrl)
        val extraSegment = extra.filter { it.second.isNotEmpty() }
            .joinToString("&") { (name, value) -> encode(name) + "=" + encode(value) }
        val tail = if (extraSegment.isEmpty()) "" else "/$extraSegment"
        return "$base/$resource/${encode(type)}/${encode(id)}$tail.json"
    }

    fun catalog(manifestUrl: String, catalog: StremioCatalog, extra: List<Pair<String, String>> = emptyList()) =
        resource(manifestUrl, "catalog", catalog.type, catalog.id, extra)

    fun meta(manifestUrl: String, type: String, id: String) = resource(manifestUrl, "meta", type, id)

    fun stream(manifestUrl: String, type: String, videoId: String) = resource(manifestUrl, "stream", type, videoId)

    /** Subtitles for a video, with the file hints add-ons use to match a release when they're known. */
    fun subtitles(manifestUrl: String, type: String, videoId: String, hints: VideoFileHints? = null) =
        resource(
            manifestUrl,
            "subtitles",
            type,
            videoId,
            listOfNotNull(
                hints?.videoHash?.let { "videoHash" to it },
                hints?.videoSize?.let { "videoSize" to it.toString() },
                hints?.filename?.let { "filename" to it },
            ),
        )

    /** Like `encodeURIComponent`, keeping `:` readable. */
    fun encode(value: String): String = URLEncoder.encode(value, Charsets.UTF_8)
        .replace("+", "%20")
        .replace("%3A", ":")
        .replace("%7E", "~")
}
