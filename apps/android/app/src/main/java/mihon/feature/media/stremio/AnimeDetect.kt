package mihon.feature.media.stremio

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.discover.AnimeCandidate
import mihon.feature.media.discover.AnimeIdentity
import mihon.feature.media.discover.AnimeMatch
import mihon.feature.media.discover.CatalogMatchScoring
import shiori.domain.media.model.MediaKind
import java.io.File

/**
 * Whether a Stremio (Cinemeta) title is anime (`docs/stremio-anime-detect.md`; desktop `anime_detect.rs`, iOS
 * `AnimeDetect`, checked against `contracts/fixtures/anime-detect`). Three pure steps: [beforeLookup] (the genre
 * gate), [afterAniZip] (ani.zip by IMDb id, then the country gate) and [afterAniList] (AniList's title search scored
 * with [AnimeMatch]).
 */
object AnimeDetect {

    data class StremioTitle(
        val imdbId: String,
        val movie: Boolean,
        val name: String,
        val year: Int?,
        val genres: List<String>,
        /** Cinemeta's `country` ("Japan, United States"); null when unknown. */
        val country: String?,
    )

    data class AniListCandidate(
        val id: Int,
        val malId: Long? = null,
        val format: String? = null,
        val country: String? = null,
        val year: Int? = null,
        val episodes: Int? = null,
        val romaji: String? = null,
        val english: String? = null,
        val native: String? = null,
        val synonyms: List<String> = emptyList(),
    )

    enum class Via(val key: String) { ANIZIP("anizip"), ANILIST("anilist") }

    data class Ids(val anilistId: Long, val malId: Long?, val kitsuId: Long?, val via: Via, val score: Int)

    sealed interface Detection {
        data class Anime(val ids: Ids) : Detection
        data object NotAnime : Detection

        /** A lookup failed before anything was certain: not cached, asked again next time. */
        data object Unknown : Detection
    }

    /** One lookup's outcome; ani.zip's 404 is [NotFound]. */
    sealed interface Answer<out T> {
        data class Found<T>(val value: T) : Answer<T>
        data object NotFound : Answer<Nothing>
        data object Failed : Answer<Nothing>
    }

    private val ANIMATION_GENRES = setOf("animation", "anime")
    private val ANIME_COUNTRIES = setOf("japan", "china", "korea", "south korea", "taiwan", "hong kong")
    private val ANILIST_COUNTRIES = setOf("JP", "CN", "KR", "TW")

    const val ANILIST_QUERY = "query (\$search: String) { Page(perPage: 8) { media(search: \$search, type: ANIME) { " +
        "id idMal format countryOfOrigin seasonYear startDate { year } episodes title { romaji english native } " +
        "synonyms } } }"

    /** Step 1, no network: known genres without an animation genre mean live action. */
    fun beforeLookup(t: StremioTitle): Detection? {
        if (!t.imdbId.startsWith("tt")) return Detection.NotAnime
        val known = t.genres.map { it.trim().lowercase() }.filter(String::isNotEmpty)
        if (known.isNotEmpty() && known.none { it in ANIMATION_GENRES }) return Detection.NotAnime
        return null
    }

    /** ani.zip's ids from a `mappings?imdb_id=` body (an AniList id is required). */
    fun aniZipIds(body: JsonObject): Ids? {
        val mappings = body["mappings"] as? JsonObject ?: return null
        fun long(key: String): Long? = (mappings[key] as? JsonPrimitive)?.takeIf { it !is JsonNull }
            ?.let { it.longOrNull ?: it.contentOrNull?.trim()?.toLongOrNull() }?.takeIf { it > 0 }
        return Ids(
            anilistId = long("anilist_id") ?: return null,
            malId = long("mal_id"),
            kitsuId = long("kitsu_id"),
            via = Via.ANIZIP,
            score = 100,
        )
    }

    fun countryAllows(t: StremioTitle): Boolean {
        val country = t.country?.trim()?.takeIf(String::isNotEmpty) ?: return true
        return country.split(',', '/', ';').map { it.trim().lowercase() }.any { it in ANIME_COUNTRIES }
    }

    /** Step 2: the detection, or null = ask AniList. */
    fun afterAniZip(t: StremioTitle, aniZip: Answer<JsonObject>): Detection? {
        if (aniZip is Answer.Found) aniZipIds(aniZip.value)?.let { return Detection.Anime(it) }
        if (!countryAllows(t)) return Detection.NotAnime
        return null
    }

