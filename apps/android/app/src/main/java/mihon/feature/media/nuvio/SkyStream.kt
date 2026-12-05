package mihon.feature.media.nuvio

import kotlinx.coroutines.CancellationException
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import mihon.feature.media.nuvio.NuvioManifest.Companion.strings
import mihon.feature.media.nuvio.NuvioManifest.Companion.text
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.util.Locale
import java.util.zip.ZipInputStream

/** A repository read from a link: its URL, the manifest text Yorin stores (the Yorin form for SkyStream), parsed. */
data class PluginRepository(val url: String, val text: String, val manifest: NuvioManifest)

/** The title a SkyStream provider searches for: the run global `YORIN_TITLE`. */
data class NuvioTitleHint(
    val title: String,
    val originalTitle: String? = null,
    val year: Int? = null,
    val tmdbId: String? = null,
    val imdbId: String? = null,
) {
    fun toJson(): JsonObject = buildJsonObject {
        put("title", title)
        originalTitle?.let { put("originalTitle", it) }
        year?.let { put("year", it) }
        tmdbId?.let { put("tmdbId", it) }
        imdbId?.let { put("imdbId", it) }
    }
}

/**
 * SkyStream-format plugins (docs/CLOUDSTREAM_SKYSTREAM.md): repositories (`repo.json` with plugin lists of `.sky`
 * files) read into the Yorin form, a Nuvio manifest whose providers are `.sky` files, so storage, switches and runs
 * are the Nuvio path. A `.sky` is a ZIP with `plugin.js`, which runs behind the adapter (`assets/nuvio/skystream.js`,
 * the desktop's file) as a Nuvio provider. CloudStream repositories share the `repo.json` shape and are refused.
 */
object SkyStream {
    const val FORMAT = "skystream"
    const val MAX_SKY_BYTES = 4 * 1024 * 1024
    const val MAX_LISTS = 10

    /** What a repository link points at, once read. */
    sealed interface Source {
        data object Nuvio : Source

        /** A `repo.json` (SkyStream or CloudStream) with its plugin list URLs, resolved. */
        data class Repository(val name: String?, val description: String?, val lists: List<String>) : Source

        /** A plugin list (`plugins.json`) on its own. */
        data class PluginList(val entries: List<JsonElement>) : Source
    }

    fun isCloudStreamLink(link: String) = link.trim().lowercase(Locale.ROOT).startsWith("cloudstreamrepo:")

    private fun isHttp(url: String) = url.toHttpUrlOrNull() != null

    private fun pathEndsWith(url: String, suffix: String) =
        url.substringBefore('?').substringBefore('#').lowercase(Locale.ROOT).endsWith(suffix)

    private fun isCloudStreamEntry(e: JsonObject) = "internalName" in e || "apiVersion" in e ||
        e.text("url")?.let { pathEndsWith(it, ".cs3") } == true

    private fun looksLikePluginEntry(e: JsonElement): Boolean {
        val o = e as? JsonObject ?: return false
        return "packageName" in o || isCloudStreamEntry(o) || o.text("url")?.let { pathEndsWith(it, ".sky") } == true
    }

    /** What the repository URL answered: a repository, a plugin list, or (anything else) a Nuvio manifest. */
    fun classify(url: String, body: String): Source {
        val root = try {
            Json.parseToJsonElement(body)
        } catch (_: Exception) {
            return Source.Nuvio
        }
        return when (root) {
            is JsonObject -> {
                val lists = root["pluginLists"] as? JsonArray ?: return Source.Nuvio
                val base = url.toHttpUrlOrNull()
                val resolved = lists
                    .mapNotNull { (it as? JsonPrimitive)?.takeIf(JsonPrimitive::isString)?.content?.trim() }
                    .mapNotNull { if (base != null) base.resolve(it)?.toString() else it.toHttpUrlOrNull()?.toString() }
                    .take(MAX_LISTS)
                Source.Repository(root.text("name"), root.text("description"), resolved)
            }
            is JsonArray -> if (root.any(::looksLikePluginEntry)) Source.PluginList(root) else Source.Nuvio
            else -> Source.Nuvio
        }
    }

