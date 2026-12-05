package mihon.feature.media.jellyfin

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
import kotlinx.serialization.json.put
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.SubtitleRef
import shiori.domain.media.model.MediaSources
import java.net.URLEncoder
import kotlin.math.roundToLong

/*
 * Jellyfin and Emby (`docs/MEDIA_SERVERS.md`): server URLs, the auth header, request paths, and the mapping of server
 * answers. Every rule here is checked against `contracts/fixtures/jellyfin/expected.json`, as on iOS and desktop.
 * The access token only ever travels in a request header, never in a URL, and nothing here logs it.
 */

enum class ServerKind(val raw: String, val displayName: String) {
    JELLYFIN("jellyfin", "Jellyfin"),
    EMBY("emby", "Emby"),
    ;

    companion object {
        fun from(raw: String?): ServerKind = entries.firstOrNull { it.raw == raw } ?: JELLYFIN
    }
}

/** Who is asking: a fixed device name ("Yorin Android"), so the phone's name never leaves it. */
data class ClientInfo(val client: String, val device: String, val deviceId: String, val version: String)

/** What `GET /System/Info/Public` says. */
data class ServerInfo(val id: String, val name: String, val version: String?, val kind: ServerKind) {
    companion object {
        /** Null when the answer isn't a Jellyfin or Emby server (no `Id`). */
        fun parse(json: JsonElement?): ServerInfo? {
            val obj = json as? JsonObject ?: return null
            val id = obj.text("Id") ?: return null
            val product = obj.text("ProductName").orEmpty()
            return ServerInfo(
                id = id,
                name = obj.text("ServerName") ?: "Media server",
                version = obj.text("Version"),
                kind = if ("jellyfin" in product.lowercase()) ServerKind.JELLYFIN else ServerKind.EMBY,
            )
        }
    }
}

object JellyfinRules {

    /** `md5("jellyfin/<serverId>/<userId>")` as a source id, the Stremio rule. Emby uses the same prefix. */
    fun sourceId(serverId: String, userId: String): Long = MediaSources.sourceId("jellyfin/$serverId/$userId")

    /**
     * A typed server address as the base URL: trimmed; no scheme → `http://` on a home network (localhost, private
     * IPv4, `.local`, `.lan`, port 8096), else `https://`; http(s) only; scheme and host lower-cased; query and
     * fragment dropped; a pasted web-app URL cut at `/web`; no trailing slash.
     */
    fun normalizeServerUrl(input: String): String? {
        val raw = input.trim()
        if (raw.isEmpty()) return null
        val schemeEnd = raw.indexOf("://")
        var scheme = if (schemeEnd >= 0) raw.substring(0, schemeEnd).lowercase() else ""
        val rest = (if (schemeEnd >= 0) raw.substring(schemeEnd + 3) else raw)
            .substringBefore('?').substringBefore('#')
        val slash = rest.indexOf('/')
        val authority = (if (slash >= 0) rest.substring(0, slash) else rest).lowercase()
        var path = if (slash >= 0) rest.substring(slash) else ""
        if (authority.isEmpty() || authority.any { it.isWhitespace() }) return null
        if (scheme.isEmpty()) scheme = if (isHomeNetwork(authority)) "http" else "https"
        if (scheme != "http" && scheme != "https") return null
        val web = path.indexOf("/web/")
        if (web >= 0) {
            path = path.substring(0, web)
        } else if (path.endsWith("/web")) {
            path = path.dropLast(4)
        }
        return "$scheme://$authority${path.trimEnd('/')}"
    }

    private fun isHomeNetwork(authority: String): Boolean {
        val colon = authority.lastIndexOf(':')
        val port = if (colon >= 0) authority.substring(colon + 1).takeIf { p -> p.all { it.isDigit() } } else null
        val host = if (port != null) authority.substring(0, colon) else authority
        if (port == "8096" || host == "localhost" || host.endsWith(".local") || host.endsWith(".lan")) return true
        val parts = host.split('.')
        val octets = parts.mapNotNull { it.toIntOrNull() }
        if (parts.size != 4 || octets.size != 4) return false
        return octets[0] == 10 || octets[0] == 127 || (octets[0] == 192 && octets[1] == 168) ||
            (octets[0] == 172 && octets[1] in 16..31)
    }

