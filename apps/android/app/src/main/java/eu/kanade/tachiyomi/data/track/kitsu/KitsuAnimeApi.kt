package eu.kanade.tachiyomi.data.track.kitsu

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
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import shiori.domain.media.model.MediaTrack
import java.time.Instant
import java.time.OffsetDateTime

/** Kitsu's anime library entries (JSON:API) on the manga tracker's login. */
class KitsuAnimeApi(
    private val client: OkHttpClient,
    private val kitsu: Kitsu,
) : AnimeTrackerApi {

    override val trackerId: Long = AnimeTrackers.KITSU
    override val name: String = "Kitsu"
    override val isLoggedIn: Boolean get() = kitsu.isLoggedIn

    private val userId: String
        get() = kitsu.getPassword().ifBlank { throw AnimeTrackerAuthException("Not authenticated with Kitsu") }

    override suspend fun search(query: String): List<AnimeSearchResult> =
        KitsuAnimeRequests.parseSearch(get(KitsuAnimeRequests.search(query)))

    override suspend fun getEntry(remoteId: Long): AnimeListEntry? =
        KitsuAnimeRequests.parseEntries(get(KitsuAnimeRequests.entry(userId, remoteId))).firstOrNull()

    override suspend fun save(track: MediaTrack): SavedEntry {
        val libraryId = track.libraryId ?: getEntry(track.remoteId)?.libraryId
        val request = if (libraryId == null) {
            KitsuAnimeRequests.create(userId, track)
        } else {
            KitsuAnimeRequests.update(libraryId, track)
        }
        return KitsuAnimeRequests.parseSaved(get(request))
    }

    override suspend fun delete(track: MediaTrack) {
        val libraryId = track.libraryId ?: getEntry(track.remoteId)?.libraryId ?: return
        call(KitsuAnimeRequests.delete(libraryId))
    }

    private suspend fun get(request: Request): JsonObject = Json.parseToJsonElement(call(request)).jsonObject

    private suspend fun call(request: Request): String = withContext(Dispatchers.IO) {
        client.newCall(request).await().use { response ->
            if (response.code == 401) throw AnimeTrackerAuthException("Kitsu: login expired")
            if (!response.isSuccessful) throw HttpException(response.code)
            response.body.string().ifBlank { "{}" }
        }
    }
}

object KitsuAnimeRequests {
    private const val BASE = "https://kitsu.app/api/edge"
    private val jsonApi = "application/vnd.api+json".toMediaType()

    fun search(query: String): Request = Request.Builder().url(
        "$BASE/anime".toHttpUrl().newBuilder()
            .addQueryParameter("filter[text]", query)
            .addQueryParameter("page[limit]", "20")
            .build(),
    ).get().build()

    fun entry(userId: String, animeId: Long): Request = Request.Builder().url(
        "$BASE/library-entries".toHttpUrl().newBuilder()
            .addQueryParameter("filter[userId]", userId)
            .addQueryParameter("filter[animeId]", animeId.toString())
            .addQueryParameter("filter[kind]", "anime")
            .addQueryParameter("include", "anime")
            .build(),
    ).get().build()

    fun create(userId: String, track: MediaTrack): Request {
        val body = buildJsonObject {
            putJsonObject("data") {
                put("type", "libraryEntries")
                put("attributes", attributes(track))
                putJsonObject("relationships") {
                    putJsonObject("anime") {
                        putJsonObject("data") {
                            put("id", track.remoteId.toString())
                            put("type", "anime")
                        }
                    }
                    putJsonObject("user") {
                        putJsonObject("data") {
                            put("id", userId)
                            put("type", "users")
                        }
                    }
                }
            }
        }
        return Request.Builder().url("$BASE/library-entries").post(body.toString().toRequestBody(jsonApi)).build()
    }

    fun update(libraryId: Long, track: MediaTrack): Request {
        val body = buildJsonObject {
            putJsonObject("data") {
                put("type", "libraryEntries")
                put("id", libraryId.toString())
                put("attributes", attributes(track))
            }
        }
        return Request.Builder()
            .url("$BASE/library-entries/$libraryId")
            .patch(body.toString().toRequestBody(jsonApi))
            .build()
    }

    fun delete(libraryId: Long): Request = Request.Builder().url("$BASE/library-entries/$libraryId").delete().build()

    fun attributes(track: MediaTrack): JsonObject {
        val status = AnimeStatus.from(track.status) ?: AnimeStatus.WATCHING
        val rating = (track.score * 2).toInt().coerceIn(0, 20)
        return buildJsonObject {
            put("status", statusName(status))
            put("reconsuming", status == AnimeStatus.REWATCHING)
            put("progress", track.lastEpisodeSeen.toInt())
            // Kitsu's ratings are 2–20; null clears it.
            if (rating >= 2) put("ratingTwenty", rating) else put("ratingTwenty", JsonNull)
            put("private", track.private)
            put("startedAt", track.startDate.takeIf { it > 0 }?.let { Instant.ofEpochMilli(it).toString() })
            put("finishedAt", track.finishDate.takeIf { it > 0 }?.let { Instant.ofEpochMilli(it).toString() })
        }
    }