    /**
     * A series takes TV, TV_SHORT and ONA, and an OVA with more than one episode; a movie takes MOVIE, and an ONA, OVA
     * or special of one episode. An unknown episode count rules nothing out; no format at all fits both.
     */
    fun formatFits(t: StremioTitle, format: String?, episodes: Int?): Boolean {
        val f = format?.uppercase() ?: return true
        return if (t.movie) {
            f == "MOVIE" || (f in setOf("OVA", "ONA", "SPECIAL") && (episodes == null || episodes <= 1))
        } else {
            f in setOf("TV", "TV_SHORT", "ONA") || (f == "OVA" && (episodes == null || episodes > 1))
        }
    }

    /** The anime matcher with the candidate as the identity and the Stremio name, year and type as the result. */
    fun score(t: StremioTitle, c: AniListCandidate): Int = AnimeMatch.score(
        AnimeIdentity(
            anilistId = c.id,
            malId = c.malId,
            romaji = c.romaji,
            english = c.english,
            native = c.native,
            synonyms = c.synonyms,
            year = c.year,
            format = c.format,
        ),
        AnimeCandidate(url = "", title = t.name, year = t.year, type = if (t.movie) "Movie" else "TV"),
    )

    /** The best accepted candidate (ties keep AniList's order). */
    fun pickAniList(t: StremioTitle, candidates: List<AniListCandidate>): Pair<AniListCandidate, Int>? {
        var best: Pair<AniListCandidate, Int>? = null
        for (c in candidates) {
            if (!formatFits(t, c.format, c.episodes)) continue
            if (c.country?.uppercase() !in ANILIST_COUNTRIES) continue
            val s = score(t, c)
            if (s >= CatalogMatchScoring.ACCEPT && (best == null || s > best.second)) best = c to s
        }
        return best
    }

    /** Step 3. [aniZipFailed]: ani.zip couldn't be asked, so "no match" stays unknown. */
    fun afterAniList(t: StremioTitle, aniZipFailed: Boolean, aniList: Answer<List<AniListCandidate>>): Detection {
        val list = when (aniList) {
            is Answer.Found -> aniList.value
            Answer.NotFound -> emptyList()
            Answer.Failed -> return Detection.Unknown
        }
        val (c, s) = pickAniList(t, list) ?: return if (aniZipFailed) Detection.Unknown else Detection.NotAnime
        return Detection.Anime(Ids(c.id.toLong(), c.malId, null, Via.ANILIST, s))
    }

