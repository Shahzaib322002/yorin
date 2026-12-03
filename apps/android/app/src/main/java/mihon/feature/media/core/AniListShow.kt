package mihon.feature.media.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put

data class ShowPerson(val id: Long, val name: String, val image: String?)

/** A character with its Japanese voice actor; [role] is AniList's MAIN / SUPPORTING / BACKGROUND. */
data class ShowCharacter(val person: ShowPerson, val role: String?, val voiceActor: ShowPerson?)

/** A related AniList entry; [relation] is AniList's relation type (PREQUEL, SEQUEL, SIDE_STORY, ...). */
data class ShowRelation(
    val anilistId: Long,
    val malId: Long?,
    val relation: String,
    val type: String?,
    val title: String,
    val altTitle: String?,
    val cover: String?,
    val format: String?,
    val status: String?,
    val year: Int?,
    val episodes: Int?,
)

data class ShowTag(val name: String, val rank: Int, val spoiler: Boolean)

data class ShowLink(val site: String, val url: String)

data class ShowDate(val year: Int, val month: Int?, val day: Int?)

/** What the show page takes from AniList: header art, rating, details, cast and relations. */
data class AniListShow(
    val id: Long,
    val malId: Long?,
    val siteUrl: String?,
    val title: String,
    val englishTitle: String?,
    val nativeTitle: String?,
    val synonyms: List<String>,
    val cover: String?,
    /** AniList's cover accent, `#rrggbb`. */
    val color: String?,
    val banner: String?,
    val description: String?,
    val format: String?,
    val status: String?,
    val season: String?,
    val seasonYear: Int?,
    val episodes: Int?,
    val durationMinutes: Int?,
    val source: String?,
    val averageScore: Int?,
    val meanScore: Int?,
    val genres: List<String>,
    val tags: List<ShowTag>,
    val startDate: ShowDate?,
    val endDate: ShowDate?,
    val studios: List<String>,
    val links: List<ShowLink>,
    val characters: List<ShowCharacter>,
    val relations: List<ShowRelation>,
) {
    /** The series rating out of 10: the weighted average, else the mean. */
    val rating: Double? get() = (averageScore ?: meanScore)?.takeIf { it > 0 }?.let { it / 10.0 }
}

/** Show details from AniList's GraphQL API, looked up by AniList id, MAL id or, last, by title. */
class AniListShowClient(private val http: MediaHttp) {

    /** Null when nothing matched or the request failed. */
    suspend fun fetch(anilistId: Long?, malId: Long?, title: String?): AniListShow? {
        val variables = when {
            anilistId != null -> "id" to anilistId
            malId != null -> "idMal" to malId
            !title.isNullOrBlank() -> "search" to title
            else -> return null
        }
        val response = try {
            http.postJson(AniListAiring.API_URL, body(variables), mapOf("Accept" to "application/json"))
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: Exception) {
            return null
        }
        if (response.status != 200) return null
        return parse(response.body)
    }

