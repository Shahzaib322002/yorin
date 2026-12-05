package mihon.feature.media.stremio

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import mihon.feature.media.core.EpisodeExtras

/** A catalog entry (`metas[]`): enough for a poster and to open the show page. */
data class StremioMetaPreview(
    val id: String,
    val type: String,
    val name: String,
    val poster: String?,
    val background: String?,
    val releaseInfo: String?,
    val imdbRating: Double?,
    val genres: List<String>,
    val description: String?,
) {
    /** The first year in `releaseInfo` ("2008-2013", "2010"). */
    val year: Int? get() = releaseInfo?.let { YEAR.find(it)?.value?.toIntOrNull() }

    /** The library url: `type/id`. */
    val ref: StremioRef get() = StremioRef(type, id)
}

/** An episode (or the single video of a movie with several parts) in a meta's `videos`. */
data class StremioVideo(
    val id: String,
    val title: String?,
    val season: Int?,
    val episode: Int?,
    val releasedMs: Long?,
    val thumbnail: String?,
    val overview: String?,
    /** Out of 10. */
    val rating: Double?,
)

/** A meta link (`links[]`): IMDb, genres, cast, share. */
data class StremioLink(val name: String, val category: String, val url: String)

/** A full `meta`. */
data class StremioMeta(
    val id: String,
    val type: String,
    val name: String,
    val poster: String?,
    val background: String?,
    val logo: String?,
    val description: String?,
    val releaseInfo: String?,
    val runtime: String?,
    val imdbRating: Double?,
    val genres: List<String>,
    val cast: List<String>,
    val directors: List<String>,
    val writers: List<String>,
    val country: String?,
    val awards: String?,
    val status: String?,
    val imdbId: String?,
    val videos: List<StremioVideo>,
    val links: List<StremioLink>,
    /** YouTube ids of trailers. */
    val trailers: List<String>,
    /** `behaviorHints.defaultVideoId`: a movie's one playable video. */
    val defaultVideoId: String?,
    val raw: JsonObject,
) {
    val year: Int? get() = releaseInfo?.let { YEAR.find(it)?.value?.toIntOrNull() }

    val isSeries: Boolean get() = type != "movie" && (videos.size > 1 || videos.any { it.season != null })

    /** The video a movie plays: `defaultVideoId`, its only video, else the meta id. */
    val movieVideoId: String get() = defaultVideoId ?: videos.singleOrNull()?.id ?: id
}

/** A subtitle track from a subtitles add-on or a stream. */
data class StremioSubtitle(val id: String?, val url: String, val lang: String?)

/** A stream as an add-on returned it; [StremioStreams] decides what the player can do with it. */
data class StremioStream(
    val url: String?,
    val ytId: String?,
    val externalUrl: String?,
    val infoHash: String?,
    val name: String?,
    val title: String?,
    val description: String?,
    val headers: Map<String, String>,
    val notWebReady: Boolean,
    val bingeGroup: String?,
    val filename: String?,
    val videoSize: Long?,
    val videoHash: String?,
    val subtitles: List<StremioSubtitle>,
    /** A torrent's file index (`fileIdx`) and its `sources` (`tracker:<url>`, `dht:<hash>`). */
    val fileIdx: Int? = null,
    val sources: List<String> = emptyList(),
)

/** `type/id`, how Stremio entries are stored in the library (`media.url`). */
data class StremioRef(val type: String, val id: String) {
    val url: String get() = "$type/$id"

    companion object {
        /** Splits at the first `/`; ids may hold `:` and further `/`. */
        fun parse(url: String): StremioRef? {
            val slash = url.indexOf('/')
            if (slash <= 0 || slash == url.length - 1) return null
            return StremioRef(url.substring(0, slash), url.substring(slash + 1))
        }
    }
}

private val YEAR = Regex("\\d{4}")

/** Parsers for catalog, meta, stream and subtitles responses. All of them skip entries they can't use. */
object StremioParser {
    private val json = Json { ignoreUnknownKeys = true }

    private fun root(body: String): JsonObject? = try {
        json.parseToJsonElement(body) as? JsonObject
    } catch (_: IllegalArgumentException) {
        null
    }

    fun catalog(body: String): List<StremioMetaPreview> =
        (root(body)?.get("metas") as? JsonArray).orEmpty().mapNotNull(::preview).distinctBy { it.id }

    fun preview(element: JsonElement): StremioMetaPreview? {
        val obj = element as? JsonObject ?: return null
        val id = obj.text("id") ?: obj.text("imdb_id") ?: return null
        return StremioMetaPreview(
            id = id,
            type = obj.text("type") ?: "movie",
            name = obj.text("name") ?: return null,
            poster = obj.text("poster"),
            background = obj.text("background"),
            releaseInfo = obj.text("releaseInfo") ?: obj.text("year"),
            imdbRating = obj.number("imdbRating")?.takeIf { it > 0 },
            genres = obj.strings("genres").ifEmpty { obj.strings("genre") },
            description = obj.text("description"),
        )
    }

