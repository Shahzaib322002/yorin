package eu.kanade.tachiyomi.data.track.anilist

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
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import shiori.domain.media.model.MediaTrack
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.serialization.json.Json as JsonParser

/** AniList's anime list on the manga tracker's login (`type: ANIME`), over plain GraphQL. */
class AnilistAnimeApi(
    private val client: OkHttpClient,
    private val anilist: Anilist,
) : AnimeTrackerApi {

    override val trackerId: Long = AnimeTrackers.ANILIST
    override val name: String = "AniList"
    override val isLoggedIn: Boolean get() = anilist.isLoggedIn
    override val canImport: Boolean = true

    private val userId: Int
        get() = anilist.getUsername().toIntOrNull() ?: throw AnimeTrackerAuthException("Not authenticated with AniList")

    override suspend fun search(query: String): List<AnimeSearchResult> {
        val data = execute(AnilistAnimeRequests.search(query))
        return AnilistAnimeRequests.parseSearch(data)
    }

    override suspend fun getEntry(remoteId: Long): AnimeListEntry? {
        val data = execute(AnilistAnimeRequests.entry(userId, remoteId))
        return AnilistAnimeRequests.parseEntry(data)
    }

    override suspend fun save(track: MediaTrack): SavedEntry {
        val data = execute(AnilistAnimeRequests.save(track))
        return AnilistAnimeRequests.parseSave(data)
    }

    override suspend fun delete(track: MediaTrack) {
        val libraryId = track.libraryId ?: getEntry(track.remoteId)?.libraryId ?: return
        execute(AnilistAnimeRequests.delete(libraryId))
    }

    override suspend fun list(): List<AnimeListEntry> {
        val data = execute(AnilistAnimeRequests.list(userId))
        return AnilistAnimeRequests.parseList(data)
    }

    /** The user's manga list, for Import from trackers. */
    suspend fun mangaList(): List<AnimeListEntry> {
        val data = execute(AnilistAnimeRequests.mangaList(userId))
        return AnilistAnimeRequests.parseList(data)
    }

    private suspend fun execute(request: Request): JsonObject = withContext(Dispatchers.IO) {
        client.newCall(request).await().use { response ->
            if (response.code == 401) throw AnimeTrackerAuthException("AniList: login expired")
            val body = response.body.string()
            if (!response.isSuccessful) throw HttpException(response.code)
            val root = JsonParser.parseToJsonElement(body).jsonObject
            (root["data"] as? JsonObject) ?: throw HttpException(response.code)
        }
    }
}

/** The GraphQL documents and parsers, kept pure for tests. */
object AnilistAnimeRequests {
    private const val ENDPOINT = "https://graphql.anilist.co"
    private val jsonType = "application/json; charset=utf-8".toMediaType()

    private const val MEDIA_FIELDS =
        "id idMal title { userPreferred romaji english native } synonyms coverImage { large } episodes format " +
            "status seasonYear siteUrl"

    private const val ENTRY_FIELDS =
        "id status progress score(format: POINT_100) private updatedAt " +
            "startedAt { year month day } completedAt { year month day } media { $MEDIA_FIELDS }"

    const val SEARCH = "query (\$search: String) { Page(perPage: 25) { media(search: \$search, type: ANIME) " +
        "{ $MEDIA_FIELDS } } }"

    const val ENTRY = "query (\$userId: Int, \$mediaId: Int) { Page { mediaList(userId: \$userId, " +
        "mediaId: \$mediaId, type: ANIME) { $ENTRY_FIELDS } } }"

    const val SAVE = "mutation (\$mediaId: Int, \$status: MediaListStatus, \$progress: Int, \$scoreRaw: Int, " +
        "\$private: Boolean, \$startedAt: FuzzyDateInput, \$completedAt: FuzzyDateInput) { " +
        "SaveMediaListEntry(mediaId: \$mediaId, status: \$status, progress: \$progress, scoreRaw: \$scoreRaw, " +
        "private: \$private, startedAt: \$startedAt, completedAt: \$completedAt) { id updatedAt } }"

