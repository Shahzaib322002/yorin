package eu.kanade.tachiyomi.data.track.simkl

import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeSearchResult
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.data.track.anime.ScrobbleAction
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject
import mihon.feature.media.tracking.TvEpisodeCode
import mihon.feature.media.tracking.TvTrackingRules
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import shiori.domain.media.model.MediaKind
import java.time.Instant
import java.time.OffsetDateTime

/**
 * `POST /oauth2/device`: the code to show, the page that takes it (with the code prefilled when Simkl sends
 * `verification_uri_complete`), the device code to poll with, and how long and how often.
 */
data class SimklDeviceCode(
    val deviceCode: String,
    val userCode: String,
    val verificationUrl: String,
    val expiresIn: Int,
    val interval: Int,
)

/** `/sync/watched` for one item: its Simkl id, list, and aired / watched episodes ([TvEpisodeCode] for TV). */
data class SimklWatched(
    val simklId: Long,
    val list: String?,
    val aired: List<Int>,
    val watched: Set<Int>,
    val toBeAired: Int,
    val total: Int,
    val lastWatchedAt: Long,
)

/**
 * Simkl's requests and parsers, kept pure for tests. Every call carries `client_id`, `app-name` and `app-version`
 * (added by [SimklInterceptor]). Anime goes in `shows[]` with entry episode numbers; TV with seasons.
 */
object SimklRequests {
    const val API = "https://api.simkl.com"

    private val jsonType = "application/json".toMediaType()

    const val DEVICE_GRANT = "urn:ietf:params:oauth:grant-type:device_code"

    /** `POST /oauth2/device` (OAuth 2.0 device flow, RFC 8628). */
    fun deviceCode(clientId: String): Request = post(
        "$API/oauth2/device",
        buildJsonObject { put("client_id", clientId) },
    )

    fun parseDeviceCode(body: String): SimklDeviceCode {
        val root = obj(body)
        val device = root.text("device_code")
        val code = root.text("user_code")
        if (device == null || code == null) {
            error(root.text("message") ?: root.text("error_description") ?: "Simkl didn't return a code")
        }
        return SimklDeviceCode(
            deviceCode = device,
            userCode = code,
            verificationUrl = listOf("verification_uri_complete", "verification_uri", "verification_url")
                .firstNotNullOfOrNull { root.text(it)?.takeIf(String::isNotEmpty) } ?: "https://simkl.com/pin",
            expiresIn = root.int("expires_in") ?: 900,
            interval = root.int("interval") ?: 5,
        )
    }

    /** `POST /oauth2/token` with the device code. */
    fun pollToken(clientId: String, deviceCode: String): Request = post(
        "$API/oauth2/token",
        buildJsonObject {
            put("client_id", clientId)
            put("grant_type", DEVICE_GRANT)
            put("device_code", deviceCode)
        },
    )

    sealed interface PollResult {
        data class Token(val accessToken: String) : PollResult
        data object Pending : PollResult

        /** Polling too fast: wait 5 seconds longer from now on. */
        data object SlowDown : PollResult

        /** The code expired: start again. */
        data object Expired : PollResult

        /** The user declined. */
        data object Denied : PollResult
    }

    /** The waiting states come back as HTTP 400 with an `error` code; a token as 200. */
    fun parsePoll(body: String, code: Int = 200): PollResult {
        val root = obj(body)
        when (root.text("error")) {
            "authorization_pending" -> return PollResult.Pending
            "slow_down" -> return PollResult.SlowDown
            "expired_token" -> return PollResult.Expired
            "access_denied" -> return PollResult.Denied
        }
        root.text("access_token")?.takeIf { code in 200..299 && it.isNotEmpty() }?.let { return PollResult.Token(it) }
        error(root.text("error_description") ?: root.text("message") ?: "Simkl returned HTTP $code")
    }

    fun settings(): Request = get("$API/users/settings")

    fun parseUsername(body: String): String? = (obj(body)["user"] as? JsonObject)?.text("name")

    fun activities(): Request = get("$API/sync/activities")

    fun parseActivity(body: String): String? = obj(body).text("all")

    /** Looks items up by any ids; Simkl resolves imdb / tmdb / tvdb / mal itself. */
    fun watched(ids: Map<String, String>, episodes: Boolean): Request {
        val body = buildJsonArray { addJsonObject { putIds(ids) } }
        val url = "$API/sync/watched" + if (episodes) "?extended=episodes" else ""
        return Request.Builder().url(url).post(body.toString().toRequestBody(jsonType)).build()
    }