    /** REWATCHING goes out as `current` with `reconsuming`. */
    fun statusName(status: AnimeStatus): String = when (status) {
        AnimeStatus.WATCHING, AnimeStatus.REWATCHING -> "current"
        AnimeStatus.COMPLETED -> "completed"
        AnimeStatus.ON_HOLD -> "on_hold"
        AnimeStatus.DROPPED -> "dropped"
        AnimeStatus.PLAN_TO_WATCH -> "planned"
    }

    fun status(name: String?, reconsuming: Boolean): AnimeStatus = when {
        reconsuming -> AnimeStatus.REWATCHING
        name == "completed" -> AnimeStatus.COMPLETED
        name == "on_hold" -> AnimeStatus.ON_HOLD
        name == "dropped" -> AnimeStatus.DROPPED
        name == "planned" -> AnimeStatus.PLAN_TO_WATCH
        else -> AnimeStatus.WATCHING
    }

    fun parseSearch(root: JsonObject): List<AnimeSearchResult> =
        (root["data"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonObject)?.let(::anime) }

    fun parseEntries(root: JsonObject): List<AnimeListEntry> {
        val included = (root["included"] as? JsonArray).orEmpty()
            .mapNotNull { it as? JsonObject }
            .filter { it.string("type") == "anime" }
            .associateBy { it.string("id") }
        val data = when (val value = root["data"]) {
            is JsonArray -> value.mapNotNull { it as? JsonObject }
            is JsonObject -> listOf(value)
            else -> emptyList()
        }
        return data.mapNotNull { entry ->
            val animeId = (
                ((entry["relationships"] as? JsonObject)?.get("anime") as? JsonObject)
                    ?.get("data") as? JsonObject
                )?.string("id")
            val anime = included[animeId]?.let(::anime) ?: return@mapNotNull null
            val attributes = entry["attributes"] as? JsonObject ?: return@mapNotNull null
            AnimeListEntry(
                remoteId = anime.remoteId,
                libraryId = entry.string("id")?.toLongOrNull(),
                title = anime.title,
                status = status(
                    attributes.string("status"),
                    (attributes["reconsuming"] as? JsonPrimitive)?.booleanOrNull == true,
                ),
                progress = (attributes["progress"] as? JsonPrimitive)?.intOrNull ?: 0,
                totalEpisodes = anime.totalEpisodes,
                score = ((attributes["ratingTwenty"] as? JsonPrimitive)?.doubleOrNull ?: 0.0) / 2,
                startDate = attributes.string("startedAt")?.let(::instant) ?: 0,
                finishDate = attributes.string("finishedAt")?.let(::instant) ?: 0,
                updatedAt = attributes.string("updatedAt")?.let(::instant) ?: 0,
                private = (attributes["private"] as? JsonPrimitive)?.booleanOrNull ?: false,
                remoteUrl = anime.remoteUrl,
                altTitles = anime.altTitles,
                cover = anime.cover,
                year = anime.year,
            )
        }
    }

    fun parseSaved(root: JsonObject): SavedEntry {
        val data = root["data"] as? JsonObject ?: throw IllegalStateException("Kitsu: not saved")
        val attributes = data["attributes"] as? JsonObject
        return SavedEntry(
            libraryId = data.string("id")?.toLongOrNull(),
            updatedAt = attributes?.string("updatedAt")?.let(::instant) ?: 0,
        )
    }

    private fun anime(obj: JsonObject): AnimeSearchResult? {
        val id = obj.string("id")?.toLongOrNull() ?: return null
        val attributes = obj["attributes"] as? JsonObject ?: return null
        val titles = attributes["titles"] as? JsonObject
        val canonical = attributes.string("canonicalTitle")
            ?: titles?.values?.firstNotNullOfOrNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }
            ?: return null
        val alt = (
            titles?.values.orEmpty().mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content } +
                (attributes["abbreviatedTitles"] as? JsonArray).orEmpty()
                    .mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }
            ).filter { it.isNotBlank() && it != canonical }.distinct()
        return AnimeSearchResult(
            remoteId = id,
            title = canonical,
            altTitles = alt,
            cover = (attributes["posterImage"] as? JsonObject)?.let { it.string("large") ?: it.string("original") },
            totalEpisodes = (attributes["episodeCount"] as? JsonPrimitive)?.intOrNull ?: 0,
            year = attributes.string("startDate")?.take(4)?.toIntOrNull(),
            format = attributes.string("subtype"),
            remoteUrl = "https://kitsu.app/anime/${attributes.string("slug") ?: id}",
        )
    }

    private fun instant(value: String): Long =
        runCatching { OffsetDateTime.parse(value).toInstant().toEpochMilli() }.getOrDefault(0)

    private fun JsonObject.string(key: String): String? =
        (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content
}