    /** The request (and player) headers: Jellyfin's `Authorization`, or Emby's `X-Emby-*`. */
    fun headers(kind: ServerKind, client: ClientInfo, token: String?): Map<String, String> {
        fun clean(v: String) = v.filter { it != '"' && it != ',' }
        val base = "MediaBrowser Client=\"${clean(client.client)}\", Device=\"${clean(client.device)}\", " +
            "DeviceId=\"${clean(client.deviceId)}\", Version=\"${clean(client.version)}\""
        return when (kind) {
            ServerKind.JELLYFIN -> mapOf(
                "Authorization" to (if (token != null) "$base, Token=\"${clean(token)}\"" else base),
            )
            ServerKind.EMBY -> buildMap {
                put("X-Emby-Authorization", base)
                token?.let { put("X-Emby-Token", it) }
            }
        }
    }

    fun ticksToMs(ticks: Long): Long = ticks / 10_000

    fun msToTicks(ms: Long): Long = ms * 10_000

    /** An ISO date (`2021-09-03T00:00:00.0000000Z`) as UTC epoch ms, read from its first 19 characters. */
    fun dateMs(raw: String): Long? {
        if (raw.length < 19) return null
        return try {
            java.time.LocalDateTime.parse(raw.substring(0, 19)).toInstant(java.time.ZoneOffset.UTC).toEpochMilli()
        } catch (_: java.time.format.DateTimeParseException) {
            null
        }
    }

    /** A local episode's state after a refresh: seen is never undone; the server's position wins when it has one. */
    fun mergeWatchState(
        localSeen: Boolean,
        localPositionMs: Long,
        played: Boolean,
        serverPositionMs: Long,
    ): Pair<Boolean, Long> {
        val seen = localSeen || played
        val position = when {
            seen -> 0L
            serverPositionMs > 0 -> serverPositionMs
            else -> localPositionMs
        }
        return seen to position
    }

    /** The server's container list as one name: `mp4` when the list names it, else its first entry. */
    fun container(raw: String): String {
        val list = raw.split(',').map { it.trim().lowercase() }.filter { it.isNotEmpty() }
        if ("mp4" in list) return "mp4"
        return list.firstOrNull() ?: "mkv"
    }

    /** The height bucket a video track's size falls in. */
    fun quality(width: Long, height: Long): String? = when {
        width >= 3800 || height >= 2000 -> "2160p"
        width >= 1900 || height >= 1000 -> "1080p"
        width >= 1260 || height >= 700 -> "720p"
        height > 0 -> "${height}p"
        else -> null
    }
}

/** Request paths, relative to the server's base URL. */
object JellyfinPaths {
    const val SYSTEM_INFO = "/System/Info/Public"
    const val AUTHENTICATE = "/Users/AuthenticateByName"
    const val LOGOUT = "/Sessions/Logout"
    const val PLAYING = "/Sessions/Playing"
    const val PROGRESS = "/Sessions/Playing/Progress"
    const val STOPPED = "/Sessions/Playing/Stopped"
    const val PAGE_SIZE = 60
    private const val TYPES = "IncludeItemTypes=Movie,Series,Video"

    /** Percent-encodes a query value (unreserved characters stay; a space is `%20`). */
    fun encode(value: String): String = URLEncoder.encode(value, "UTF-8").replace("+", "%20")
        .replace("%7E", "~").replace("*", "%2A")

    fun views(user: String) = "/Users/$user/Views"

    fun library(user: String, parent: String, start: Int) =
        "/Users/$user/Items?ParentId=$parent&$TYPES&Recursive=true&SortBy=SortName&SortOrder=Ascending" +
            "&Fields=ProductionYear&StartIndex=$start&Limit=$PAGE_SIZE"