    const val DELETE = "mutation (\$id: Int) { DeleteMediaListEntry(id: \$id) { deleted } }"

    const val LIST = "query (\$userId: Int) { MediaListCollection(userId: \$userId, type: ANIME) " +
        "{ lists { entries { $ENTRY_FIELDS } } } }"

    /** The manga list in the same shape; its progress is chapters read. */
    val MANGA_LIST = LIST.replace("type: ANIME", "type: MANGA")

    fun search(query: String) = request(SEARCH, buildJsonObject { put("search", query) })

    fun entry(userId: Int, mediaId: Long) = request(
        ENTRY,
        buildJsonObject {
            put("userId", userId)
            put("mediaId", mediaId)
        },
    )

    fun save(track: MediaTrack, zone: ZoneId = ZoneId.systemDefault()) = request(
        SAVE,
        buildJsonObject {
            put("mediaId", track.remoteId)
            put("status", statusName(AnimeStatus.from(track.status) ?: AnimeStatus.WATCHING))
            put("progress", track.lastEpisodeSeen.toInt())
            put("scoreRaw", (track.score * 10).toInt())
            put("private", track.private)
            fuzzyDate("startedAt", track.startDate, zone)
            fuzzyDate("completedAt", track.finishDate, zone)
        },
    )

    fun delete(libraryId: Long) = request(DELETE, buildJsonObject { put("id", libraryId) })

    fun list(userId: Int) = request(LIST, buildJsonObject { put("userId", userId) })

    fun mangaList(userId: Int) = request(MANGA_LIST, buildJsonObject { put("userId", userId) })

    fun statusName(status: AnimeStatus): String = when (status) {
        AnimeStatus.WATCHING -> "CURRENT"
        AnimeStatus.PLAN_TO_WATCH -> "PLANNING"
        AnimeStatus.COMPLETED -> "COMPLETED"
        AnimeStatus.DROPPED -> "DROPPED"
        AnimeStatus.ON_HOLD -> "PAUSED"
        AnimeStatus.REWATCHING -> "REPEATING"
    }

    fun status(name: String?): AnimeStatus = when (name) {
        "PLANNING" -> AnimeStatus.PLAN_TO_WATCH
        "COMPLETED" -> AnimeStatus.COMPLETED
        "DROPPED" -> AnimeStatus.DROPPED
        "PAUSED" -> AnimeStatus.ON_HOLD
        "REPEATING" -> AnimeStatus.REWATCHING
        else -> AnimeStatus.WATCHING
    }

    fun parseSearch(data: JsonObject): List<AnimeSearchResult> =
        ((data["Page"] as? JsonObject)?.get("media") as? JsonArray).orEmpty()
            .mapNotNull { (it as? JsonObject)?.let(::searchResult) }

    fun parseEntry(data: JsonObject, zone: ZoneId = ZoneId.systemDefault()): AnimeListEntry? =
        ((data["Page"] as? JsonObject)?.get("mediaList") as? JsonArray)
            ?.firstOrNull()
            ?.let { (it as? JsonObject)?.let { entry -> listEntry(entry, zone) } }

    fun parseSave(data: JsonObject): SavedEntry {
        val saved = data["SaveMediaListEntry"] as? JsonObject ?: throw IllegalStateException("AniList: not saved")
        return SavedEntry(libraryId = saved.long("id"), updatedAt = (saved.long("updatedAt") ?: 0) * 1000)
    }

    fun parseList(data: JsonObject, zone: ZoneId = ZoneId.systemDefault()): List<AnimeListEntry> =
        ((data["MediaListCollection"] as? JsonObject)?.get("lists") as? JsonArray).orEmpty()
            .flatMap { ((it as? JsonObject)?.get("entries") as? JsonArray).orEmpty() }
            .mapNotNull { (it as? JsonObject)?.let { entry -> listEntry(entry, zone) } }
            .distinctBy { it.remoteId }

