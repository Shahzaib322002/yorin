package eu.kanade.tachiyomi.data.track.myanimelist

import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeSearchResult
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackerApi
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackerAuthException
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackers
import eu.kanade.tachiyomi.data.track.anime.SavedEntry
import eu.kanade.tachiyomi.network.HttpException
import eu.kanade.tachiyomi.network.await
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import okhttp3.FormBody
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import shiori.domain.media.model.MediaTrack
import java.time.Instant
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZoneId

/** MyAnimeList's anime list (`/v2/anime`) on the manga tracker's login. */
class MyAnimeListAnimeApi(
    private val client: OkHttpClient,
    private val myAnimeList: MyAnimeList,
) : AnimeTrackerApi {

    override val trackerId: Long = AnimeTrackers.MAL
    override val name: String = "MyAnimeList"
    override val isLoggedIn: Boolean get() = myAnimeList.isLoggedIn
    override val canImport: Boolean = true

    override suspend fun search(query: String): List<AnimeSearchResult> =
        MyAnimeListAnimeRequests.parseSearch(get(MyAnimeListAnimeRequests.search(query)))

    override suspend fun getEntry(remoteId: Long): AnimeListEntry? =
        MyAnimeListAnimeRequests.parseEntry(get(MyAnimeListAnimeRequests.entry(remoteId)))

    override suspend fun save(track: MediaTrack): SavedEntry {
        val body = call(MyAnimeListAnimeRequests.save(track))
        return SavedEntry(libraryId = null, updatedAt = MyAnimeListAnimeRequests.parseUpdatedAt(body))
    }

    override suspend fun delete(track: MediaTrack) {
        try {
            call(MyAnimeListAnimeRequests.delete(track.remoteId))
        } catch (e: HttpException) {
            // Already gone from the list.
            if (e.code != 404) throw e
        }
    }

    override suspend fun list(): List<AnimeListEntry> {
        val entries = mutableListOf<AnimeListEntry>()
        var url: String? = MyAnimeListAnimeRequests.list().url.toString()
        while (url != null) {
            val page = get(Request.Builder().url(url).get().build())
            entries += MyAnimeListAnimeRequests.parseList(page)
            url = ((page["paging"] as? JsonObject)?.get("next") as? JsonPrimitive)?.takeIf { it.isString }?.content
        }
        return entries
    }

    private suspend fun get(request: Request): JsonObject = Json.parseToJsonElement(call(request)).jsonObject

    private suspend fun call(request: Request): String = withContext(Dispatchers.IO) {
        client.newCall(request).await().use { response ->
            if (response.code == 401) throw AnimeTrackerAuthException("MAL: login expired")
            val body = response.body.string()
            if (!response.isSuccessful) {
                // MAL lists unapproved titles in search but refuses them in a list.
                if (body.contains("invalid_content")) throw MALTitleNotApproved()
                throw HttpException(response.code)
            }
            body
        }
    }
}

object MyAnimeListAnimeRequests {
    private const val BASE = "https://api.myanimelist.net/v2"

    private const val SEARCH_FIELDS =
        "id,title,alternative_titles,num_episodes,main_picture,start_season,media_type,status"

    private const val LIST_STATUS_FIELDS =
        "status,score,num_episodes_watched,is_rewatching,updated_at,start_date,finish_date"

    fun search(query: String): Request = Request.Builder().url(
        "$BASE/anime".toHttpUrl().newBuilder()
            // MAL answers 400 to queries over 64 characters.
            .addQueryParameter("q", query.take(64))
            .addQueryParameter("limit", "25")
            .addQueryParameter("nsfw", "true")
            .addQueryParameter("fields", SEARCH_FIELDS)
            .build(),
    ).get().build()

    fun entry(remoteId: Long): Request = Request.Builder().url(
        "$BASE/anime/$remoteId".toHttpUrl().newBuilder()
            .addQueryParameter("fields", "$SEARCH_FIELDS,my_list_status{$LIST_STATUS_FIELDS}")
            .build(),
    ).get().build()

    fun save(track: MediaTrack, zone: ZoneId = ZoneId.systemDefault()): Request {
        val status = AnimeStatus.from(track.status) ?: AnimeStatus.WATCHING
        val form = FormBody.Builder()
            .add("status", statusName(status))
            .add("is_rewatching", (status == AnimeStatus.REWATCHING).toString())
            .add("score", track.score.toInt().coerceIn(0, 10).toString())
            .add("num_watched_episodes", track.lastEpisodeSeen.toInt().toString())
            .add("start_date", isoDate(track.startDate, zone))
            .add("finish_date", isoDate(track.finishDate, zone))
            .build()
        return Request.Builder().url(listStatusUrl(track.remoteId)).patch(form).build()
    }

    fun delete(remoteId: Long): Request = Request.Builder().url(listStatusUrl(remoteId)).delete().build()

    fun list(): Request = Request.Builder().url(
        "$BASE/users/@me/animelist".toHttpUrl().newBuilder()
            .addQueryParameter("fields", "$SEARCH_FIELDS,list_status{$LIST_STATUS_FIELDS}")
            .addQueryParameter("limit", "1000")
            .addQueryParameter("nsfw", "true")
            .build(),
    ).get().build()

    private fun listStatusUrl(remoteId: Long): HttpUrl = "$BASE/anime/$remoteId/my_list_status".toHttpUrl()