    /** A page of one library's [types] (`Movie,Series`), by name: Library's server filter. */
    fun items(user: String, parent: String, types: String, start: Int) =
        "/Users/$user/Items?ParentId=$parent&IncludeItemTypes=$types&Recursive=true&SortBy=SortName" +
            "&SortOrder=Ascending&Fields=ProductionYear&StartIndex=$start&Limit=$PAGE_SIZE"

    fun latest(user: String, parent: String) =
        "/Users/$user/Items?ParentId=$parent&$TYPES&Recursive=true&SortBy=DateCreated&SortOrder=Descending" +
            "&Fields=ProductionYear&StartIndex=0&Limit=20"

    fun resume(user: String) = "/Users/$user/Items/Resume?MediaTypes=Video&Fields=ProductionYear&Limit=20"

    fun nextUp(user: String) = "/Shows/NextUp?UserId=$user&Fields=ProductionYear&Limit=20"

    fun search(user: String, query: String) =
        "/Users/$user/Items?SearchTerm=${encode(query.trim())}&$TYPES&Recursive=true&Fields=ProductionYear&Limit=40"

    fun item(user: String, id: String) = "/Users/$user/Items/$id"

    fun counts(user: String) = "/Items/Counts?UserId=$user"

    fun episodes(user: String, series: String) = "/Shows/$series/Episodes?UserId=$user&Fields=Overview,PremiereDate"

    fun playbackInfo(user: String, id: String) = "/Items/$id/PlaybackInfo?UserId=$user"

    fun played(user: String, id: String) = "/Users/$user/PlayedItems/$id"

    fun poster(base: String, id: String, tag: String) =
        "$base/Items/$id/Images/Primary?tag=${encode(tag)}&maxHeight=600&quality=90"

    fun backdrop(base: String, id: String, tag: String) =
        "$base/Items/$id/Images/Backdrop/0?tag=${encode(tag)}&maxWidth=1280&quality=85"

    fun still(base: String, id: String, tag: String) =
        "$base/Items/$id/Images/Primary?tag=${encode(tag)}&maxWidth=640&quality=85"

    fun stream(base: String, item: String, mediaSource: String, container: String) =
        "$base/Videos/$item/stream.$container?static=true&mediaSourceId=$mediaSource"

    fun subtitle(base: String, item: String, mediaSource: String, index: Long) =
        "$base/Videos/$item/$mediaSource/Subtitles/$index/Stream.vtt"
}

enum class JellyfinKind { MOVIE, TV }

data class JellyfinLibrary(val id: String, val name: String, val collectionType: String?)

/** A poster. An episode stands for its show; [episodeId] says which episode to start. */
data class JellyfinCard(
    val url: String,
    val title: String,
    val kind: JellyfinKind,
    val year: Int?,
    val posterUrl: String?,
    val caption: String?,
    val episodeId: String?,
)

data class JellyfinCastMember(val name: String, val role: String?)

data class JellyfinDetails(
    val title: String,
    val kind: JellyfinKind,
    val year: Int?,
    val description: String?,
    val genres: List<String>,
    val rating: Double?,
    val certification: String?,
    val status: String?,
    val posterUrl: String?,
    val backdropUrl: String?,
    val externalIds: Map<String, String>,
    val cast: List<JellyfinCastMember>,
    val director: String?,
    val studio: String?,
    val runtimeMinutes: Long?,
)

data class JellyfinEpisode(
    val url: String,
    val season: Int?,
    val number: Double,
    val title: String,
    val stillUrl: String?,
    val summary: String?,
    val airDateMs: Long?,
    val durationMs: Long?,
    val positionMs: Long,
    val played: Boolean,
)

data class JellyfinSubtitle(val label: String, val lang: String?, val url: String, val isDefault: Boolean)