    fun meta(body: String): StremioMeta? {
        val obj = root(body)?.get("meta") as? JsonObject ?: return null
        val id = obj.text("id") ?: obj.text("imdb_id") ?: return null
        val links = (obj["links"] as? JsonArray).orEmpty().mapNotNull { item ->
            val link = item as? JsonObject ?: return@mapNotNull null
            StremioLink(
                name = link.text("name") ?: return@mapNotNull null,
                category = link.text("category").orEmpty(),
                url = link.text("url") ?: return@mapNotNull null,
            )
        }
        val trailers = (obj["trailerStreams"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonObject)?.text("ytId") }
            .ifEmpty {
                (obj["trailers"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonObject)?.text("source") }
            }
        return StremioMeta(
            id = id,
            type = obj.text("type") ?: "movie",
            name = obj.text("name") ?: id,
            poster = obj.text("poster"),
            background = obj.text("background"),
            logo = obj.text("logo"),
            description = obj.text("description"),
            releaseInfo = obj.text("releaseInfo") ?: obj.text("year"),
            runtime = obj.text("runtime"),
            imdbRating = obj.number("imdbRating")?.takeIf { it > 0 },
            genres = obj.strings("genres").ifEmpty { obj.strings("genre") }.ifEmpty {
                links.filter { it.category.equals("genres", true) }.map { it.name }
            },
            cast = obj.strings("cast").ifEmpty { links.filter { it.category.equals("cast", true) }.map { it.name } },
            directors = obj.strings("director").ifEmpty {
                links.filter { it.category.equals("directors", true) }.map { it.name }
            },
            writers = obj.strings("writer").ifEmpty {
                links.filter { it.category.equals("writers", true) }.map { it.name }
            },
            country = obj.text("country"),
            awards = obj.text("awards"),
            status = obj.text("status"),
            imdbId = obj.text("imdb_id") ?: id.takeIf { IMDB.matches(it) },
            videos = (obj["videos"] as? JsonArray).orEmpty().mapNotNull(::video),
            links = links,
            trailers = trailers.distinct(),
            defaultVideoId = (obj["behaviorHints"] as? JsonObject)?.text("defaultVideoId"),
            raw = obj,
        )
    }

    private fun video(element: JsonElement): StremioVideo? {
        val obj = element as? JsonObject ?: return null
        return StremioVideo(
            id = obj.text("id") ?: return null,
            title = obj.text("name") ?: obj.text("title"),
            season = obj.int("season"),
            episode = obj.int("episode") ?: obj.int("number"),
            releasedMs = EpisodeExtras.parseDate(obj.text("released") ?: obj.text("firstAired")),
            thumbnail = obj.text("thumbnail"),
            overview = obj.text("overview") ?: obj.text("description"),
            rating = obj.number("rating")?.takeIf { it > 0 },
        )
    }

    fun streams(body: String): List<StremioStream> =
        (root(body)?.get("streams") as? JsonArray).orEmpty().mapNotNull(::stream)

    private fun stream(element: JsonElement): StremioStream? {
        val obj = element as? JsonObject ?: return null
        val hints = obj["behaviorHints"] as? JsonObject
        val request = ((hints?.get("proxyHeaders") as? JsonObject)?.get("request") as? JsonObject).orEmpty()
        return StremioStream(
            url = obj.text("url"),
            ytId = obj.text("ytId"),
            externalUrl = obj.text("externalUrl"),
            infoHash = obj.text("infoHash"),
            name = obj.text("name"),
            title = obj.text("title"),
            description = obj.text("description"),
            headers = request.mapNotNull { (key, value) -> (value as? JsonPrimitive)?.contentOrNull?.let { key to it } }
                .toMap(),
            notWebReady = (hints?.get("notWebReady") as? JsonPrimitive)?.contentOrNull == "true",
            bingeGroup = hints?.text("bingeGroup"),
            filename = hints?.text("filename"),
            videoSize = (hints?.get("videoSize") as? JsonPrimitive)?.longOrNull,
            videoHash = hints?.text("videoHash"),
            subtitles = subtitleList(obj["subtitles"]),
            fileIdx = obj.int("fileIdx"),
            sources = obj.strings("sources"),
        ).takeIf { it.url != null || it.ytId != null || it.externalUrl != null || it.infoHash != null }
    }

    fun subtitles(body: String): List<StremioSubtitle> = subtitleList(root(body)?.get("subtitles"))

    private fun subtitleList(element: JsonElement?): List<StremioSubtitle> =
        (element as? JsonArray).orEmpty().mapNotNull { item ->
            val obj = item as? JsonObject ?: return@mapNotNull null
            StremioSubtitle(obj.text("id"), obj.text("url") ?: return@mapNotNull null, obj.text("lang"))
        }.distinctBy { it.url }

    private val IMDB = Regex("^tt\\d+$")

    private fun JsonObject.text(key: String): String? =
        (this[key] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.contentOrNull?.takeIf(String::isNotBlank)

    private fun JsonObject.int(key: String): Int? =
        (this[key] as? JsonPrimitive)?.let { it.intOrNull ?: it.contentOrNull?.toIntOrNull() }

    private fun JsonObject.number(key: String): Double? =
        (this[key] as? JsonPrimitive)?.let { it.doubleOrNull ?: it.contentOrNull?.toDoubleOrNull() }

    private fun JsonObject.strings(key: String): List<String> = when (val value = this[key]) {
        is JsonArray -> value.mapNotNull { (it as? JsonPrimitive)?.contentOrNull?.takeIf(String::isNotBlank) }
        is JsonPrimitive -> value.contentOrNull?.split(',')?.map { it.trim() }?.filter { it.isNotEmpty() }.orEmpty()
        else -> emptyList()
    }
}
