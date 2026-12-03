package mihon.feature.media.stremio

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull

/** Thrown for a manifest that isn't one: not JSON, or without `id`, `name` or any resource. */
class StremioManifestException(message: String) : Exception(message)

/**
 * A resource an add-on serves (`catalog`, `meta`, `stream`, `subtitles`, ...). The object form narrows [types] and
 * [idPrefixes] for this resource only; null means "the manifest's".
 */
data class StremioResource(
    val name: String,
    val types: List<String>? = null,
    val idPrefixes: List<String>? = null,
)

/** One `extra` a catalog takes: `search`, `genre`, `skip`, ... */
data class StremioExtra(
    val name: String,
    val isRequired: Boolean = false,
    val options: List<String> = emptyList(),
)

data class StremioCatalog(
    val type: String,
    val id: String,
    val name: String,
    val extra: List<StremioExtra> = emptyList(),
) {
    /** Stable across refreshes: the Discover row id and the "Show on Discover" key. */
    val key: String get() = "$type/$id"

    fun supports(extraName: String): Boolean = extra.any { it.name == extraName }

    /** Extras that must be given; a catalog with one (other than [except]) can't be a plain Discover row. */
    fun required(except: Set<String> = emptySet()): List<StremioExtra> =
        extra.filter { it.isRequired && it.name !in except }

    val genres: List<String> get() = extra.firstOrNull { it.name == "genre" }?.options.orEmpty()

    /** A search catalog: has a `search` extra and nothing else required. */
    val searchable: Boolean get() = supports("search") && required(setOf("search")).isEmpty()
}

/** The parts of `manifest.json` the app uses. [raw] keeps the original JSON text for storage and backups. */
data class StremioManifest(
    val id: String,
    val name: String,
    val version: String,
    val description: String?,
    val logo: String?,
    val background: String?,
    val types: List<String>,
    val idPrefixes: List<String>?,
    val resources: List<StremioResource>,
    val catalogs: List<StremioCatalog>,
    val configurable: Boolean,
    val configurationRequired: Boolean,
    val raw: String,
) {
    val resourceNames: List<String> get() = resources.map { it.name }

    fun has(resource: String): Boolean = resources.any { it.name == resource }

    /**
     * Whether this add-on answers [resource] for an item of [type] with [id]: it lists the resource, the type (the
     * resource's own types, else the manifest's), and, when id prefixes are given, [id] starts with one of them.
     * `catalog` requests aren't matched by id.
     */
    fun answers(resource: String, type: String, id: String?): Boolean {
        val entry = resources.firstOrNull { it.name == resource } ?: return false
        val types = entry.types ?: this.types
        if (types.isNotEmpty() && type !in types) return false
        if (id == null) return true
        val prefixes = entry.idPrefixes ?: idPrefixes ?: return true
        return prefixes.isEmpty() || prefixes.any { id.startsWith(it) }
    }

    companion object {
        private val json = Json { ignoreUnknownKeys = true }

        fun parse(text: String): StremioManifest {
            val root = try {
                json.parseToJsonElement(text) as? JsonObject
            } catch (_: IllegalArgumentException) {
                null
            } ?: throw StremioManifestException("Not a Stremio manifest")
            val id = root.text("id") ?: throw StremioManifestException("The manifest has no id")
            val name = root.text("name") ?: throw StremioManifestException("The manifest has no name")
            val resources = (root["resources"] as? JsonArray).orEmpty().mapNotNull(::resource)
            if (resources.isEmpty()) throw StremioManifestException("The manifest lists no resources")
            val hints = root["behaviorHints"] as? JsonObject
            return StremioManifest(
                id = id,
                name = name,
                version = root.text("version") ?: "0.0.0",
                description = root.text("description"),
                logo = root.text("logo"),
                background = root.text("background"),
                types = root.strings("types").orEmpty(),
                idPrefixes = root.strings("idPrefixes"),
                resources = resources,
                catalogs = (root["catalogs"] as? JsonArray).orEmpty().mapNotNull(::catalog),
                configurable = hints?.bool("configurable") == true,
                configurationRequired = hints?.bool("configurationRequired") == true,
                raw = text,
            )
        }

        private fun resource(element: JsonElement): StremioResource? = when (element) {
            is JsonPrimitive -> element.contentOrNull?.takeIf(String::isNotBlank)?.let { StremioResource(it) }
            is JsonObject -> element.text("name")?.let {
                StremioResource(it, element.strings("types"), element.strings("idPrefixes"))
            }
            else -> null
        }

        private fun catalog(element: JsonElement): StremioCatalog? {
            val obj = element as? JsonObject ?: return null
            val type = obj.text("type") ?: return null
            val id = obj.text("id") ?: return null
            val declared = (obj["extra"] as? JsonArray).orEmpty().mapNotNull { item ->
                val extra = item as? JsonObject ?: return@mapNotNull null
                StremioExtra(
                    name = extra.text("name") ?: return@mapNotNull null,
                    isRequired = extra.bool("isRequired") == true,
                    options = extra.strings("options").orEmpty(),
                )
            }
            // The older form: extraSupported / extraRequired name lists, and genres beside them.
            val required = obj.strings("extraRequired").orEmpty().toSet()
            val legacy = obj.strings("extraSupported").orEmpty()
                .filter { name -> declared.none { it.name == name } }
                .map { StremioExtra(it, it in required) }
            val genres = obj.strings("genres").orEmpty()
            val extras = (declared + legacy).map { extra ->
                when {
                    extra.name in required && !extra.isRequired -> extra.copy(isRequired = true)
                    extra.name == "genre" && extra.options.isEmpty() && genres.isNotEmpty() ->
                        extra.copy(options = genres)
                    else -> extra
                }
            }
            return StremioCatalog(type, id, obj.text("name") ?: id, extras)
        }

        private fun JsonObject.text(key: String): String? =
            (this[key] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.contentOrNull?.takeIf(String::isNotBlank)

        private fun JsonObject.bool(key: String): Boolean? = (this[key] as? JsonPrimitive)?.booleanOrNull

        private fun JsonObject.strings(key: String): List<String>? = when (val value = this[key]) {
            is JsonArray -> value.mapNotNull { item ->
                (item as? JsonPrimitive)?.let { it.contentOrNull ?: it.intOrNull?.toString() }
            }
            is JsonPrimitive -> value.contentOrNull?.let(::listOf)
            else -> null
        }
    }
}
