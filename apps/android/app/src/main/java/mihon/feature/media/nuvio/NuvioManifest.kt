package mihon.feature.media.nuvio

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** `movie` or `tv`, as providers take it. */
enum class NuvioMediaType(val value: String) {
    MOVIE("movie"),
    TV("tv"),
    ;

    companion object {
        /** `movie`, `tv` (also `series`, `show`). */
        fun parse(text: String): NuvioMediaType? = when (text.trim().lowercase()) {
            "movie", "movies", "film" -> MOVIE
            "tv", "series", "show", "shows" -> TV
            else -> null
        }
    }
}

/** One provider (`scrapers[]`) of a repository manifest (docs/NUVIO_PLUGINS.md, "Repositories"). */
data class NuvioProviderEntry(
    val id: String,
    val name: String,
    val description: String?,
    val version: String?,
    val author: String?,
    /** Empty in the manifest means both. */
    val supportedTypes: List<NuvioMediaType>,
    /** `supportedTypes` says `series`: episodes are asked for as `"series"` instead of `"tv"`. */
    val wantsSeries: Boolean,
    val filename: String,
    /** `false` keeps the provider off: the user can't turn it on. */
    val enabled: Boolean,
    val hasSettings: Boolean,
    val logo: String?,
    val contentLanguage: List<String>,
    val supportedPlatforms: List<String>,
    val disabledPlatforms: List<String>,
    /** A SkyStream plugin ([filename] is its `.sky` file): the `manifest` it gets. Null for Nuvio providers. */
    val skystream: JsonObject? = null,
) {
    fun supports(type: NuvioMediaType) = supportedTypes.isEmpty() || type in supportedTypes

    /** The repository marks it as not working on [platform], directly or by listing only other platforms. */
    fun disabledOn(platform: String): Boolean = disabledPlatforms.any { it.equals(platform, ignoreCase = true) } ||
        (supportedPlatforms.isNotEmpty() && supportedPlatforms.none { it.equals(platform, ignoreCase = true) })
}

open class NuvioManifestException(message: String) : Exception(message)

/** A repository Yorin recognises but can't add (docs/CLOUDSTREAM_SKYSTREAM.md, "Adding a repository"). */
class NuvioRepositoryRefused(val reason: Reason) : NuvioManifestException(reason.message) {
    enum class Reason(val message: String) {
        CLOUDSTREAM(
            "This is a CloudStream repository. CloudStream extensions are Android code made for the CloudStream " +
                "app, and Yorin can't run them. Yorin runs Nuvio and SkyStream plugins.",
        ),
        NO_MEDIA_PLUGINS("This repository has no plugins for movies or TV shows"),
    }
}