    fun parseWatched(body: String, kind: MediaKind): SimklWatched? {
        val row = array(body).firstOrNull() as? JsonObject ?: return null
        if ((row["result"] as? JsonPrimitive)?.contentOrNull == "not_found") return null
        val simkl = row.long("simkl") ?: (row["ids"] as? JsonObject)?.long("simkl") ?: return null
        val aired = mutableListOf<Int>()
        val watched = mutableSetOf<Int>()
        (row["seasons"] as? JsonArray).orEmpty().forEach { s ->
            val season = s as? JsonObject ?: return@forEach
            val number = season.int("number") ?: 1
            if (number < 1 && kind != MediaKind.ANIME) return@forEach
            (season["episodes"] as? JsonArray).orEmpty().forEach { e ->
                val episode = e as? JsonObject ?: return@forEach
                val n = episode.int("number") ?: return@forEach
                val code = if (kind == MediaKind.ANIME) n else TvEpisodeCode.encode(number, n)
                if (episode.bool("aired") != false) aired += code
                if (episode.bool("watched") == true) watched += code
            }
        }
        return SimklWatched(
            simklId = simkl,
            list = row.text("list"),
            aired = aired.distinct().sorted(),
            watched = watched,
            toBeAired = row.int("episodes_to_be_aired") ?: 0,
            total = row.int("episodes_total") ?: 0,
            lastWatchedAt = time(row.text("last_watched_at")),
        )
    }

    /** The list entry for a `/sync/watched` answer; null when the item isn't in the user's library. */
    fun entry(watched: SimklWatched, kind: MediaKind, title: String): AnimeListEntry? {
        val status = status(watched.list) ?: if (watched.watched.isNotEmpty()) AnimeStatus.WATCHING else return null
        val progress = when (kind) {
            MediaKind.MOVIE -> if (status == AnimeStatus.COMPLETED || watched.lastWatchedAt > 0) 1 else 0
            else -> watched.watched.maxOrNull() ?: 0
        }
        val total = when (kind) {
            MediaKind.MOVIE -> 1
            MediaKind.ANIME -> watched.total
            else -> if (watched.toBeAired == 0) watched.aired.maxOrNull() ?: 0 else 0
        }
        return AnimeListEntry(
            remoteId = watched.simklId,
            libraryId = null,
            title = title,
            status = status,
            progress = progress,
            totalEpisodes = total,
            score = AnimeListEntry.UNKNOWN.toDouble(),
            startDate = AnimeListEntry.UNKNOWN,
            finishDate = AnimeListEntry.UNKNOWN,
            updatedAt = watched.lastWatchedAt,
            private = false,
            remoteUrl = webUrl(kind, watched.simklId),
            kind = kind,
        )
    }

    fun search(kind: MediaKind, query: String): Request = Request.Builder().url(
        "$API/search/${searchType(kind)}".toHttpUrl().newBuilder()
            .addQueryParameter("q", query)
            .addQueryParameter("extended", "full")
            .build(),
    ).get().build()

    fun parseSearch(body: String, kind: MediaKind): List<AnimeSearchResult> = array(body).mapNotNull { element ->
        val row = element as? JsonObject ?: return@mapNotNull null
        val ids = row["ids"] as? JsonObject
        val id = ids?.long("simkl_id") ?: ids?.long("simkl") ?: return@mapNotNull null
        AnimeSearchResult(
            remoteId = id,
            title = row.text("title").orEmpty(),
            altTitles = listOfNotNull(row.text("title_en"), row.text("title_romaji")),
            cover = row.text("poster")?.let { "https://simkl.in/posters/${it}_m.jpg" },
            totalEpisodes = row.int("total_episodes") ?: if (kind == MediaKind.MOVIE) 1 else 0,
            year = row.int("year"),
            format = row.text("type"),
            remoteUrl = webUrl(kind, id),
        )
    }

    /** `/sync/all-items/{shows|movies|anime}/{status}` for importing a list. */
    fun allItems(kind: MediaKind, status: String): Request = get("$API/sync/all-items/${plural(kind)}/$status")

