package mihon.feature.media.discover

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import java.time.LocalDate

/** One AniList anime as Discover, Schedule and the matcher see it. [nextAiringAtMs] is epoch milliseconds. */
@Serializable
data class CatalogMedia(
    val id: Int,
    val idMal: Long? = null,
    val romaji: String? = null,
    val english: String? = null,
    val native: String? = null,
    val userPreferred: String? = null,
    val synonyms: List<String> = emptyList(),
    val format: String? = null,
    val status: String? = null,
    val episodes: Int? = null,
    val season: String? = null,
    val seasonYear: Int? = null,
    val year: Int? = null,
    val averageScore: Int? = null,
    val popularity: Int? = null,
    val genres: List<String> = emptyList(),
    val isAdult: Boolean = false,
    val cover: String? = null,
    val color: String? = null,
    val banner: String? = null,
    val description: String? = null,
    val nextEpisode: Int? = null,
    val nextAiringAtMs: Long? = null,
) : java.io.Serializable {

    val title: String
        get() = listOf(userPreferred, romaji, english, native).firstOrNull { !it.isNullOrBlank() }.orEmpty()

    /** The English title when it reads differently from [title]. */
    val subtitle: String? get() = english?.takeIf { it.isNotBlank() && !it.equals(title, ignoreCase = true) }

    /** Every title worth matching against, main first. */
    val titles: List<String>
        get() = (listOfNotNull(romaji, english, userPreferred) + synonyms)
            .map(String::trim)
            .filter(String::isNotEmpty)
            .distinctBy(String::lowercase)

    /** The year it started, or the season's year. */
    val startYear: Int? get() = year ?: seasonYear
}

/** One episode in AniList's `airingSchedule`. */
@Serializable
data class AiringEntry(val id: Int, val episode: Int, val airingAtMs: Long, val media: CatalogMedia)

@Serializable
data class CatalogPage(val items: List<CatalogMedia>, val hasNextPage: Boolean)

enum class CatalogSort { TRENDING_DESC, POPULARITY_DESC, SCORE_DESC, START_DATE_DESC, SEARCH_MATCH }

enum class CatalogSeason { WINTER, SPRING, SUMMER, FALL }

enum class CatalogFormat { TV, TV_SHORT, MOVIE, OVA, ONA, SPECIAL }

/** A browse request: one Discover row or a See-all grid with its filters. Unset fields aren't sent. */
@Serializable
data class CatalogQuery(
    val sort: CatalogSort = CatalogSort.POPULARITY_DESC,
    val season: CatalogSeason? = null,
    val year: Int? = null,
    val format: CatalogFormat? = null,
    val genre: String? = null,
    val search: String? = null,
    val adult: Boolean = false,
) : java.io.Serializable

object AniListQueries {

    const val API_URL = "https://graphql.anilist.co/"

    private const val FIELDS =
        "id idMal title { romaji english native userPreferred } synonyms format status episodes season seasonYear " +
            "startDate { year } averageScore popularity genres isAdult coverImage { extraLarge large color } " +
            "bannerImage description(asHtml: false) nextAiringEpisode { episode airingAt }"

    private const val BROWSE =
        "query (\$page: Int, \$perPage: Int, \$sort: [MediaSort], \$season: MediaSeason, \$seasonYear: Int, " +
            "\$format: MediaFormat, \$genre: String, \$search: String, \$isAdult: Boolean) { " +
            "Page(page: \$page, perPage: \$perPage) { pageInfo { hasNextPage } " +
            "media(type: ANIME, sort: \$sort, season: \$season, seasonYear: \$seasonYear, format: \$format, " +
            "genre: \$genre, search: \$search, isAdult: \$isAdult) { $FIELDS } } }"

    private const val RECOMMENDATIONS =
        "query (\$id: Int) { Media(id: \$id, type: ANIME) { recommendations(sort: RATING_DESC, perPage: 15) " +
            "{ nodes { mediaRecommendation { $FIELDS } } } } }"

    private const val SCHEDULE =
        "query (\$page: Int, \$from: Int, \$to: Int) { Page(page: \$page, perPage: 50) { pageInfo { hasNextPage } " +
            "airingSchedules(airingAt_greater: \$from, airingAt_lesser: \$to, sort: TIME) " +
            "{ id episode airingAt media { $FIELDS } } } }"

    private const val MEDIA = "query (\$id: Int) { Media(id: \$id, type: ANIME) { $FIELDS } }"

    fun browse(query: CatalogQuery, page: Int, perPage: Int): String = body(BROWSE) {
        put("page", page)
        put("perPage", perPage)
        put("sort", buildJsonArray { add(JsonPrimitive(query.sort.name)) })
        query.season?.let { put("season", it.name) }
        query.year?.let { put("seasonYear", it) }
        query.format?.let { put("format", it.name) }
        query.genre?.let { put("genre", it) }
        query.search?.takeIf(String::isNotBlank)?.let { put("search", it) }
        // Unset means both; the adult switch is off unless the user turned it on.
        if (!query.adult) put("isAdult", false)
    }

    fun recommendations(id: Int): String = body(RECOMMENDATIONS) { put("id", id) }

    /** [fromSec] and [toSec] are epoch seconds, both exclusive as AniList treats them. */
    fun schedule(fromSec: Long, toSec: Long, page: Int): String = body(SCHEDULE) {
        put("page", page)
        put("from", fromSec)
        put("to", toSec)
    }

