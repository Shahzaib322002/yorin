package mihon.feature.media.runtime

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.longOrNull
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.SkipSegment
import mihon.feature.media.core.SkipType
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.SubtitleRef
import kotlin.math.roundToLong

/** The media prelude's API level (docs/MEDIA-HOST.md in the extension repo). */
const val MEDIA_API_LEVEL = 1

internal val mediaJson = Json {
    ignoreUnknownKeys = true
    explicitNulls = false
    encodeDefaults = true
}

/** `options` of the calls that take one: `{category?: "sub" | "dub"}`; [extra] carries anything later levels add. */
data class MediaOptions(
    val category: String? = null,
    val extra: Map<String, JsonElement> = emptyMap(),
) {
    fun toJson(): JsonObject = buildJsonObject {
        extra.forEach { (key, value) -> put(key, value) }
        category?.let { put("category", JsonPrimitive(it)) }
    }
}

/** `getInfo()`: `{name, lang, baseUrl, logo, type, version}`. */
data class MediaSourceInfo(
    val name: String,
    val lang: String,
    val baseUrl: String?,
    val logo: String?,
    val type: List<String>,
    val version: String?,
    val raw: JsonObject,
) {
    companion object {
        fun from(json: JsonElement?): MediaSourceInfo {
            val obj = json as? JsonObject ?: JsonObject(emptyMap())
            val type = when (val value = obj["type"]) {
                is JsonArray -> value.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }
                is JsonPrimitive -> listOfNotNull(value.contentOrNull)
                else -> emptyList()
            }
            return MediaSourceInfo(
                name = obj.string("name").orEmpty(),
                lang = obj.string("lang").orEmpty(),
                baseUrl = obj.string("baseUrl"),
                logo = obj.string("logo"),
                type = type,
                version = obj.string("version"),
                raw = obj,
            )
        }
    }
}

/** A catalogue entry. Unknown fields stay in [raw]. */
data class MediaItem(
    val id: String,
    val title: String,
    val url: String,
    val cover: String?,
    val englishTitle: String?,
    val type: String?,
    val year: Int?,
    val genres: List<String>,
    val subCount: Int?,
    val dubCount: Int?,
    val raw: JsonObject,
) {
    companion object {
        fun from(json: JsonElement): MediaItem {
            val obj = json as? JsonObject ?: JsonObject(emptyMap())
            val url = obj.string("url").orEmpty()
            return MediaItem(
                id = obj.string("id") ?: url,
                title = obj.string("title").orEmpty(),
                url = url,
                cover = obj.string("cover"),
                englishTitle = obj.string("englishTitle"),
                type = obj.string("type"),
                year = obj.long("year")?.toInt(),
                genres = obj.strings("genres"),
                subCount = obj.long("subCount")?.toInt(),
                dubCount = obj.long("dubCount")?.toInt(),
                raw = obj,
            )
        }

        fun list(json: JsonElement?): List<MediaItem> = (json as? JsonArray).orEmpty().map(::from)
    }
}

/** A `getHome` row; one with an [id] pages through `getHomePage`. */
data class MediaHomeRow(val title: String, val id: String?, val items: List<MediaItem>) {
    companion object {
        fun list(json: JsonElement?): List<MediaHomeRow> = (json as? JsonArray).orEmpty().mapNotNull {
            val obj = it as? JsonObject ?: return@mapNotNull null
            MediaHomeRow(obj.string("title").orEmpty(), obj.string("id"), MediaItem.list(obj["items"]))
        }
    }
}

/** `{id, number, title, url, thumbnail?}`. */
data class MediaEpisode(
    val id: String,
    val number: Double,
    val title: String?,
    val url: String,
    val thumbnail: String?,
    val raw: JsonObject,
) {
    companion object {
        fun from(json: JsonElement): MediaEpisode {
            val obj = json as? JsonObject ?: JsonObject(emptyMap())
            val url = obj.string("url").orEmpty()
            return MediaEpisode(
                id = obj.string("id") ?: url,
                number = (obj["number"] as? JsonPrimitive)?.doubleOrNull ?: 0.0,
                title = obj.string("title"),
                url = url,
                thumbnail = obj.string("thumbnail"),
                raw = obj,
            )
        }

        fun list(json: JsonElement?): List<MediaEpisode> = (json as? JsonArray).orEmpty().map(::from)
    }
}

/** `getDetail`: a [MediaItem] plus details, episodes and external ids. */
data class MediaDetail(
    val item: MediaItem,
    val description: String?,
    val status: String?,
    val genres: List<String>,
    val studios: List<String>,
    val episodes: List<MediaEpisode>,
    val malId: Long?,
    val anilistId: Long?,
    val tmdbId: Long?,
    val tmdbIsTv: Boolean?,
    val raw: JsonObject,
) {
    companion object {
        fun from(json: JsonElement?): MediaDetail {
            val obj = json as? JsonObject ?: JsonObject(emptyMap())
            return MediaDetail(
                item = MediaItem.from(obj),
                description = obj.string("description"),
                status = obj.string("status"),
                genres = obj.strings("genres"),
                studios = obj.strings("studios"),
                episodes = MediaEpisode.list(obj["episodes"]),
                malId = obj.long("malId"),
                anilistId = obj.long("anilistId"),
                tmdbId = obj.long("tmdbId"),
                tmdbIsTv = (obj["tmdbIsTv"] as? JsonPrimitive)?.booleanOrNull,
                raw = obj,
            )
        }
    }
}