    private fun searchResult(media: JsonObject): AnimeSearchResult? {
        val id = media.long("id") ?: return null
        val titles = titles(media)
        return AnimeSearchResult(
            remoteId = id,
            title = titles.firstOrNull() ?: return null,
            altTitles = titles.drop(1),
            cover = (media["coverImage"] as? JsonObject)?.string("large"),
            totalEpisodes = media.int("episodes") ?: 0,
            year = media.int("seasonYear"),
            format = media.string("format"),
            remoteUrl = media.string("siteUrl") ?: "https://anilist.co/anime/$id",
            malId = media.long("idMal"),
        )
    }

    private fun listEntry(entry: JsonObject, zone: ZoneId): AnimeListEntry? {
        val media = entry["media"] as? JsonObject ?: return null
        val result = searchResult(media) ?: return null
        return AnimeListEntry(
            remoteId = result.remoteId,
            libraryId = entry.long("id"),
            title = result.title,
            status = status(entry.string("status")),
            progress = entry.int("progress") ?: 0,
            totalEpisodes = result.totalEpisodes,
            score = (entry["score"] as? JsonPrimitive)?.doubleOrNull?.div(10) ?: 0.0,
            startDate = fuzzyDateMillis(entry["startedAt"], zone),
            finishDate = fuzzyDateMillis(entry["completedAt"], zone),
            updatedAt = (entry.long("updatedAt") ?: 0) * 1000,
            private = (entry["private"] as? JsonPrimitive)?.booleanOrNull ?: false,
            remoteUrl = result.remoteUrl,
            altTitles = result.altTitles,
            malId = result.malId,
            cover = result.cover,
            year = result.year,
        )
    }

    private fun titles(media: JsonObject): List<String> {
        val title = media["title"] as? JsonObject
        val names = listOfNotNull(
            title?.string("userPreferred"),
            title?.string("romaji"),
            title?.string("english"),
            title?.string("native"),
        ) + (media["synonyms"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.contentOrNullString() }
        return names.filter { it.isNotBlank() }.distinct()
    }

    private fun kotlinx.serialization.json.JsonObjectBuilder.fuzzyDate(name: String, millis: Long, zone: ZoneId) {
        // All-null clears the date on AniList.
        putJsonObject(name) {
            if (millis > 0) {
                val date = Instant.ofEpochMilli(millis).atZone(zone).toLocalDate()
                put("year", date.year)
                put("month", date.monthValue)
                put("day", date.dayOfMonth)
            } else {
                put("year", JsonNull)
                put("month", JsonNull)
                put("day", JsonNull)
            }
        }
    }

    private fun fuzzyDateMillis(element: JsonElement?, zone: ZoneId): Long {
        val date = element as? JsonObject ?: return 0
        val year = date.int("year") ?: return 0
        return LocalDate.of(year, date.int("month") ?: 1, date.int("day") ?: 1)
            .atStartOfDay(zone).toInstant().toEpochMilli()
    }

    private fun request(query: String, variables: JsonObject): Request {
        val body = buildJsonObject {
            put("query", query)
            put("variables", variables)
        }
        return Request.Builder()
            .url(ENDPOINT)
            .post(body.toString().toRequestBody(jsonType))
            .header("Accept", "application/json")
            .build()
    }

    private fun JsonObject.string(key: String): String? = (this[key] as? JsonPrimitive)?.contentOrNullString()
    private fun JsonObject.int(key: String): Int? = (this[key] as? JsonPrimitive)?.intOrNull
    private fun JsonObject.long(key: String): Long? = (this[key] as? JsonPrimitive)?.longOrNull
    private fun JsonPrimitive.contentOrNullString(): String? = if (this is JsonNull || !isString) null else content
}