    fun parseAllItems(body: String, kind: MediaKind): List<AnimeListEntry> {
        val root = obj(body)
        return (root[plural(kind)] as? JsonArray).orEmpty().mapNotNull { element ->
            val row = element as? JsonObject ?: return@mapNotNull null
            val item = (row["show"] ?: row["movie"] ?: row["anime"]) as? JsonObject ?: return@mapNotNull null
            val ids = item["ids"] as? JsonObject ?: return@mapNotNull null
            val simkl = ids.long("simkl") ?: return@mapNotNull null
            val external = buildMap {
                listOf("imdb", "tmdb", "tvdb", "mal", "anilist", "kitsu").forEach { key ->
                    (ids[key] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }?.let { put(key, it) }
                }
                put("simkl", simkl.toString())
            }
            AnimeListEntry(
                remoteId = simkl,
                libraryId = null,
                title = item.text("title").orEmpty(),
                status = status(row.text("status")) ?: AnimeStatus.WATCHING,
                progress = row.int("watched_episodes_count") ?: 0,
                totalEpisodes = row.int("total_episodes_count") ?: 0,
                score = row.int("user_rating")?.toDouble() ?: 0.0,
                startDate = AnimeListEntry.UNKNOWN,
                finishDate = AnimeListEntry.UNKNOWN,
                updatedAt = time(row.text("last_watched_at")),
                private = false,
                remoteUrl = webUrl(kind, simkl),
                malId = external["mal"]?.toLongOrNull(),
                year = item.int("year"),
                kind = kind,
                externalIds = external,
            )
        }
    }

    /** History add: episodes ([TvEpisodeCode]s for TV, numbers for anime) or the movie, with an optional status. */
    fun addHistory(kind: MediaKind, simklId: Long, codes: List<Int>, status: String?, watchedAt: Long?): Request =
        post("$API/sync/history", historyBody(kind, simklId, codes, status, watchedAt))

    fun removeHistory(kind: MediaKind, simklId: Long, codes: List<Int>): Request =
        post("$API/sync/history/remove", historyBody(kind, simklId, codes, null, null))