    /** REWATCHING goes out as `watching` with `is_rewatching`, like the manga tracker's rereading. */
    fun statusName(status: AnimeStatus): String = when (status) {
        AnimeStatus.WATCHING, AnimeStatus.REWATCHING -> "watching"
        AnimeStatus.COMPLETED -> "completed"
        AnimeStatus.ON_HOLD -> "on_hold"
        AnimeStatus.DROPPED -> "dropped"
        AnimeStatus.PLAN_TO_WATCH -> "plan_to_watch"
    }

    fun status(name: String?, rewatching: Boolean): AnimeStatus = when {
        rewatching -> AnimeStatus.REWATCHING
        name == "completed" -> AnimeStatus.COMPLETED
        name == "on_hold" -> AnimeStatus.ON_HOLD
        name == "dropped" -> AnimeStatus.DROPPED
        name == "plan_to_watch" -> AnimeStatus.PLAN_TO_WATCH
        else -> AnimeStatus.WATCHING
    }

    fun parseSearch(root: JsonObject): List<AnimeSearchResult> =
        (root["data"] as? JsonArray).orEmpty().mapNotNull { ((it as? JsonObject)?.get("node") as? JsonObject) }
            .mapNotNull(::searchResult)

    fun parseEntry(anime: JsonObject, zone: ZoneId = ZoneId.systemDefault()): AnimeListEntry? {
        val status = anime["my_list_status"] as? JsonObject ?: return null
        return listEntry(anime, status, zone)
    }

    fun parseList(root: JsonObject, zone: ZoneId = ZoneId.systemDefault()): List<AnimeListEntry> =
        (root["data"] as? JsonArray).orEmpty().mapNotNull { item ->
            val obj = item as? JsonObject ?: return@mapNotNull null
            val node = obj["node"] as? JsonObject ?: return@mapNotNull null
            val status = obj["list_status"] as? JsonObject ?: return@mapNotNull null
            listEntry(node, status, zone)
        }

    fun parseUpdatedAt(body: String): Long = runCatching {
        Json.parseToJsonElement(body).jsonObject.string("updated_at")?.let(::isoInstant) ?: 0
    }.getOrDefault(0)

    private fun searchResult(anime: JsonObject): AnimeSearchResult? {
        val id = anime.long("id") ?: return null
        val title = anime.string("title") ?: return null
        val alt = anime["alternative_titles"] as? JsonObject
        return AnimeSearchResult(
            remoteId = id,
            title = title,
            altTitles = (
                listOfNotNull(alt?.string("en"), alt?.string("ja")) +
                    (alt?.get("synonyms") as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.content }
                ).filter { it.isNotBlank() && it != title }.distinct(),
            cover = (anime["main_picture"] as? JsonObject)?.let { it.string("large") ?: it.string("medium") },
            totalEpisodes = anime.int("num_episodes") ?: 0,
            year = (anime["start_season"] as? JsonObject)?.int("year"),
            format = anime.string("media_type"),
            remoteUrl = "https://myanimelist.net/anime/$id",
            malId = id,
        )
    }

    private fun listEntry(anime: JsonObject, status: JsonObject, zone: ZoneId): AnimeListEntry? {
        val result = searchResult(anime) ?: return null
        return AnimeListEntry(
            remoteId = result.remoteId,
            libraryId = null,
            title = result.title,
            status = status(
                status.string("status"),
                (status["is_rewatching"] as? JsonPrimitive)?.booleanOrNull == true,
            ),
            progress = status.int("num_episodes_watched") ?: 0,
            totalEpisodes = result.totalEpisodes,
            score = (status["score"] as? JsonPrimitive)?.doubleOrNull ?: 0.0,
            startDate = status.string("start_date")?.let { parseDate(it, zone) } ?: 0,
            finishDate = status.string("finish_date")?.let { parseDate(it, zone) } ?: 0,
            updatedAt = status.string("updated_at")?.let(::isoInstant) ?: 0,
            private = false,
            remoteUrl = result.remoteUrl,
            altTitles = result.altTitles,
            malId = result.remoteId,
            cover = result.cover,
            year = result.year,
        )
    }

    /** An empty value clears the date on MAL. */
    fun isoDate(millis: Long, zone: ZoneId): String =
        if (millis <= 0) "" else Instant.ofEpochMilli(millis).atZone(zone).toLocalDate().toString()

    /** `yyyy-MM-dd`, `yyyy-MM` or `yyyy`. */
    fun parseDate(value: String, zone: ZoneId): Long {
        val parts = value.split('-').mapNotNull { it.toIntOrNull() }
        val year = parts.getOrNull(0) ?: return 0
        return LocalDate.of(year, parts.getOrNull(1) ?: 1, parts.getOrNull(2) ?: 1)
            .atStartOfDay(zone).toInstant().toEpochMilli()
    }

    private fun isoInstant(value: String): Long =
        runCatching { OffsetDateTime.parse(value).toInstant().toEpochMilli() }.getOrDefault(0)

    private fun JsonObject.string(key: String): String? =
        (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content
    private fun JsonObject.int(key: String): Int? = (this[key] as? JsonPrimitive)?.intOrNull
    private fun JsonObject.long(key: String): Long? = (this[key] as? JsonPrimitive)?.longOrNull
}
