package eu.kanade.tachiyomi.data.track.trakt

import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeSearchResult
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.data.track.anime.ScrobbleAction
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.add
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

/** A Trakt login: the access token and its refresh token (single use), expiry in epoch ms. */
data class TraktToken(val accessToken: String, val refreshToken: String, val expiresAt: Long)

/** `/shows/{id}/progress/watched`: aired and watched episodes as [TvEpisodeCode]s, the next one to watch. */
data class TraktProgress(
    val aired: List<Int>,
    val watched: Set<Int>,
    val lastWatchedAt: Long,
    val next: Int?,
    val nextTitle: String?,
    /** When [next] airs (epoch ms), 0 when unknown. */
    val nextAiredAt: Long = 0,
)

/** A movie or show in a Trakt list: the watchlist, recommendations, related, an id lookup. */
data class TraktItem(
    val kind: MediaKind,
    val traktId: Long,
    val slug: String?,
    val title: String,
    val year: Int?,
    val ids: Map<String, String>,
    val listedAt: Long = 0,
) {
    val url: String get() = TraktRequests.webUrl(kind, slug ?: traktId.toString())
}

/**
 * Trakt's requests and parsers, kept pure for tests. OAuth runs on `auth.trakt.tv` with PKCE (the app has no client
 * secret); the API on `api.trakt.tv` with the `trakt-api-version` / `trakt-api-key` headers added by
 * [TraktInterceptor]. Shows carry episode progress as `S×1000+E` codes ([TvEpisodeCode]).
 */
object TraktRequests {
    const val API = "https://api.trakt.tv"
    const val AUTH = "https://auth.trakt.tv"
    const val REDIRECT = "mihon://trakt-auth"
    const val REDIRECT_OOB = "urn:ietf:wg:oauth:2.0:oob"

    /** Trakt marks an episode or movie watched when a scrobble stops at 80% or more. */
    const val WATCHED_PROGRESS = 80f

    private val jsonType = "application/json".toMediaType()

    fun authorizeUrl(clientId: String, challenge: String, state: String, redirect: String = REDIRECT): String =
        "$AUTH/oauth/authorize".toHttpUrl().newBuilder()
            .addQueryParameter("response_type", "code")
            .addQueryParameter("client_id", clientId)
            .addQueryParameter("redirect_uri", redirect)
            .addQueryParameter("state", state)
            .addQueryParameter("code_challenge", challenge)
            .addQueryParameter("code_challenge_method", "S256")
            .build().toString()

    fun exchange(clientId: String, code: String, verifier: String, redirect: String): Request = post(
        "$AUTH/oauth/token",
        buildJsonObject {
            put("code", code)
            put("client_id", clientId)
            put("redirect_uri", redirect)
            put("grant_type", "authorization_code")
            put("code_verifier", verifier)
        },
    )

    fun refresh(clientId: String, refreshToken: String, redirect: String): Request = post(
        "$AUTH/oauth/token",
        buildJsonObject {
            put("refresh_token", refreshToken)
            put("client_id", clientId)
            put("redirect_uri", redirect)
            put("grant_type", "refresh_token")
        },
    )

    fun revoke(clientId: String, token: String): Request = post(
        "$AUTH/oauth/revoke",
        buildJsonObject {
            put("token", token)
            put("client_id", clientId)
        },
    )

    fun parseToken(body: String, now: Long): TraktToken {
        val root = obj(body)
        val access = root.text("access_token") ?: error("Trakt: no access token")
        val expiresIn = root.long("expires_in") ?: 86_400L
        val createdAt = root.long("created_at")?.times(1000) ?: now
        return TraktToken(access, root.text("refresh_token").orEmpty(), createdAt + expiresIn * 1000)
    }

    fun settings(): Request = get("$API/users/settings")

    fun parseUsername(body: String): String? =
        (obj(body)["user"] as? JsonObject)?.let { it.text("username") ?: it.text("name") }

    fun lastActivities(): Request = get("$API/sync/last_activities")

    fun parseLastActivity(body: String): String? = obj(body).text("all")

    // region Lookup and search

    /** `/search/{imdb|tmdb|tvdb}/{id}?type=show|movie`. */
    fun lookup(provider: String, id: String, kind: MediaKind): Request =
        get("$API/search/$provider/$id?type=${type(kind)}&extended=full")

