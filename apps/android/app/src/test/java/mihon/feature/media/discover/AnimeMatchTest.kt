package mihon.feature.media.discover

import io.kotest.matchers.shouldBe
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Test
import java.io.File

/** `contracts/fixtures/anime-match` against its answer key, as desktop and iOS check it. */
class AnimeMatchTest {

    private val root: File = generateSequence(File(System.getProperty("user.dir")).absoluteFile) { it.parentFile }
        .map { File(it, "contracts/fixtures/anime-match") }
        .first { it.isDirectory }

    private fun fixture(name: String): JsonObject = Json.parseToJsonElement(File(root, name).readText()).jsonObject

    private fun JsonElement?.text(): String? = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.contentOrNull

    private fun JsonElement?.int(): Int? = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.intOrNull

    private fun identity(v: JsonObject) = AnimeIdentity(
        anilistId = v["anilistId"].int() ?: 0,
        malId = (v["malId"] as? JsonPrimitive)?.longOrNull,
        romaji = v["romaji"].text(),
        english = v["english"].text(),
        native = v["native"].text(),
        synonyms = (v["synonyms"] as? JsonArray).orEmpty().mapNotNull { it.text() },
        year = v["year"].int(),
        format = v["format"].text(),
        episodes = v["episodes"].int(),
    )

    private fun candidate(v: JsonObject) = AnimeCandidate(
        url = v["url"].text().orEmpty(),
        title = v["title"].text().orEmpty(),
        englishTitle = v["englishTitle"].text(),
        year = v["year"].text()?.take(4)?.toIntOrNull(),
        type = v["type"].text(),
        episodes = v["episodes"].int(),
    )

    @Test
    fun `cases match the answer key`() = runTest {
        val cases = fixture("cases.json")
        val key = fixture("answers.json")
        val answers = key["cases"]!!.jsonObject
        val list = cases["cases"]!!.jsonArray.map { it.jsonObject }
        list.size shouldBe answers.size
        for (case in list) {
            val name = case["name"].text()!!
            val identity = identity(case["identity"]!!.jsonObject)
            val candidates = case["candidates"]!!.jsonArray.map { candidate(it.jsonObject) }
            val malIds = case["malIds"]!!.jsonObject
            val asked = mutableListOf<String>()
            val pick = AnimeMatch.pick(identity, candidates) {
                asked += it.url
                (malIds[it.url] as? JsonPrimitive)?.longOrNull
            }
            val got = buildJsonObject {
                put(
                    "ranked",
                    buildJsonArray {
                        AnimeMatch.rank(identity, candidates).forEach { (c, s) ->
                            add(
                                buildJsonArray {
                                    add(JsonPrimitive(c.url))
                                    add(JsonPrimitive(s))
                                },
                            )
                        }
                    },
                )
                put("malAsked", buildJsonArray { asked.forEach { add(JsonPrimitive(it)) } })
                put(
                    "pick",
                    pick?.let {
                        buildJsonObject {
                            put("score", it.score)
                            put("url", it.candidate.url)
                            put("verified", it.verified)
                        }
                    } ?: JsonNull,
                )
            }
            Pair(name, got) shouldBe Pair(name, answers[name])
        }
        val queries = key["queries"]!!.jsonObject
        for (q in cases["queries"]!!.jsonArray.map { it.jsonObject }) {
            val name = q["name"].text()!!
            val max = q["max"]!!.jsonPrimitive.int()!!
            Pair(name, identity(q["identity"]!!.jsonObject).queries(max)) shouldBe
                Pair(name, queries[name]!!.jsonArray.map { it.text() })
        }
    }

    private val frieren =
        CatalogMedia(id = 154587, romaji = "Sousou no Frieren", english = "Frieren: Beyond Journey's End")

    @Test
    fun `AniList identifies the title, or says why the source's search is shown`() = runTest {
        val titles = listOf("Frieren: Beyond Journey's End")
        AnimeLookup.resolve(154587, titles, { frieren }, { error("not searched") }) shouldBe
            AnimeLookup.Found(frieren)
        AnimeLookup.resolve(null, titles, { error("no id") }, { listOf(frieren) }) shouldBe AnimeLookup.Found(frieren)
        AnimeLookup.resolve(154587, titles, { throw java.io.IOException("offline") }, { listOf(frieren) }) shouldBe
            AnimeLookup.Unavailable
        AnimeLookup.resolve(null, titles, { null }, { throw java.io.IOException("offline") }) shouldBe
            AnimeLookup.Unavailable
        AnimeLookup.resolve(null, listOf("Monster"), { null }, { listOf(frieren) }) shouldBe AnimeLookup.Unknown
        AnimeLookup.resolve(null, emptyList(), { null }, { listOf(frieren) }) shouldBe AnimeLookup.Unknown
    }
}