    fun media(id: Int): String = body(MEDIA) { put("id", id) }

    private fun body(query: String, variables: kotlinx.serialization.json.JsonObjectBuilder.() -> Unit) =
        buildJsonObject {
            put("query", query)
            put("variables", buildJsonObject(variables))
        }.toString()

    /** The AniList season a date falls in: Winter is January to March. */
    fun seasonOf(date: LocalDate): Pair<CatalogSeason, Int> {
        val season = when (date.monthValue) {
            in 1..3 -> CatalogSeason.WINTER
            in 4..6 -> CatalogSeason.SPRING
            in 7..9 -> CatalogSeason.SUMMER
            else -> CatalogSeason.FALL
        }
        return season to date.year
    }

    /** The genres AniList offers, in the order the chips show them. */
    val GENRES = listOf(
        "Action", "Adventure", "Comedy", "Drama", "Fantasy", "Romance", "Sci-Fi", "Slice of Life", "Mystery",
        "Supernatural", "Sports", "Psychological", "Thriller", "Horror", "Mecha", "Music", "Mahou Shoujo",
    )
}

/** Lenient parsing of AniList responses: anything missing or malformed is skipped, never thrown. */
object AniListParser {

    private val tags = Regex("<[^>]+>")
    private val blankLines = Regex("\n{3,}")

    fun page(body: String): CatalogPage {
        val page = data(body)?.obj("Page") ?: return CatalogPage(emptyList(), false)
        val items = (page["media"] as? JsonArray).orEmpty().mapNotNull { media(it) }
        val hasNext = page.obj("pageInfo")?.bool("hasNextPage") == true
        return CatalogPage(items, hasNext)
    }

    fun recommendations(body: String): List<CatalogMedia> {
        val nodes = data(body)?.obj("Media")?.obj("recommendations")?.get("nodes") as? JsonArray ?: return emptyList()
        return nodes.mapNotNull { (it as? JsonObject)?.get("mediaRecommendation")?.let(::media) }
    }

    /** The entries and whether AniList has another page. */
    fun schedule(body: String): Pair<List<AiringEntry>, Boolean> {
        val page = data(body)?.obj("Page") ?: return emptyList<AiringEntry>() to false
        val entries = (page["airingSchedules"] as? JsonArray).orEmpty().mapNotNull { element ->
            val item = element as? JsonObject ?: return@mapNotNull null
            val media = item["media"]?.let(::media) ?: return@mapNotNull null
            AiringEntry(
                id = item.int("id") ?: return@mapNotNull null,
                episode = item.int("episode") ?: return@mapNotNull null,
                airingAtMs = (item.long("airingAt") ?: return@mapNotNull null) * 1000,
                media = media,
            )
        }
        return entries to (page.obj("pageInfo")?.bool("hasNextPage") == true)
    }

    fun single(body: String): CatalogMedia? = data(body)?.get("Media")?.let(::media)

    fun media(element: JsonElement): CatalogMedia? {
        val item = element as? JsonObject ?: return null
        val id = item.int("id") ?: return null
        val title = item.obj("title")
        val cover = item.obj("coverImage")
        val next = item.obj("nextAiringEpisode")
        return CatalogMedia(
            id = id,
            idMal = item.long("idMal"),
            romaji = title?.string("romaji"),
            english = title?.string("english"),
            native = title?.string("native"),
            userPreferred = title?.string("userPreferred"),
            synonyms = (item["synonyms"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.text() },
            format = item.string("format"),
            status = item.string("status"),
            episodes = item.int("episodes"),
            season = item.string("season"),
            seasonYear = item.int("seasonYear"),
            year = item.obj("startDate")?.int("year"),
            averageScore = item.int("averageScore"),
            popularity = item.int("popularity"),
            genres = (item["genres"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.text() },
            isAdult = item.bool("isAdult") == true,
            cover = cover?.string("extraLarge") ?: cover?.string("large"),
            color = cover?.string("color"),
            banner = item.string("bannerImage"),
            description = item.string("description")?.let(::plainText),
            nextEpisode = next?.int("episode"),
            nextAiringAtMs = next?.long("airingAt")?.times(1000),
        )
    }

    /** AniList descriptions carry `<br>` and `<i>`; Discover shows plain text. */
    fun plainText(html: String): String = html
        .replace(Regex("(?i)<br\\s*/?>"), "\n")
        .replace(tags, "")
        .replace("&amp;", "&")
        .replace("&quot;", "\"")
        .replace("&#039;", "'")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace(blankLines, "\n\n")
        .trim()

    private fun data(body: String): JsonObject? = try {
        (Json.parseToJsonElement(body).jsonObject["data"] as? JsonObject)
    } catch (_: IllegalArgumentException) {
        null
    }

    private fun JsonObject.obj(key: String) = this[key] as? JsonObject
    private fun JsonObject.int(key: String) = (this[key] as? JsonPrimitive)?.intOrNull
    private fun JsonObject.long(key: String) = (this[key] as? JsonPrimitive)?.longOrNull
    private fun JsonObject.bool(key: String) = (this[key] as? JsonPrimitive)?.booleanOrNull
    private fun JsonObject.string(key: String) = (this[key] as? JsonPrimitive)?.text()
    private fun JsonPrimitive.text(): String? = if (this is JsonNull || !isString) null else content.ifBlank { null }
}