    fun search(query: String): Request = Request.Builder().url(
        "$API/search/show,movie".toHttpUrl().newBuilder()
            .addQueryParameter("query", query)
            .addQueryParameter("limit", "20")
            .addQueryParameter("extended", "full")
            .build(),
    ).get().build()

    /** Search and id-lookup results: `[{type, show|movie: {title, year, ids}}]`. */
    fun parseSearch(body: String): List<TraktItem> = array(body).mapNotNull { element ->
        val row = element as? JsonObject ?: return@mapNotNull null
        val type = row.text("type") ?: return@mapNotNull null
        val kind = kindOf(type) ?: return@mapNotNull null
        (row[type] as? JsonObject)?.let { item(kind, it) }
    }

    fun TraktItem.toSearchResult() = AnimeSearchResult(
        remoteId = traktId,
        title = title,
        altTitles = emptyList(),
        cover = null,
        totalEpisodes = if (kind == MediaKind.MOVIE) 1 else 0,
        year = year,
        format = if (kind == MediaKind.MOVIE) "Movie" else "TV",
        remoteUrl = url,
    )

    // endregion

    // region Reading the user's state

    fun showProgress(traktId: Long): Request =
        get("$API/shows/$traktId/progress/watched?hidden=false&specials=false&count_specials=false&extended=full")

    fun parseProgress(body: String): TraktProgress {
        val root = obj(body)
        val aired = mutableListOf<Int>()
        val watched = mutableSetOf<Int>()
        (root["seasons"] as? JsonArray).orEmpty().forEach { s ->
            val season = s as? JsonObject ?: return@forEach
            val number = season.int("number") ?: return@forEach
            if (number < 1) return@forEach
            (season["episodes"] as? JsonArray).orEmpty().forEach { e ->
                val episode = e as? JsonObject ?: return@forEach
                val code = TvEpisodeCode.encode(number, episode.int("number") ?: return@forEach)
                aired += code
                if (episode["completed"].let { (it as? JsonPrimitive)?.contentOrNull == "true" }) watched += code
            }
        }
        val next = root["next_episode"] as? JsonObject
        return TraktProgress(
            aired = aired.sorted(),
            watched = watched,
            lastWatchedAt = time(root.text("last_watched_at")),
            next = next?.let { n ->
                n.int("season")?.let { s -> n.int("number")?.let { TvEpisodeCode.encode(s, it) } }
            },
            nextTitle = next?.text("title"),
            nextAiredAt = time(next?.text("first_aired")),
        )
    }

    fun show(traktId: Long): Request = get("$API/shows/$traktId?extended=full")

    /** Whether the show has finished airing ("ended" or "canceled"). */
    fun parseEnded(body: String): Boolean = obj(body).text("status")?.lowercase() in setOf("ended", "canceled")

    fun watchlist(kind: MediaKind): Request = get("$API/sync/watchlist/${plural(kind)}")

    /** `[{listed_at, type, show|movie}]`. */
    fun parseList(body: String, kind: MediaKind): List<TraktItem> = array(body).mapNotNull { element ->
        val row = element as? JsonObject ?: return@mapNotNull null
        (row[type(kind)] as? JsonObject)?.let { item(kind, it)?.copy(listedAt = time(row.text("listed_at"))) }
    }

    fun ratings(kind: MediaKind): Request = get("$API/sync/ratings/${plural(kind)}")

    /** Trakt id → rating 1–10. */
    fun parseRatings(body: String, kind: MediaKind): Map<Long, Int> = array(body).mapNotNull { element ->
        val row = element as? JsonObject ?: return@mapNotNull null
        val id = ((row[type(kind)] as? JsonObject)?.get("ids") as? JsonObject)?.long("trakt") ?: return@mapNotNull null
        row.int("rating")?.let { id to it }
    }.toMap()

    /** The movie's plays, newest first. */
    fun movieHistory(traktId: Long): Request = get("$API/sync/history/movies/$traktId?limit=10")

    data class Play(val historyId: Long, val watchedAt: Long)

    fun parsePlays(body: String): List<Play> = array(body).mapNotNull { element ->
        val row = element as? JsonObject ?: return@mapNotNull null
        row.long("id")?.let { Play(it, time(row.text("watched_at"))) }
    }.sortedByDescending { it.watchedAt }

    /** Shows with any watched episode, for importing what the user is watching. */
    fun watchedShows(): Request = get("$API/sync/watched/shows?extended=noseasons")