    fun historyBody(kind: MediaKind, simklId: Long, codes: List<Int>, status: String?, watchedAt: Long?) =
        buildJsonObject {
            putJsonArray(if (kind == MediaKind.MOVIE) "movies" else "shows") {
                addJsonObject {
                    putJsonObject("ids") { put("simkl", simklId) }
                    status?.let { put("status", it) }
                    watchedAt?.let { put("watched_at", Instant.ofEpochMilli(it).toString()) }
                    when {
                        kind == MediaKind.MOVIE || codes.isEmpty() -> Unit
                        kind == MediaKind.ANIME -> putJsonArray("episodes") {
                            codes.sorted().forEach { addJsonObject { put("number", it) } }
                        }
                        else -> putJsonArray("seasons") {
                            TvTrackingRules.bySeason(codes).forEach { (season, episodes) ->
                                addJsonObject {
                                    put("number", season)
                                    putJsonArray("episodes") {
                                        episodes.forEach { addJsonObject { put("number", it) } }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

    fun addToList(kind: MediaKind, simklId: Long, to: String): Request = post(
        "$API/sync/add-to-list",
        buildJsonObject {
            putJsonArray(if (kind == MediaKind.MOVIE) "movies" else "shows") {
                addJsonObject {
                    put("to", to)
                    putJsonObject("ids") { put("simkl", simklId) }
                }
            }
        },
    )

    fun rate(kind: MediaKind, simklId: Long, rating: Int): Request = post(
        "$API/sync/ratings",
        buildJsonObject {
            putJsonArray(ratingKey(kind)) {
                addJsonObject {
                    put("rating", rating.coerceIn(1, 10))
                    putJsonObject("ids") { put("simkl", simklId) }
                }
            }
        },
    )

    fun removeRating(kind: MediaKind, simklId: Long): Request = post(
        "$API/sync/ratings/remove",
        buildJsonObject {
            putJsonArray(ratingKey(kind)) { addJsonObject { putJsonObject("ids") { put("simkl", simklId) } } }
        },
    )

    /** Removes the whole item from the library. */
    fun removeAll(kind: MediaKind, simklId: Long): Request = removeHistory(kind, simklId, emptyList())

    fun scrobble(action: ScrobbleAction, kind: MediaKind, simklId: Long, code: Int, progress: Float): Request {
        val body = buildJsonObject {
            put("progress", Math.round(progress.coerceIn(0f, 100f) * 100) / 100.0)
            when (kind) {
                MediaKind.MOVIE -> putJsonObject("movie") { putJsonObject("ids") { put("simkl", simklId) } }
                MediaKind.ANIME -> {
                    putJsonObject("anime") { putJsonObject("ids") { put("simkl", simklId) } }
                    putJsonObject("episode") { put("number", code) }
                }
                else -> {
                    putJsonObject("show") { putJsonObject("ids") { put("simkl", simklId) } }
                    putJsonObject("episode") {
                        put("season", TvEpisodeCode.season(code).coerceAtLeast(1))
                        put("number", TvEpisodeCode.episode(code))
                    }
                }
            }
        }
        val path = when (action) {
            ScrobbleAction.START -> "start"
            ScrobbleAction.PAUSE -> "pause"
            ScrobbleAction.STOP -> "stop"
        }
        return post("$API/scrobble/$path", body)
    }

    /** Simkl list names; movies have no Watching / On hold. */
    fun listName(status: AnimeStatus, kind: MediaKind): String = when (status) {
        AnimeStatus.WATCHING, AnimeStatus.REWATCHING -> if (kind == MediaKind.MOVIE) "plantowatch" else "watching"
        AnimeStatus.COMPLETED -> "completed"
        AnimeStatus.ON_HOLD -> if (kind == MediaKind.MOVIE) "plantowatch" else "hold"
        AnimeStatus.DROPPED -> "dropped"
        AnimeStatus.PLAN_TO_WATCH -> "plantowatch"
    }

    fun status(list: String?): AnimeStatus? = when (list) {
        "watching" -> AnimeStatus.WATCHING
        "completed" -> AnimeStatus.COMPLETED
        "hold" -> AnimeStatus.ON_HOLD
        "dropped" -> AnimeStatus.DROPPED
        "plantowatch" -> AnimeStatus.PLAN_TO_WATCH
        else -> null
    }

    fun webUrl(kind: MediaKind, simklId: Long) = "https://simkl.com/${
        when (kind) {
            MediaKind.MOVIE -> "movies"
            MediaKind.ANIME -> "anime"
            else -> "tv"
        }
    }/$simklId"

    /** The kind of a stored track from its Simkl URL. */
    fun kindOfUrl(url: String): MediaKind = when {
        "/movies/" in url -> MediaKind.MOVIE
        "/anime/" in url -> MediaKind.ANIME
        else -> MediaKind.TV
    }

    private fun plural(kind: MediaKind) = when (kind) {
        MediaKind.MOVIE -> "movies"
        MediaKind.ANIME -> "anime"
        else -> "shows"
    }

    private fun ratingKey(kind: MediaKind) = plural(kind)

    private fun searchType(kind: MediaKind) = when (kind) {
        MediaKind.MOVIE -> "movie"
        MediaKind.ANIME -> "anime"
        else -> "tv"
    }

    private fun JsonObjectBuilder.putIds(ids: Map<String, String>) {
        putJsonObject("ids") {
            ids.forEach { (key, value) ->
                val number = value.toLongOrNull()
                if (number != null && key != "imdb") put(key, number) else put(key, value)
            }
        }
    }

    private fun get(url: String): Request = Request.Builder().url(url).get().build()

    private fun post(url: String, body: JsonObject): Request =
        Request.Builder().url(url).post(body.toString().toRequestBody(jsonType)).build()

    fun time(value: String?): Long = value?.let {
        runCatching { OffsetDateTime.parse(it).toInstant().toEpochMilli() }.getOrNull()
    } ?: 0L

    private fun obj(body: String): JsonObject =
        runCatching { Json.parseToJsonElement(body) as? JsonObject }.getOrNull() ?: JsonObject(emptyMap())

    private fun array(body: String): List<JsonElement> =
        runCatching { Json.parseToJsonElement(body) as? JsonArray }.getOrNull().orEmpty()

    private fun JsonObject.text(key: String) = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull
    private fun JsonObject.int(key: String) = (this[key] as? JsonPrimitive)?.intOrNull
    private fun JsonObject.long(key: String) =
        (this[key] as? JsonPrimitive)?.let { it.longOrNull ?: it.contentOrNull?.toLongOrNull() }
    private fun JsonObject.bool(key: String) = (this[key] as? JsonPrimitive)?.contentOrNull?.toBooleanStrictOrNull()
}
