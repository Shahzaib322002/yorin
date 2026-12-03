package mihon.feature.titles

import kotlinx.coroutines.delay
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import mihon.feature.media.core.MediaHttp
import java.io.IOException

/** AniList or MyAnimeList answered 429; the pass stops and the rest wait for the next one. */
class TitleAliasRateLimited : IOException("Rate limited")

/**
 * The lookups behind English titles: AniList by id and by search, batched with GraphQL aliases, and MyAnimeList's
 * `alternative_titles`. Requests go one at a time, AniList's [aniListGapMs] apart and MyAnimeList's [malGapMs].
 */
class TitleAliasFetcher(
    private val http: MediaHttp,
    private val json: Json,
    private val malClientId: String,
    private val now: () -> Long = System::currentTimeMillis,
    private val sleep: suspend (Long) -> Unit = { delay(it) },
    private val aniListGapMs: Long = 2_500,
    private val malGapMs: Long = 1_000,
) {
    private var aniListNextAt = 0L
    private var malNextAt = 0L

    /** AniList entries by id; ids AniList doesn't know are left out. */
    suspend fun aniListByIds(ids: List<Pair<Long, TitleKind>>): Map<Long, TitleAliasRules.Candidate> {
        if (ids.isEmpty()) return emptyMap()
        val fields = ids.mapIndexed { i, (id, kind) -> "a$i: Media(id: $id, type: ${kind.aniListType}) { ...f }" }
        val data = aniList("query { ${fields.joinToString(" ")} } $FRAGMENT", buildJsonObject {})
        return ids.indices.mapNotNull { i -> (data["a$i"] as? JsonObject)?.let(::candidate) }.associateBy { it.id }
    }

    /** AniList's first [SEARCH_RESULTS] results for each title, same kind (manga without novels). */
    suspend fun aniListSearch(titles: List<Pair<String, TitleKind>>): List<List<TitleAliasRules.Candidate>> {
        if (titles.isEmpty()) return emptyList()
        val params = titles.indices.joinToString(", ") { "\$s$it: String" }
        val fields = titles.mapIndexed { i, (_, kind) ->
            val format = if (kind == TitleKind.MANGA) ", format_not_in: [NOVEL]" else ""
            "s$i: Page(perPage: $SEARCH_RESULTS) { media(search: \$s$i, type: ${kind.aniListType}$format) { ...f } }"
        }
        val variables = buildJsonObject { titles.forEachIndexed { i, (title, _) -> put("s$i", title) } }
        val data = aniList("query ($params) { ${fields.joinToString(" ")} } $FRAGMENT", variables)
        return titles.indices.map { i ->
            val media = (data["s$i"] as? JsonObject)?.get("media") as? JsonArray
            media.orEmpty().mapNotNull { (it as? JsonObject)?.let(::candidate) }
        }
    }

    /** MyAnimeList's English title; null when it has none, and [NotFound] when the entry is gone. */
    suspend fun malEnglish(id: Long, kind: TitleKind): MalResult {
        wait(malNextAt).also { malNextAt = now() + malGapMs }
        val url = "https://api.myanimelist.net/v2/${kind.value}/$id?fields=alternative_titles"
        val response = http.get(url, mapOf("X-MAL-CLIENT-ID" to malClientId))
        return when (response.status) {
            200 -> {
                val root = json.parseToJsonElement(response.body).jsonObject
                val alt = root["alternative_titles"] as? JsonObject
                MalResult.Found(TitleAliasRules.cleaned(alt?.get("en")?.jsonPrimitive?.contentOrNull))
            }
            404 -> MalResult.NotFound
            429 -> throw TitleAliasRateLimited()
            else -> throw IOException("MyAnimeList HTTP ${response.status}")
        }
    }

    sealed interface MalResult {
        data class Found(val english: String?) : MalResult
        data object NotFound : MalResult
    }

    private suspend fun aniList(query: String, variables: JsonObject): JsonObject {
        wait(aniListNextAt).also { aniListNextAt = now() + aniListGapMs }
        val body = buildJsonObject {
            put("query", query)
            put("variables", variables)
        }.toString()
        val response = http.postJson(API_URL, body, mapOf("Accept" to "application/json"))
        if (response.status == 429) throw TitleAliasRateLimited()
        // A batch with an unknown id answers 404 with the other aliases still filled in
        if (response.status != 200 && response.status != 404) throw IOException("AniList HTTP ${response.status}")
        val root = runCatching { json.parseToJsonElement(response.body).jsonObject }.getOrNull()
        return root?.get("data") as? JsonObject
            ?: if (response.status == 404) JsonObject(emptyMap()) else throw IOException("AniList sent no data")
    }

    private suspend fun wait(nextAt: Long) {
        val wait = nextAt - now()
        if (wait > 0) sleep(wait)
    }

    private fun candidate(media: JsonObject): TitleAliasRules.Candidate? {
        val id = media["id"]?.jsonPrimitive?.longOrNull ?: return null
        val kind = when (media["type"]?.jsonPrimitive?.contentOrNull) {
            "MANGA" -> TitleKind.MANGA
            "ANIME" -> TitleKind.ANIME
            else -> return null
        }
        val title = media["title"] as? JsonObject
        fun name(key: String) = title?.get(key)?.jsonPrimitive?.contentOrNull
        val synonyms = (media["synonyms"] as? JsonArray).orEmpty().mapNotNull { it.jsonPrimitive.contentOrNull }
        return TitleAliasRules.Candidate(id, kind, name("romaji"), name("native"), name("english"), synonyms)
    }

    private val TitleKind.aniListType get() = if (this == TitleKind.MANGA) "MANGA" else "ANIME"

    companion object {
        const val API_URL = "https://graphql.anilist.co"
        const val ID_BATCH = 25
        const val SEARCH_BATCH = 10
        const val SEARCH_RESULTS = 10
        private const val FRAGMENT = "fragment f on Media { id type title { english romaji native } synonyms }"
    }
}