/** `{key, label, type: text|secret|bool|enum, default, options?}`. */
data class MediaSettingDef(
    val key: String,
    val label: String,
    val type: String,
    val default: JsonElement,
    val options: List<Pair<String, String>>,
) {
    val isSecret: Boolean get() = type == "secret"

    companion object {
        fun list(json: JsonElement?): List<MediaSettingDef> = (json as? JsonArray).orEmpty().mapNotNull {
            val obj = it as? JsonObject ?: return@mapNotNull null
            val key = obj.string("key") ?: return@mapNotNull null
            MediaSettingDef(
                key = key,
                label = obj.string("label") ?: key,
                type = obj.string("type") ?: "text",
                default = obj["default"] ?: JsonNull,
                options = (obj["options"] as? JsonArray).orEmpty().mapNotNull { option ->
                    val o = option as? JsonObject ?: return@mapNotNull null
                    val value = o.string("value") ?: return@mapNotNull null
                    value to (o.string("label") ?: value)
                },
            )
        }
    }
}

/** What `__mediaRuntime.describe()` returns once the script has loaded. */
data class MediaDescription(
    val mediaApi: Int,
    /** `sdk` or `zangetsu`. */
    val format: String,
    val info: MediaSourceInfo,
    val settings: List<MediaSettingDef>,
    val methods: List<String>,
) {
    companion object {
        fun from(json: JsonElement): MediaDescription {
            val obj = json as? JsonObject ?: throw MediaLoadException("describe() returned no object")
            return MediaDescription(
                mediaApi = obj.long("mediaApi")?.toInt() ?: 0,
                format = obj.string("format").orEmpty(),
                info = MediaSourceInfo.from(obj["info"]),
                settings = MediaSettingDef.list(obj["settings"]),
                methods = obj.strings("methods"),
            )
        }
    }
}

/** The prelude's normalised `getVideoSources` entries as MediaCore streams. */
internal fun mediaStreams(json: JsonElement?): List<MediaStream> = (json as? JsonArray).orEmpty().mapNotNull {
    val obj = it as? JsonObject ?: return@mapNotNull null
    val url = obj.string("url")?.takeIf(String::isNotEmpty) ?: return@mapNotNull null
    MediaStream(
        url = url,
        quality = obj.string("quality"),
        label = obj.string("label"),
        container = StreamContainer.entries.firstOrNull { c -> c.raw == obj.string("container") }
            ?: StreamContainer.sniff(url),
        headers = (obj["headers"] as? JsonObject).orEmpty().mapNotNull { (key, value) ->
            (value as? JsonPrimitive)?.contentOrNull?.let { key to it }
        }.toMap(),
        kind = StreamKind.from(obj.string("kind")),
        audioLang = obj.string("audioLang"),
        subtitles = (obj["subtitles"] as? JsonArray).orEmpty().mapNotNull { sub ->
            val s = sub as? JsonObject ?: return@mapNotNull null
            val subUrl = s.string("url") ?: return@mapNotNull null
            SubtitleRef(
                url = subUrl,
                label = s.string("label") ?: s.string("lang") ?: "Subtitles",
                lang = s.string("lang"),
            )
        },
        skips = (obj["skips"] as? JsonArray).orEmpty().mapNotNull { skip ->
            val s = skip as? JsonObject ?: return@mapNotNull null
            val type = skipType(s.string("type")) ?: return@mapNotNull null
            val start = (s["start"] as? JsonPrimitive)?.doubleOrNull ?: return@mapNotNull null
            val end = (s["end"] as? JsonPrimitive)?.doubleOrNull ?: return@mapNotNull null
            SkipSegment(type, (start * 1000).roundToLong(), (end * 1000).roundToLong())
        },
    )
}

/** Sources say `intro`/`outro` (seconds); MediaCore uses AniSkip's names. */
private fun skipType(raw: String?): SkipType? = when (raw?.lowercase()) {
    "intro", "op", "opening" -> SkipType.OP
    "outro", "ed", "ending", "credits" -> SkipType.ED
    else -> SkipType.fromRaw(raw?.lowercase())
}

internal fun JsonObject.string(key: String): String? = (this[key] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.let {
    it.contentOrNull
}

internal fun JsonObject.long(key: String): Long? = (this[key] as? JsonPrimitive)?.let {
    it.longOrNull ?: it.doubleOrNull?.toLong()
}

internal fun JsonObject.strings(key: String): List<String> = when (val value = this[key]) {
    is JsonArray -> value.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }
    is JsonPrimitive -> listOfNotNull(value.contentOrNull)
    else -> emptyList()
}