    fun parseWatchedShows(body: String): List<TraktItem> = array(body).mapNotNull { element ->
        val row = element as? JsonObject ?: return@mapNotNull null
        (row["show"] as? JsonObject)?.let { item(MediaKind.TV, it)?.copy(listedAt = time(row.text("last_watched_at"))) }
    }

    fun related(kind: MediaKind, traktId: Long): Request = get("$API/${plural(kind)}/$traktId/related?limit=20")

    fun recommendations(kind: MediaKind): Request =
        get("$API/recommendations/${plural(kind)}?limit=20&ignore_collected=true&ignore_watchlisted=true")

    /** Related and recommendations: a bare array of shows or movies. */
    fun parseItems(body: String, kind: MediaKind): List<TraktItem> =
        array(body).mapNotNull { (it as? JsonObject)?.let { item(kind, it) } }

    // endregion

    // region Writing

    fun addHistory(kind: MediaKind, traktId: Long, codes: List<Int>, watchedAt: Long? = null): Request =
        post("$API/sync/history", itemsBody(kind, traktId, codes, watchedAt))

    fun removeHistory(kind: MediaKind, traktId: Long, codes: List<Int>): Request =
        post("$API/sync/history/remove", itemsBody(kind, traktId, codes, null))

    /** Removes single plays by their history ids. */
    fun removePlays(historyIds: List<Long>): Request = post(
        "$API/sync/history/remove",
        buildJsonObject { putJsonArray("ids") { historyIds.forEach { add(it) } } },
    )

    /** The whole show or movie: every play. */
    fun removeAll(kind: MediaKind, traktId: Long): Request =
        post("$API/sync/history/remove", itemsBody(kind, traktId, emptyList(), null))

    fun addWatchlist(kind: MediaKind, traktId: Long): Request =
        post("$API/sync/watchlist", itemsBody(kind, traktId, emptyList(), null))

    fun removeWatchlist(kind: MediaKind, traktId: Long): Request =
        post("$API/sync/watchlist/remove", itemsBody(kind, traktId, emptyList(), null))

    fun rate(kind: MediaKind, traktId: Long, rating: Int): Request = post(
        "$API/sync/ratings",
        buildJsonObject {
            putJsonArray(plural(kind)) {
                addJsonObject {
                    put("rating", rating.coerceIn(1, 10))
                    putJsonObject("ids") { put("trakt", traktId) }
                }
            }
        },
    )

    fun removeRating(kind: MediaKind, traktId: Long): Request =
        post("$API/sync/ratings/remove", itemsBody(kind, traktId, emptyList(), null))

    /**
     * `/scrobble/{start|pause|stop}` with the show and its episode by number (or the movie) and the progress.
     * A stop at [WATCHED_PROGRESS] or more adds the play on Trakt's side.
     */
    fun scrobble(action: ScrobbleAction, kind: MediaKind, traktId: Long, code: Int, progress: Float): Request {
        val body = buildJsonObject {
            if (kind == MediaKind.MOVIE) {
                putJsonObject("movie") { putJsonObject("ids") { put("trakt", traktId) } }
            } else {
                putJsonObject("show") { putJsonObject("ids") { put("trakt", traktId) } }
                putJsonObject("episode") {
                    put("season", TvEpisodeCode.season(code).coerceAtLeast(1))
                    put("number", TvEpisodeCode.episode(code))
                }
            }
            put("progress", (Math.round(progress.coerceIn(0f, 100f) * 100) / 100.0))
        }
        val path = when (action) {
            ScrobbleAction.START -> "start"
            ScrobbleAction.PAUSE -> "pause"
            ScrobbleAction.STOP -> "stop"
        }
        return post("$API/scrobble/$path", body)
    }

    /** `{shows: [{ids, seasons: [{number, episodes: [{number}]}]}]}` or `{movies: [{ids}]}`. */
    fun itemsBody(kind: MediaKind, traktId: Long, codes: List<Int>, watchedAt: Long?): JsonObject = buildJsonObject {
        putJsonArray(plural(kind)) {
            addJsonObject {
                putJsonObject("ids") { put("trakt", traktId) }
                if (kind == MediaKind.MOVIE && watchedAt != null) put("watched_at", iso(watchedAt))
                if (kind != MediaKind.MOVIE && codes.isNotEmpty()) {
                    put(
                        "seasons",
                        buildJsonArray {
                            TvTrackingRules.bySeason(codes).forEach { (season, episodes) ->
                                addJsonObject {
                                    put("number", season)
                                    putJsonArray("episodes") {
                                        episodes.forEach { number ->
                                            addJsonObject {
                                                put("number", number)
                                                watchedAt?.let { put("watched_at", iso(it)) }
                                            }
                                        }
                                    }
                                }
                            }
                        },
                    )
                }
            }
        }
    }