    /** AniList `Media` JSON as a candidate. */
    fun candidate(v: JsonObject): AniListCandidate? {
        fun JsonElement?.text() = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.contentOrNull?.trim()
            ?.takeIf(String::isNotEmpty)
        fun JsonElement?.int() = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.intOrNull
        val title = v["title"] as? JsonObject
        return AniListCandidate(
            id = v["id"].int() ?: return null,
            malId = (v["idMal"] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.longOrNull,
            format = v["format"].text(),
            country = v["countryOfOrigin"].text(),
            year = (v["startDate"] as? JsonObject)?.get("year").int() ?: v["seasonYear"].int(),
            episodes = v["episodes"].int(),
            romaji = title?.get("romaji").text(),
            english = title?.get("english").text(),
            native = title?.get("native").text(),
            synonyms = (v["synonyms"] as? JsonArray).orEmpty().mapNotNull { it.text() },
        )
    }

    /** The year Cinemeta gives (`"2026–"`, `"2013–2023"`). */
    fun year(raw: String?): Int? = raw?.trim()?.take(4)?.takeIf { it.length == 4 && it.all(Char::isDigit) }
        ?.toIntOrNull()

    /** How long a detection is trusted; unknown is never cached. */
    fun cacheDays(d: Detection): Int? = when (d) {
        is Detection.Anime -> 30
        Detection.NotAnime -> 1
        Detection.Unknown -> null
    }

    /** What a detected anime does to the stored title (docs/stremio-anime-detect.md section 3). */
    enum class Apply { STORE_AS_ANIME, OFFER_MOVE, NOTHING }

    fun apply(storedKind: MediaKind?, favorite: Boolean): Apply = when {
        storedKind == MediaKind.ANIME -> Apply.NOTHING
        favorite -> Apply.OFFER_MOVE
        else -> Apply.STORE_AS_ANIME
    }

    /** The external ids an anime Stremio title is stored with. */
    fun externalIds(ids: Ids, imdbId: String): List<Pair<String, String>> = listOfNotNull(
        "anilist" to ids.anilistId.toString(),
        ids.malId?.let { "mal" to it.toString() },
        ids.kitsuId?.let { "kitsu" to it.toString() },
        imdbId.takeIf { it.startsWith("tt") }?.let { "imdb" to it },
    )

    fun title(meta: StremioMeta): StremioTitle = StremioTitle(
        imdbId = meta.imdbId?.takeIf { it.startsWith("tt") } ?: meta.id.substringBefore(':'),
        movie = meta.type == "movie",
        name = meta.name,
        year = year(meta.releaseInfo),
        genres = meta.genres,
        country = meta.country,
    )

    fun title(preview: StremioMetaPreview): StremioTitle = StremioTitle(
        imdbId = preview.id.substringBefore(':'),
        movie = preview.type == "movie",
        name = preview.name,
        year = preview.year,
        genres = preview.genres,
        country = null,
    )
}

/**
 * Runs [AnimeDetect] with ani.zip and AniList, one detection at a time, caching answers on disk per IMDb id (anime 30
 * days, not anime a day).
 */
class AnimeDetector(
    private val http: MediaHttp,
    private val directory: File?,
    private val now: () -> Long = System::currentTimeMillis,
    private val timeoutMs: Long = 10_000,
) {
    private val mutex = Mutex()
    private val memory = HashMap<String, Pair<Long, AnimeDetect.Detection>>()

    /** The cached answer, null when not cached (or expired). */
    suspend fun cached(imdbId: String): AnimeDetect.Detection? {
        synchronized(memory) { memory[imdbId] }?.let { (at, d) -> if (fresh(at, d)) return d }
        val (at, d) = read(imdbId) ?: return null
        synchronized(memory) { memory[imdbId] = at to d }
        return d.takeIf { fresh(at, d) }
    }

    /** Whether a cached answer says anime (memory only: for drawing cards). */
    fun knownAnime(imdbId: String): Boolean =
        synchronized(memory) { memory[imdbId] }?.second is AnimeDetect.Detection.Anime

    suspend fun detect(t: AnimeDetect.StremioTitle): AnimeDetect.Detection {
        AnimeDetect.beforeLookup(t)?.let { return it }
        cached(t.imdbId)?.let { return it }
        return mutex.withLock {
            cached(t.imdbId)?.let { return@withLock it }
            val aniZip = aniZip(t.imdbId)
            val d = AnimeDetect.afterAniZip(t, aniZip)
                ?: AnimeDetect.afterAniList(t, aniZip == AnimeDetect.Answer.Failed, aniList(t.name))
            if (AnimeDetect.cacheDays(d) != null) {
                val at = now()
                synchronized(memory) { memory[t.imdbId] = at to d }
                write(t.imdbId, at, d)
            }
            d
        }
    }

    /**
     * Adding a Stremio title to the library: the detection when it answers within [waitMs], else null (the title is
     * saved as before) while it carries on in [scope] and [late] gets its answer.
     */
    suspend fun detectForAdd(
        t: AnimeDetect.StremioTitle,
        scope: CoroutineScope,
        waitMs: Long = ADD_WAIT_MS,
        late: suspend (AnimeDetect.Detection) -> Unit,
    ): AnimeDetect.Detection? {
        val answer = scope.async { detect(t) }
        return withTimeoutOrNull(waitMs) { answer.await() } ?: run {
            scope.launch { late(answer.await()) }
            null
        }
    }

    private val cards = Mutex()
    private var lastCard = 0L

    /** A card's check: cached answers at once, lookups one at a time and at most one per [CARD_GAP_MS]. */
    suspend fun detectForCard(t: AnimeDetect.StremioTitle): AnimeDetect.Detection {
        AnimeDetect.beforeLookup(t)?.let { return it }
        cached(t.imdbId)?.let { return it }
        return cards.withLock {
            delay((lastCard + CARD_GAP_MS - now()).coerceAtLeast(0))
            detect(t).also { lastCard = now() }
        }
    }

    private fun fresh(at: Long, d: AnimeDetect.Detection): Boolean {
        val days = AnimeDetect.cacheDays(d) ?: return false
        return now() - at < days * DAY_MS
    }

    private suspend fun aniZip(imdbId: String): AnimeDetect.Answer<JsonObject> = try {
        val response =
            withTimeoutOrNull(timeoutMs) { http.get("https://api.ani.zip/mappings?imdb_id=$imdbId", emptyMap()) }
        when {
            response == null -> AnimeDetect.Answer.Failed
            response.status == 404 -> AnimeDetect.Answer.NotFound
            response.status != 200 -> AnimeDetect.Answer.Failed
            else -> runCatching { Json.parseToJsonElement(response.body).jsonObject }.getOrNull()
                ?.let { AnimeDetect.Answer.Found(it) } ?: AnimeDetect.Answer.Failed
        }
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        AnimeDetect.Answer.Failed
    }

    private suspend fun aniList(name: String): AnimeDetect.Answer<List<AnimeDetect.AniListCandidate>> = try {
        val body = buildJsonObject {
            put("query", AnimeDetect.ANILIST_QUERY)
            putJsonObject("variables") { put("search", name) }
        }.toString()
        val response = withTimeoutOrNull(timeoutMs) {
            http.postJson("https://graphql.anilist.co", body, mapOf("Accept" to "application/json"))
        }
        val media = response?.takeIf { it.status == 200 }
            ?.let { runCatching { Json.parseToJsonElement(it.body).jsonObject }.getOrNull() }
            ?.let { ((it["data"] as? JsonObject)?.get("Page") as? JsonObject)?.get("media") as? JsonArray }
        if (media == null) {
            AnimeDetect.Answer.Failed
        } else {
            AnimeDetect.Answer.Found(media.mapNotNull { (it as? JsonObject)?.let(AnimeDetect::candidate) })
        }
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        AnimeDetect.Answer.Failed
    }

    private suspend fun read(imdbId: String): Pair<Long, AnimeDetect.Detection>? = withContext(Dispatchers.IO) {
        runCatching {
            val text =
                directory?.let { File(it, fileName(imdbId)) }?.takeIf { it.exists() }?.readText()
                    ?: return@runCatching null
            val at = text.substringBefore('\n').trim().toLong()
            val o = Json.parseToJsonElement(text.substringAfter('\n')).jsonObject
            fun long(k: String) = (o[k] as? JsonPrimitive)?.longOrNull
            val d = when ((o["result"] as? JsonPrimitive)?.contentOrNull) {
                "anime" -> AnimeDetect.Detection.Anime(
                    AnimeDetect.Ids(
                        anilistId = long("anilistId") ?: return@runCatching null,
                        malId = long("malId"),
                        kitsuId = long("kitsuId"),
                        via = AnimeDetect.Via.entries.firstOrNull {
                            it.key == (o["via"] as? JsonPrimitive)?.contentOrNull
                        } ?: AnimeDetect.Via.ANIZIP,
                        score = long("score")?.toInt() ?: 100,
                    ),
                )
                "notAnime" -> AnimeDetect.Detection.NotAnime
                else -> return@runCatching null
            }
            at to d
        }.getOrNull()
    }

    private suspend fun write(imdbId: String, at: Long, d: AnimeDetect.Detection) = withContext(Dispatchers.IO) {
        val dir = directory ?: return@withContext
        val body = when (d) {
            is AnimeDetect.Detection.Anime -> buildJsonObject {
                put("result", "anime")
                put("anilistId", d.ids.anilistId)
                d.ids.malId?.let { put("malId", it) }
                d.ids.kitsuId?.let { put("kitsuId", it) }
                put("via", d.ids.via.key)
                put("score", d.ids.score)
            }
            else -> buildJsonObject { put("result", "notAnime") }
        }
        runCatching {
            dir.mkdirs()
            File(dir, fileName(imdbId)).writeText("$at\n$body")
        }
    }

    private companion object {
        const val DAY_MS = 24 * 60 * 60 * 1000L
        const val ADD_WAIT_MS = 3_000L

        /** Bumped with the rules, so an answer the old rules cached ("not anime") is asked again. */
        const val RULES_VERSION = 2

        fun fileName(imdbId: String) = "v$RULES_VERSION-$imdbId"
        const val CARD_GAP_MS = 400L
    }
}