    /** `movie` / `tv` from SkyStream categories; null when they name neither (anime, live TV…). */
    fun typesOf(categories: List<String>): List<String>? {
        if (categories.isEmpty()) return listOf("movie", "tv")
        var movie = false
        var tv = false
        for (c in categories) {
            when (c.filterNot { it == ' ' || it == '-' || it == '_' }.lowercase(Locale.ROOT)) {
                "movie", "movies", "film" -> movie = true
                "tvseries", "tv", "series", "tvshow", "tvshows", "show", "asiandrama", "drama", "kdrama", "cartoon",
                "documentary",
                -> tv = true
            }
        }
        return listOfNotNull("movie".takeIf { movie }, "tv".takeIf { tv }).ifEmpty { null }
    }

    fun safeId(raw: String) = raw.filter { (it.isLetterOrDigit() && it.code < 128) || it in "-_." }.take(100)

    /** The Yorin form of a SkyStream repository: the manifest text Yorin stores. [entries] are the lists' entries. */
    fun yorinForm(repoUrl: String, name: String?, description: String?, entries: List<JsonElement>): String {
        val scrapers = mutableListOf<JsonObject>()
        val ids = mutableSetOf<String>()
        var cloudStream = 0
        var otherMedia = 0
        for (element in entries) {
            val e = element as? JsonObject ?: continue
            if (isCloudStreamEntry(e)) {
                cloudStream++
                continue
            }
            val pkg = e.text("packageName") ?: continue
            val url = e.text("url")?.takeIf(::isHttp) ?: continue
            val types = typesOf(e.strings("categories"))
            if (types == null) {
                otherMedia++
                continue
            }
            val base = JsonObject(e - "url")
            fun add(id: String, scraperName: String, injected: JsonObject) {
                if (id.isEmpty() || !ids.add(id)) return
                scrapers += buildJsonObject {
                    put("id", id)
                    put("name", scraperName)
                    put("supportedTypes", JsonArray(types.map(::JsonPrimitive)))
                    put("filename", url)
                    put("contentLanguage", JsonArray(e.strings("languages").map(::JsonPrimitive)))
                    put("skystream", injected)
                    e.text("description")?.let { put("description", it) }
                    e.text("version")?.let { put("version", it) }
                    e.strings("authors").ifEmpty { null }?.let { put("author", it.joinToString(", ")) }
                    e.text("iconUrl")?.takeIf(::isHttp)?.let { put("logo", it) }
                }
            }
            val subs = (e["providers"] as? JsonArray).orEmpty()
                .mapNotNull { (it as? JsonObject)?.takeIf { p -> p.text("id") != null } }
            if (subs.isEmpty()) {
                add(safeId(pkg), e.text("name") ?: pkg, base)
                continue
            }
            for (sub in subs) {
                val subId = sub.text("id")!!
                val subBase = sub.text("baseUrl")
                val injected = if (subBase != null) {
                    JsonObject(base + ("baseUrl" to JsonPrimitive(subBase)))
                } else {
                    JsonObject(base + ("providerId" to JsonPrimitive(subId)))
                }
                add(safeId("$pkg.${safeId(subId)}"), sub.text("name") ?: subId, injected)
            }
        }
        if (scrapers.isEmpty()) {
            throw when {
                cloudStream > 0 -> NuvioRepositoryRefused(NuvioRepositoryRefused.Reason.CLOUDSTREAM)
                otherMedia > 0 -> NuvioRepositoryRefused(NuvioRepositoryRefused.Reason.NO_MEDIA_PLUGINS)
                else -> NuvioManifestException(NO_PLUGINS)
            }
        }
        return buildJsonObject {
            put("name", name ?: repoUrl.toHttpUrlOrNull()?.host ?: "SkyStream repository")
            description?.let { put("description", it) }
            put("format", FORMAT)
            put("scrapers", JsonArray(scrapers))
        }.toString()
    }