    // endregion

    /** Trakt keeps no list status; it is worked out from history, the watchlist and whether the show ended. */
    fun status(
        kind: MediaKind,
        watchedCount: Int,
        airedCount: Int,
        ended: Boolean,
        onWatchlist: Boolean,
    ): AnimeStatus? =
        when {
            kind == MediaKind.MOVIE && watchedCount > 0 -> AnimeStatus.COMPLETED
            watchedCount > 0 && ended && watchedCount >= airedCount -> AnimeStatus.COMPLETED
            watchedCount > 0 -> AnimeStatus.WATCHING
            onWatchlist -> AnimeStatus.PLAN_TO_WATCH
            else -> null
        }

    fun entry(
        item: TraktItem?,
        traktId: Long,
        kind: MediaKind,
        status: AnimeStatus,
        progress: Int,
        total: Int,
        rating: Int?,
        updatedAt: Long,
    ) = AnimeListEntry(
        remoteId = traktId,
        libraryId = null,
        title = item?.title.orEmpty(),
        status = status,
        progress = progress,
        totalEpisodes = total,
        score = rating?.toDouble() ?: AnimeListEntry.UNKNOWN.toDouble(),
        startDate = AnimeListEntry.UNKNOWN,
        finishDate = AnimeListEntry.UNKNOWN,
        updatedAt = updatedAt,
        private = false,
        remoteUrl = item?.url ?: webUrl(kind, traktId.toString()),
        year = item?.year,
        kind = kind,
        externalIds = item?.ids.orEmpty(),
        statusDerived = true,
    )

    fun webUrl(kind: MediaKind, slug: String) = "https://trakt.tv/${plural(kind)}/$slug"

    /** The kind of a stored track from its Trakt URL. */
    fun kindOfUrl(url: String): MediaKind = if ("/movies/" in url) MediaKind.MOVIE else MediaKind.TV

    fun type(kind: MediaKind) = if (kind == MediaKind.MOVIE) "movie" else "show"

    fun plural(kind: MediaKind) = if (kind == MediaKind.MOVIE) "movies" else "shows"

    private fun kindOf(type: String): MediaKind? = when (type) {
        "show" -> MediaKind.TV
        "movie" -> MediaKind.MOVIE
        else -> null
    }

    private fun item(kind: MediaKind, obj: JsonObject): TraktItem? {
        val ids = obj["ids"] as? JsonObject ?: return null
        val trakt = ids.long("trakt") ?: return null
        val external = buildMap {
            ids.text("imdb")?.let { put("imdb", it) }
            ids.long("tmdb")?.let { put("tmdb", it.toString()) }
            ids.long("tvdb")?.let { put("tvdb", it.toString()) }
            put("trakt", trakt.toString())
        }
        return TraktItem(kind, trakt, ids.text("slug"), obj.text("title").orEmpty(), obj.int("year"), external)
    }

    private fun get(url: String): Request = Request.Builder().url(url).get().build()

    private fun post(url: String, body: JsonObject): Request =
        Request.Builder().url(url).post(body.toString().toRequestBody(jsonType)).build()

    private fun iso(millis: Long) = Instant.ofEpochMilli(millis).toString()

    fun time(value: String?): Long = value?.let {
        runCatching { OffsetDateTime.parse(it).toInstant().toEpochMilli() }.getOrNull()
    } ?: 0L

    private fun obj(body: String): JsonObject =
        runCatching { Json.parseToJsonElement(body) as? JsonObject }.getOrNull() ?: JsonObject(emptyMap())

    private fun array(body: String): List<JsonElement> =
        runCatching { Json.parseToJsonElement(body) as? JsonArray }.getOrNull().orEmpty()

    private fun JsonObject.text(key: String) = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull
    private fun JsonObject.int(key: String) = (this[key] as? JsonPrimitive)?.intOrNull
    private fun JsonObject.long(key: String) = (this[key] as? JsonPrimitive)?.longOrNull
}