    companion object {
        private const val QUERY = """
query (${'$'}id: Int, ${'$'}idMal: Int, ${'$'}search: String) {
  Media(id: ${'$'}id, idMal: ${'$'}idMal, search: ${'$'}search, type: ANIME) {
    id idMal siteUrl
    title { romaji english native }
    synonyms
    coverImage { large color }
    bannerImage
    description(asHtml: false)
    format status season seasonYear episodes duration source
    averageScore meanScore
    genres
    tags { name rank isMediaSpoiler isGeneralSpoiler }
    startDate { year month day }
    endDate { year month day }
    studios(isMain: true) { nodes { name } }
    externalLinks { site url }
    characters(sort: [ROLE, RELEVANCE, ID], perPage: 25) {
      edges {
        role
        node { id name { full } image { medium } }
        voiceActors(language: JAPANESE, sort: [RELEVANCE, ID]) { id name { full } image { medium } }
      }
    }
    relations {
      edges {
        relationType(version: 2)
        node { id idMal type format status seasonYear episodes title { romaji english } coverImage { medium } }
      }
    }
  }
}"""

        /** The order the Relations tab lists them in; anything else follows. */
        val RELATION_ORDER = listOf(
            "PREQUEL", "SEQUEL", "PARENT", "SIDE_STORY", "SPIN_OFF", "ALTERNATIVE", "SUMMARY", "COMPILATION",
            "CONTAINS", "CHARACTER", "OTHER",
        )

        fun body(variable: Pair<String, Any>): String = buildJsonObject {
            put("query", QUERY.trimIndent())
            put(
                "variables",
                buildJsonObject {
                    when (val value = variable.second) {
                        is Number -> put(variable.first, value.toLong())
                        else -> put(variable.first, value.toString())
                    }
                },
            )
        }.toString()

        fun parse(body: String): AniListShow? {
            val root = try {
                Json.parseToJsonElement(body).jsonObject
            } catch (_: IllegalArgumentException) {
                return null
            }
            val media = (root["data"] as? JsonObject)?.get("Media") as? JsonObject ?: return null
            val id = media.long("id") ?: return null
            val title = media.obj("title")
            val romaji = title?.str("romaji")
            val english = title?.str("english")
            val cover = media.obj("coverImage")
            return AniListShow(
                id = id,
                malId = media.long("idMal"),
                siteUrl = media.str("siteUrl"),
                title = romaji ?: english ?: title?.str("native").orEmpty(),
                englishTitle = english?.takeIf { it != romaji },
                nativeTitle = title?.str("native"),
                synonyms = media.strings("synonyms"),
                cover = cover?.str("large"),
                color = cover?.str("color"),
                banner = media.str("bannerImage"),
                description = media.str("description")?.let(::stripHtml),
                format = media.str("format"),
                status = media.str("status"),
                season = media.str("season"),
                seasonYear = media.int("seasonYear"),
                episodes = media.int("episodes"),
                durationMinutes = media.int("duration"),
                source = media.str("source"),
                averageScore = media.int("averageScore"),
                meanScore = media.int("meanScore"),
                genres = media.strings("genres"),
                tags = media.array("tags").mapNotNull { element ->
                    val tag = element as? JsonObject ?: return@mapNotNull null
                    val name = tag.str("name") ?: return@mapNotNull null
                    val spoiler = tag.bool("isMediaSpoiler") == true || tag.bool("isGeneralSpoiler") == true
                    ShowTag(name, tag.int("rank") ?: 0, spoiler)
                },
                startDate = media.date("startDate"),
                endDate = media.date("endDate"),
                studios = media.obj("studios")?.array("nodes").orEmpty().mapNotNull {
                    (it as? JsonObject)?.str("name")
                },
                links = media.array("externalLinks").mapNotNull { element ->
                    val link = element as? JsonObject ?: return@mapNotNull null
                    val url = link.str("url") ?: return@mapNotNull null
                    ShowLink(link.str("site") ?: url, url)
                },
                characters = media.obj("characters")?.array("edges").orEmpty().mapNotNull(::character),
                relations = media.obj("relations")?.array("edges").orEmpty().mapNotNull(::relation),
            )
        }

        private fun character(element: JsonElement): ShowCharacter? {
            val edge = element as? JsonObject ?: return null
            val person = person(edge["node"]) ?: return null
            val voice = edge.array("voiceActors").firstNotNullOfOrNull(::person)
            return ShowCharacter(person, edge.str("role"), voice)
        }

        private fun person(element: JsonElement?): ShowPerson? {
            val node = element as? JsonObject ?: return null
            val id = node.long("id") ?: return null
            val name = node.obj("name")?.str("full") ?: return null
            return ShowPerson(id, name, node.obj("image")?.str("medium"))
        }

        private fun relation(element: JsonElement): ShowRelation? {
            val edge = element as? JsonObject ?: return null
            val node = edge.obj("node") ?: return null
            val id = node.long("id") ?: return null
            val title = node.obj("title")
            val romaji = title?.str("romaji")
            val english = title?.str("english")
            return ShowRelation(
                anilistId = id,
                malId = node.long("idMal"),
                relation = edge.str("relationType") ?: "OTHER",
                type = node.str("type"),
                title = english ?: romaji ?: return null,
                altTitle = romaji?.takeIf { english != null && it != english },
                cover = node.obj("coverImage")?.str("medium"),
                format = node.str("format"),
                status = node.str("status"),
                year = node.int("seasonYear"),
                episodes = node.int("episodes"),
            )
        }

        /** Anime relations only (a source can't play the manga or a music video), in [RELATION_ORDER]. */
        fun watchable(relations: List<ShowRelation>): List<ShowRelation> = relations
            .filter { (it.type == null || it.type == "ANIME") && it.format != "MUSIC" }
            .sortedBy {
                RELATION_ORDER.indexOf(it.relation).let { index ->
                    if (index <
                        0
                    ) {
                        RELATION_ORDER.size
                    } else {
                        index
                    }
                }
            }

        /** "SIDE_STORY" → "Side story", "TV_SHORT" → "Tv short"; TV, OVA, ONA stay capitals. */
        fun humanize(raw: String?): String? {
            if (raw.isNullOrBlank()) return null
            if (raw.length <= 3) return raw
            return raw.lowercase().replace('_', ' ').replaceFirstChar { it.uppercase() }
        }

        private fun stripHtml(text: String): String = text
            .replace(Regex("<br\\s*/?>", RegexOption.IGNORE_CASE), "\n")
            .replace(Regex("<[^>]+>"), "")
            .replace(Regex("\n{3,}"), "\n\n")
            .trim()

        private fun JsonObject.obj(key: String) = this[key] as? JsonObject
        private fun JsonObject.array(key: String): List<JsonElement> = (this[key] as? JsonArray).orEmpty()
        private fun JsonObject.prim(key: String) = (this[key] as? JsonPrimitive)?.takeIf { it !is JsonNull }
        private fun JsonObject.str(key: String) = prim(key)?.contentOrNull?.takeIf { it.isNotBlank() }
        private fun JsonObject.int(key: String) = prim(key)?.intOrNull
        private fun JsonObject.long(key: String) = prim(key)?.longOrNull
        private fun JsonObject.bool(key: String) = prim(key)?.booleanOrNull
        private fun JsonObject.strings(key: String) = array(key).mapNotNull { (it as? JsonPrimitive)?.contentOrNull }
        private fun JsonObject.date(key: String): ShowDate? {
            val date = obj(key) ?: return null
            val year = date.int("year") ?: return null
            return ShowDate(year, date.int("month"), date.int("day"))
        }
    }
}
