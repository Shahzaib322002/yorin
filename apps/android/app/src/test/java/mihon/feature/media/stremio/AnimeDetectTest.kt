package mihon.feature.media.stremio

import io.kotest.matchers.shouldBe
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
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import org.junit.jupiter.api.Test
import shiori.domain.media.model.MediaKind
import java.io.File

/** `contracts/fixtures/anime-detect`, as desktop and iOS check it. */
class AnimeDetectTest {

    private val fixture: JsonObject = generateSequence(File(System.getProperty("user.dir")).absoluteFile) {
        it.parentFile
    }
        .map { File(it, "contracts/fixtures/anime-detect/cases.json") }
        .first { it.isFile }
        .let { Json.parseToJsonElement(it.readText()).jsonObject }

    private fun JsonElement?.text(): String? = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.contentOrNull

    private fun title(v: JsonObject) = AnimeDetect.StremioTitle(
        imdbId = v["imdbId"].text()!!,
        movie = v["type"].text() == "movie",
        name = v["name"].text()!!,
        year = (v["year"] as? JsonPrimitive)?.intOrNull,
        genres = (v["genres"] as? JsonArray).orEmpty().mapNotNull { it.text() },
        country = v["country"].text(),
    )

    private fun run(case: JsonObject, asks: MutableList<String>): AnimeDetect.Detection {
        val t = title(case["meta"]!!.jsonObject)
        AnimeDetect.beforeLookup(t)?.let { return it }
        asks += "anizip"
        val aniZip = when (val v = case["anizip"]) {
            is JsonPrimitive -> AnimeDetect.Answer.Failed
            is JsonObject -> if (v["status"].text() == "200") {
                AnimeDetect.Answer.Found(v["body"]!!.jsonObject)
            } else {
                AnimeDetect.Answer.NotFound
            }
            else -> error("${case["name"]}: ani.zip asked but not in the case")
        }
        AnimeDetect.afterAniZip(t, aniZip)?.let { return it }
        asks += "anilist"
        val aniList = when (val v = case["anilist"]) {
            is JsonPrimitive -> AnimeDetect.Answer.Failed
            is JsonArray -> AnimeDetect.Answer.Found(v.mapNotNull { (it as? JsonObject)?.let(AnimeDetect::candidate) })
            else -> error("${case["name"]}: AniList asked but not in the case")
        }
        return AnimeDetect.afterAniList(t, aniZip == AnimeDetect.Answer.Failed, aniList)
    }

    @Test
    fun `fixture cases`() {
        for (case in fixture["cases"] as JsonArray) {
            val asks = mutableListOf<String>()
            val got = when (val d = run(case.jsonObject, asks)) {
                is AnimeDetect.Detection.Anime -> buildJsonObject {
                    put("result", "anime")
                    put("anilistId", d.ids.anilistId)
                    put("malId", d.ids.malId)
                    put("kitsuId", d.ids.kitsuId)
                    put("via", d.ids.via.key)
                    put("score", d.ids.score)
                    putJsonArray("asks") { asks.forEach { add(JsonPrimitive(it)) } }
                }
                AnimeDetect.Detection.NotAnime -> buildJsonObject {
                    put("result", "notAnime")
                    putJsonArray("asks") { asks.forEach { add(JsonPrimitive(it)) } }
                }
                AnimeDetect.Detection.Unknown -> buildJsonObject {
                    put("result", "unknown")
                    putJsonArray("asks") { asks.forEach { add(JsonPrimitive(it)) } }
                }
            }
            (case.jsonObject["name"].text() to got) shouldBe
                (case.jsonObject["name"].text() to case.jsonObject["expect"])
        }
    }

    @Test
    fun `anime outside the library is stored as anime, a library title offers Move to Anime`() {
        AnimeDetect.apply(null, favorite = false) shouldBe AnimeDetect.Apply.STORE_AS_ANIME
        AnimeDetect.apply(MediaKind.TV, favorite = false) shouldBe AnimeDetect.Apply.STORE_AS_ANIME
        AnimeDetect.apply(MediaKind.TV, favorite = true) shouldBe AnimeDetect.Apply.OFFER_MOVE
        AnimeDetect.apply(MediaKind.MOVIE, favorite = true) shouldBe AnimeDetect.Apply.OFFER_MOVE
        AnimeDetect.apply(MediaKind.ANIME, favorite = true) shouldBe AnimeDetect.Apply.NOTHING
        val ids = AnimeDetect.Ids(212888, 64340, null, AnimeDetect.Via.ANILIST, 100)
        AnimeDetect.externalIds(ids, "tt43691353") shouldBe
            listOf("anilist" to "212888", "mal" to "64340", "imdb" to "tt43691353")
    }

    @Test
    fun years() {
        for (y in fixture["years"] as JsonArray) {
            AnimeDetect.year(y.jsonObject["raw"].text()) shouldBe (y.jsonObject["year"] as? JsonPrimitive)?.intOrNull
        }
    }
}