/** One media source (a version of the file) as a direct stream. */
data class JellyfinStream(
    val mediaSourceId: String,
    val url: String,
    val container: String,
    val quality: String?,
    val label: String?,
    val sizeBytes: Long?,
    val audioLangs: List<String>,
    val subtitles: List<JellyfinSubtitle>,
) {
    /** The player's stream, with the auth headers (the token never goes in the URL). */
    fun toMediaStream(headers: Map<String, String>): MediaStream = MediaStream(
        url = url,
        quality = quality,
        label = label,
        container = StreamContainer.entries.firstOrNull { it.raw == container } ?: StreamContainer.UNKNOWN,
        headers = headers,
        kind = StreamKind.RAW,
        audioLang = audioLangs.firstOrNull(),
        subtitles = subtitles.map { SubtitleRef(it.url, it.label, it.lang) },
        detail = sizeBytes?.let { formatSize(it) },
    )

    private fun formatSize(bytes: Long): String {
        val gb = bytes / 1_073_741_824.0
        return if (gb >= 1) String.format(java.util.Locale.ROOT, "%.1f GB", gb) else "${bytes / 1_048_576} MB"
    }
}

data class JellyfinPlaybackInfo(val playSessionId: String?, val streams: List<JellyfinStream>)

/** What a playback report is about. */
data class JellyfinReport(
    val itemId: String,
    val mediaSourceId: String,
    val playSessionId: String?,
    val positionMs: Long,
) {
    private fun base(extra: kotlinx.serialization.json.JsonObjectBuilder.() -> Unit) = buildJsonObject {
        put("ItemId", itemId)
        put("MediaSourceId", mediaSourceId)
        playSessionId?.let { put("PlaySessionId", it) }
        put("PositionTicks", JellyfinRules.msToTicks(positionMs.coerceAtLeast(0)))
        extra()
    }

    fun playing(): JsonObject = base {
        put("IsPaused", false)
        put("CanSeek", true)
        put("PlayMethod", "DirectStream")
    }

    fun progress(paused: Boolean): JsonObject = base {
        put("IsPaused", paused)
        put("CanSeek", true)
        put("PlayMethod", "DirectStream")
        put("EventName", if (paused) "Pause" else "TimeUpdate")
    }

    fun stopped(): JsonObject = base {}
}

data class JellyfinAuth(val token: String, val userId: String, val userName: String, val serverId: String?)

/** How many movies and shows the user's libraries hold (`/Items/Counts`); null when the server left one out. */
data class JellyfinCounts(val movies: Int?, val shows: Int?)

/** Parsing and mapping of server answers. A missing or mistyped field is skipped, never an error. */
object JellyfinParser {

    fun counts(json: JsonElement?): JellyfinCounts {
        val obj = json as? JsonObject
        fun count(key: String) = (obj?.get(key) as? JsonPrimitive)?.content?.toIntOrNull()
        return JellyfinCounts(count("MovieCount"), count("SeriesCount"))
    }

    private fun items(json: JsonElement?): List<JsonObject> = when (json) {
        is JsonArray -> json
        is JsonObject -> json["Items"] as? JsonArray ?: JsonArray(emptyList())
        else -> JsonArray(emptyList())
    }.filterIsInstance<JsonObject>()

    private fun JsonObject.imageTag(kind: String): String? = (this["ImageTags"] as? JsonObject)?.text(kind)

    fun auth(json: JsonElement?): JellyfinAuth? {
        val obj = json as? JsonObject ?: return null
        val user = obj["User"] as? JsonObject ?: return null
        return JellyfinAuth(
            token = obj.text("AccessToken") ?: return null,
            userId = user.text("Id") ?: return null,
            userName = user.text("Name").orEmpty(),
            serverId = obj.text("ServerId") ?: user.text("ServerId"),
        )
    }

    /** Movies, shows, home videos, mixed folders; never music, books, photos, playlists or live TV. */
    fun libraries(json: JsonElement?): List<JellyfinLibrary> = items(json).mapNotNull {
        val type = it.text("CollectionType")?.lowercase()
        if (type != null && type !in setOf("movies", "tvshows", "homevideos", "mixed")) return@mapNotNull null
        JellyfinLibrary(it.text("Id") ?: return@mapNotNull null, it.text("Name").orEmpty(), type)
    }