    /**
     * The repository behind [link], Nuvio or SkyStream, downloaded with [fetch] (which throws when a file can't be
     * downloaded). Throws [NuvioRepositoryRefused] for a CloudStream repository, [NuvioManifestException] or what
     * [fetch] throws.
     */
    suspend fun loadRepository(link: String, fetch: suspend (String) -> String): PluginRepository {
        if (isCloudStreamLink(link)) throw NuvioRepositoryRefused(NuvioRepositoryRefused.Reason.CLOUDSTREAM)
        val url = NuvioManifest.manifestUrl(link)
        return readRepository(url, fetch(url), fetch)
    }

    /** [loadRepository] for a URL already fetched (Update). */
    suspend fun readRepository(url: String, body: String, fetch: suspend (String) -> String): PluginRepository {
        val (name, description, entries) = when (val source = classify(url, body)) {
            Source.Nuvio -> return PluginRepository(url, body, NuvioManifest.parse(body))
            is Source.PluginList -> Triple(null, null, source.entries)
            is Source.Repository -> {
                val entries = mutableListOf<JsonElement>()
                var firstError: Exception? = null
                var any = false
                for (list in source.lists) {
                    try {
                        val items = Json.parseToJsonElement(fetch(list)) as? JsonArray
                            ?: throw IOException("$list is not a plugin list")
                        any = true
                        entries.addAll(items)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: SerializationException) {
                        if (firstError == null) firstError = IOException("$list is not a plugin list")
                    } catch (e: Exception) {
                        if (firstError == null) firstError = e
                    }
                }
                if (!any) throw firstError ?: NuvioManifestException(NO_PLUGINS)
                Triple(source.name, source.description, entries)
            }
        }
        val text = yorinForm(url, name, description, entries)
        return PluginRepository(url, text, NuvioManifest.parse(text))
    }

    /** `plugin.js` from a `.sky` file (a ZIP), as UTF-8 text. Throws [IOException] with what's wrong. */
    fun pluginJs(sky: ByteArray): String {
        val zip = sky.size >= 4 && sky[0] == 'P'.code.toByte() && sky[1] == 'K'.code.toByte() &&
            ((sky[2].toInt() == 3 && sky[3].toInt() == 4) || (sky[2].toInt() == 5 && sky[3].toInt() == 6))
        if (!zip) throw IOException("The .sky file is not a ZIP archive")
        val bytes = try {
            ZipInputStream(ByteArrayInputStream(sky)).use { input ->
                generateSequence { input.nextEntry }.firstOrNull { it.name == "plugin.js" }
                    ?: throw IOException("The .sky file has no plugin.js")
                val out = ByteArrayOutputStream()
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    out.write(buffer, 0, n)
                    if (out.size() > MAX_SKY_BYTES) throw IOException("plugin.js is larger than 4 MB")
                }
                out.toByteArray()
            }
        } catch (e: java.util.zip.ZipException) {
            throw IOException("The .sky file could not be read: ${e.message}")
        }
        return try {
            Charsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(bytes))
                .toString()
        } catch (_: CharacterCodingException) {
            throw IOException("plugin.js is not UTF-8 text")
        }
    }

    /**
     * The provider code a SkyStream plugin runs as (docs/CLOUDSTREAM_SKYSTREAM.md, "Running"): the [adapter], the
     * plugin in a function that has its `manifest`, and the Nuvio export.
     */
    fun compose(manifest: JsonObject, pluginJs: String, adapter: String): String = buildString {
        append(adapter)
        append("\n;(function (manifest) {\n")
        append(pluginJs)
        append(
            "\n;module.exports = __yorinSky.provider(manifest, function () { return { search: typeof search === " +
                "'function' ? search : undefined, load: typeof load === 'function' ? load : undefined, loadStreams: " +
                "typeof loadStreams === 'function' ? loadStreams : undefined }; });\n",
        )
        append("})(")
        append(manifest.toString())
        append(");\n")
    }

    private const val NO_PLUGINS = "That is not a plugin repository manifest: the repository lists no plugins"
}