data class NuvioManifest(
    val name: String,
    val version: String?,
    val description: String?,
    val author: String?,
    val providers: List<NuvioProviderEntry>,
    /** `skystream` for the Yorin form of a SkyStream repository; null for Nuvio. */
    val format: String? = null,
) {
    val isSkyStream: Boolean get() = format == SkyStream.FORMAT

    companion object {
        const val MAX_MANIFEST_BYTES = 1024L * 1024
        const val MAX_PROVIDER_BYTES = 4L * 1024 * 1024

        /** What `supportedPlatforms` / `disabledPlatforms` call this app. */
        const val PLATFORM = "android"

        private val SAFE_ID = Regex("[A-Za-z0-9._-]{1,100}")

        /** Providers without a usable id are left out; a repeated id keeps the first. */
        fun parse(body: String): NuvioManifest {
            val root = try {
                Json.parseToJsonElement(body)
            } catch (e: Exception) {
                throw NuvioManifestException("That is not a plugin repository manifest: ${e.message}")
            }
            // A bare array of providers is an old template's form.
            val list = when (root) {
                is JsonArray -> root
                is JsonObject -> root["scrapers"] as? JsonArray
                    ?: throw NuvioManifestException("That is not a plugin repository manifest: no \"scrapers\" list")
                else -> throw NuvioManifestException("That is not a plugin repository manifest: not a JSON object")
            }
            val providers = mutableListOf<NuvioProviderEntry>()
            for (item in list) {
                val p = item as? JsonObject ?: continue
                val id = p.text("id")?.takeIf(SAFE_ID::matches) ?: continue
                if (providers.any { it.id == id }) continue
                val types = p.strings("supportedTypes")
                providers += NuvioProviderEntry(
                    id = id,
                    name = p.text("name") ?: id,
                    description = p.text("description"),
                    version = p.text("version"),
                    author = p.text("author"),
                    supportedTypes = types.mapNotNull(NuvioMediaType::parse).distinct(),
                    wantsSeries = types.any { it.equals("series", ignoreCase = true) },
                    filename = p.text("filename") ?: "$id.js",
                    enabled = (p["enabled"] as? JsonPrimitive)?.booleanOrNull ?: true,
                    hasSettings = (p["hasSettings"] as? JsonPrimitive)?.booleanOrNull ?: false,
                    logo = p.text("logo")?.takeIf { it.startsWith("https://") || it.startsWith("http://") },
                    contentLanguage = p.strings("contentLanguage"),
                    supportedPlatforms = p.strings("supportedPlatforms"),
                    disabledPlatforms = p.strings("disabledPlatforms"),
                    skystream = p["skystream"] as? JsonObject,
                )
            }
            val obj = root as? JsonObject
            return NuvioManifest(
                name = obj?.text("name") ?: "Plugin repository",
                version = obj?.text("version"),
                description = obj?.text("description"),
                author = obj?.text("author"),
                providers = providers,
                format = obj?.text("format"),
            )
        }

        /**
         * The manifest URL for what the user pasted, as Nuvio reads it: `https://` added when no scheme is given, the
         * fragment dropped, `/manifest.json` appended unless the link names a `.json` file (the query is kept). GitHub
         * `blob` links become their raw file.
         */
        fun manifestUrl(link: String): String {
            val trimmed = link.trim()
            val withScheme = if ("://" in trimmed) trimmed else "https://$trimmed"
            val scheme = withScheme.substringBefore("://").lowercase()
            if (scheme != "http" && scheme != "https") {
                throw NuvioManifestException("Plugin repositories must be http or https links")
            }
            var url = withScheme.toHttpUrlOrNull() ?: throw NuvioManifestException("That doesn't look like a link")
            if (url.host == "github.com") {
                val parts = url.pathSegments
                if (parts.size >= 5 && parts[2] == "blob") {
                    val path = (parts.take(2) + parts.drop(3)).joinToString("/")
                    url = "https://raw.githubusercontent.com/$path".toHttpUrlOrNull()
                        ?: throw NuvioManifestException("That doesn't look like a link")
                }
            }
            val builder = url.newBuilder().fragment(null)
            val path = url.encodedPath
            if (!path.lowercase().endsWith(".json")) builder.encodedPath("${path.trimEnd('/')}/manifest.json")
            return builder.build().toString()
        }

        /**
         * A provider file's URL: an absolute http(s) [filename] stays; otherwise it goes under the manifest's folder
         * (the URL without its query and without `/manifest.json`), leading slashes dropped. `..` and other schemes
         * are refused.
         */
        fun providerUrl(manifestUrl: String, filename: String): String? {
            val name = filename.trim()
            val lower = name.lowercase()
            val joined = if (lower.startsWith("https://") || lower.startsWith("http://")) {
                name
            } else {
                if ("://" in name || name.split('/').any { it == ".." }) return null
                val base = manifestUrl.substringBefore('?')
                val folder = if (base.endsWith("/manifest.json")) {
                    base.removeSuffix("/manifest.json")
                } else {
                    base.substringBeforeLast('/', base)
                }
                "$folder/${name.trimStart('/')}"
            }
            return joined.toHttpUrlOrNull()?.toString()
        }

        internal fun JsonObject.text(key: String): String? {
            val value = this[key] as? JsonPrimitive ?: return null
            if (value is kotlinx.serialization.json.JsonNull) return null
            return if (value.isString) value.content.trim().takeIf(String::isNotEmpty) else value.numberText()
        }

        internal fun JsonObject.strings(key: String): List<String> = when (val value: JsonElement? = this[key]) {
            is JsonArray -> value.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content?.trim() }
                .filter(String::isNotEmpty)
            is JsonPrimitive -> listOfNotNull(value.content.trim().takeIf { value.isString && it.isNotEmpty() })
            else -> emptyList()
        }

        /** A JSON number's text; booleans aren't text. */
        internal fun JsonPrimitive.numberText(): String? =
            content.takeIf { !isString && it != "true" && it != "false" && it != "null" }
    }
}