    fun card(base: String, it: JsonObject): JellyfinCard? {
        val type = it.text("Type") ?: return null
        val year = it.int("ProductionYear")?.toInt()
        return when (type) {
            "Movie", "Video", "Series" -> {
                val id = it.text("Id") ?: return null
                JellyfinCard(
                    url = id,
                    title = it.text("Name") ?: return null,
                    kind = if (type == "Series") JellyfinKind.TV else JellyfinKind.MOVIE,
                    year = year,
                    posterUrl = it.imageTag("Primary")?.let { tag -> JellyfinPaths.poster(base, id, tag) },
                    caption = null,
                    episodeId = null,
                )
            }
            "Episode" -> {
                val series = it.text("SeriesId") ?: return null
                val season = it.int("ParentIndexNumber")
                val number = it.int("IndexNumber")
                JellyfinCard(
                    url = series,
                    title = it.text("SeriesName") ?: it.text("Name") ?: return null,
                    kind = JellyfinKind.TV,
                    year = year,
                    posterUrl = it.text("SeriesPrimaryImageTag")?.let { tag ->
                        JellyfinPaths.poster(base, series, tag)
                    },
                    caption = when {
                        season != null && number != null -> "S$season · E$number"
                        number != null -> "E$number"
                        else -> null
                    },
                    episodeId = it.text("Id"),
                )
            }
            else -> null
        }
    }

    /** Cards for a list answer, de-duplicated by url (first wins). */
    fun cards(base: String, json: JsonElement?): List<JellyfinCard> =
        items(json).mapNotNull { card(base, it) }.distinctBy { it.url }

    fun details(base: String, json: JsonElement?): JellyfinDetails? {
        val it = json as? JsonObject ?: return null
        val id = it.text("Id") ?: return null
        val people = (it["People"] as? JsonArray).orEmpty().filterIsInstance<JsonObject>()
        fun people(type: String) = people.filter { p -> p.text("Type") == type }
            .mapNotNull { p -> JellyfinCastMember(p.text("Name") ?: return@mapNotNull null, p.text("Role")) }
        val externalIds = (it["ProviderIds"] as? JsonObject).orEmpty().mapNotNull { (key, value) ->
            val name = key.lowercase()
            val v = (value as? JsonPrimitive)?.contentOrNull?.takeIf { s -> s.isNotEmpty() }
            if (name in setOf("imdb", "tmdb", "tvdb") && v != null) name to v else null
        }.toMap()
        val series = it.text("Type") == "Series"
        val backdrop = (it["BackdropImageTags"] as? JsonArray)?.firstOrNull()?.let { tag ->
            (tag as? JsonPrimitive)?.contentOrNull
        }
        return JellyfinDetails(
            title = it.text("Name") ?: return null,
            kind = if (series) JellyfinKind.TV else JellyfinKind.MOVIE,
            year = it.int("ProductionYear")?.toInt(),
            description = it.text("Overview"),
            genres = (it["Genres"] as? JsonArray).orEmpty().mapNotNull { g -> (g as? JsonPrimitive)?.contentOrNull },
            rating = (it["CommunityRating"] as? JsonPrimitive)?.doubleOrNull,
            certification = it.text("OfficialRating"),
            status = if (series) it.text("Status") else null,
            posterUrl = it.imageTag("Primary")?.let { tag -> JellyfinPaths.poster(base, id, tag) },
            backdropUrl = backdrop?.let { tag -> JellyfinPaths.backdrop(base, id, tag) },
            externalIds = externalIds,
            cast = people("Actor"),
            director = people("Director").firstOrNull()?.name,
            studio = (it["Studios"] as? JsonArray)?.firstOrNull()?.let { s -> (s as? JsonObject)?.text("Name") },
            runtimeMinutes = it.int("RunTimeTicks")?.takeIf { t ->
                t > 0
            }?.let { t -> (t / 600_000_000.0).roundToLong() },
        )
    }

    private fun userData(it: JsonObject): Pair<Long, Boolean> {
        val data = it["UserData"] as? JsonObject
        return (data?.int("PlaybackPositionTicks")?.let(JellyfinRules::ticksToMs) ?: 0L) to
            ((data?.get("Played") as? JsonPrimitive)?.booleanOrNull ?: false)
    }

    /** A show's episodes in the server's order, without specials (season 0) and missing ones (`Virtual`). */
    fun episodes(base: String, json: JsonElement?): List<JellyfinEpisode> =
        items(json).withIndex()
            .filter { (_, it) -> it.int("ParentIndexNumber") != 0L && it.text("LocationType") != "Virtual" }
            .mapNotNull { (index, it) ->
                val id = it.text("Id") ?: return@mapNotNull null
                val (position, played) = userData(it)
                JellyfinEpisode(
                    url = id,
                    season = it.int("ParentIndexNumber")?.toInt(),
                    number = it.int("IndexNumber")?.toDouble() ?: (index + 1).toDouble(),
                    title = it.text("Name").orEmpty(),
                    stillUrl = it.imageTag("Primary")?.let { tag -> JellyfinPaths.still(base, id, tag) },
                    summary = it.text("Overview"),
                    airDateMs = it.text("PremiereDate")?.let(JellyfinRules::dateMs),
                    durationMs = it.int("RunTimeTicks")?.takeIf { t -> t > 0 }?.let(JellyfinRules::ticksToMs),
                    positionMs = position,
                    played = played,
                )
            }

    /** A movie (or video) as its single episode. */
    fun movieEpisode(json: JsonElement?): JellyfinEpisode? {
        val it = json as? JsonObject ?: return null
        val (position, played) = userData(it)
        return JellyfinEpisode(
            url = it.text("Id") ?: return null,
            season = null,
            number = 1.0,
            title = it.text("Name").orEmpty(),
            stillUrl = null,
            summary = null,
            airDateMs = it.text("PremiereDate")?.let(JellyfinRules::dateMs),
            durationMs = it.int("RunTimeTicks")?.takeIf { t -> t > 0 }?.let(JellyfinRules::ticksToMs),
            positionMs = position,
            played = played,
        )
    }

    /** `PlaybackInfo` (or an item that carries `MediaSources`): the streams and the play session. */
    fun playbackInfo(base: String, itemId: String, json: JsonElement?): JellyfinPlaybackInfo {
        val obj = json as? JsonObject ?: JsonObject(emptyMap())
        val sources = (obj["MediaSources"] as? JsonArray).orEmpty().filterIsInstance<JsonObject>()
        val streams = sources.mapNotNull { source ->
            val sourceId = source.text("Id") ?: return@mapNotNull null
            val container = JellyfinRules.container(source.text("Container").orEmpty())
            val tracks = (source["MediaStreams"] as? JsonArray).orEmpty().filterIsInstance<JsonObject>()
            fun of(type: String) = tracks.filter { it.text("Type") == type }
            val video = of("Video").firstOrNull()
            JellyfinStream(
                mediaSourceId = sourceId,
                url = JellyfinPaths.stream(base, itemId, sourceId, container),
                container = container,
                quality = video?.let { JellyfinRules.quality(it.int("Width") ?: 0, it.int("Height") ?: 0) },
                label = source.text("Name"),
                sizeBytes = source.int("Size"),
                audioLangs = of("Audio").mapNotNull { it.text("Language") }.distinct(),
                subtitles = of("Subtitle")
                    .filter { it.bool("IsExternal") == true && it.bool("IsTextSubtitleStream") == true }
                    .mapNotNull {
                        val index = it.int("Index") ?: return@mapNotNull null
                        val lang = it.text("Language")
                        JellyfinSubtitle(
                            label = it.text("DisplayTitle") ?: it.text("Title") ?: lang ?: "Track $index",
                            lang = lang,
                            url = JellyfinPaths.subtitle(base, itemId, sourceId, index),
                            isDefault = it.bool("IsDefault") ?: false,
                        )
                    },
            )
        }
        return JellyfinPlaybackInfo(obj.text("PlaySessionId"), streams)
    }
}

internal fun JsonObject.text(key: String): String? = when (val v = this[key]) {
    is JsonNull, null -> null
    is JsonPrimitive -> v.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }
    else -> null
}

internal fun JsonObject.int(key: String): Long? = (this[key] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.let {
    it.longOrNull ?: it.doubleOrNull?.toLong()
}

internal fun JsonObject.bool(key: String): Boolean? = (this[key] as? JsonPrimitive)?.booleanOrNull
