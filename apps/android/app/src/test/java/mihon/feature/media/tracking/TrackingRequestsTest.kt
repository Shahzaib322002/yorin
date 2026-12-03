package mihon.feature.media.tracking

import eu.kanade.tachiyomi.data.track.anilist.AnilistAnimeRequests
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.data.track.kitsu.KitsuAnimeRequests
import eu.kanade.tachiyomi.data.track.myanimelist.MyAnimeListAnimeRequests
import io.kotest.matchers.shouldBe
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.FormBody
import okhttp3.Request
import okio.Buffer
import org.junit.jupiter.api.Test
import shiori.domain.media.model.MediaTrack
import java.time.LocalDate
import java.time.ZoneOffset

class TrackingRequestsTest {

    private val utc = ZoneOffset.UTC
    private val start = LocalDate.of(2026, 11, 2).atStartOfDay(utc).toInstant().toEpochMilli()

    private val track = MediaTrack(
        id = 1, mediaId = 42, trackerId = 2, remoteId = 154587, libraryId = 99, title = "Frieren",
        lastEpisodeSeen = 5.0, totalEpisodes = 28, status = AnimeStatus.WATCHING.value, score = 8.0,
        remoteUrl = "", startDate = start, finishDate = 0, private = false,
    )

    private fun Request.json(): JsonObject = Json.parseToJsonElement(Buffer().also { body!!.writeTo(it) }.readUtf8())
        .jsonObject

    @Test
    fun `anilist saves an anime list entry with the raw score and fuzzy dates`() {
        val request = AnilistAnimeRequests.save(track, utc)
        request.url.toString() shouldBe "https://graphql.anilist.co/"
        request.method shouldBe "POST"
        val body = request.json()
        body["query"]!!.jsonPrimitive.content shouldBe AnilistAnimeRequests.SAVE
        val variables = body["variables"]!!.jsonObject
        variables["mediaId"]!!.jsonPrimitive.content shouldBe "154587"
        variables["status"]!!.jsonPrimitive.content shouldBe "CURRENT"
        variables["progress"]!!.jsonPrimitive.content shouldBe "5"
        variables["scoreRaw"]!!.jsonPrimitive.content shouldBe "80"
        variables["startedAt"]!!.jsonObject["day"]!!.jsonPrimitive.content shouldBe "2"
        variables["completedAt"]!!.jsonObject["year"]!!.jsonPrimitive.content shouldBe "null"
    }

    @Test
    fun `anilist queries are anime typed and statuses map both ways`() {
        AnilistAnimeRequests.SEARCH.contains("type: ANIME") shouldBe true
        AnilistAnimeRequests.ENTRY.contains("type: ANIME") shouldBe true
        AnilistAnimeRequests.LIST.contains("type: ANIME") shouldBe true
        AnilistAnimeRequests.DELETE.contains("DeleteMediaListEntry") shouldBe true
        val names = AnimeStatus.entries.map(AnilistAnimeRequests::statusName)
        names shouldBe listOf("CURRENT", "COMPLETED", "PAUSED", "DROPPED", "PLANNING", "REPEATING")
        AnimeStatus.entries.forEach { AnilistAnimeRequests.status(AnilistAnimeRequests.statusName(it)) shouldBe it }
    }

    @Test
    fun `anilist parses an entry`() {
        val data = Json.parseToJsonElement(
            """{"Page":{"mediaList":[{"id":7,"status":"REPEATING","progress":3,"score":85,"private":false,
            "updatedAt":1700000000,"startedAt":{"year":2024,"month":1,"day":5},"completedAt":{"year":null},
            "media":{"id":1,"idMal":2,"title":{"userPreferred":"Frieren","english":"Frieren: Beyond"},
            "synonyms":[],"episodes":28,"siteUrl":"https://anilist.co/anime/1"}}]}}""",
        ).jsonObject
        val entry = AnilistAnimeRequests.parseEntry(data, utc)!!
        entry.libraryId shouldBe 7
        entry.status shouldBe AnimeStatus.REWATCHING
        entry.score shouldBe 8.5
        entry.updatedAt shouldBe 1_700_000_000_000
        entry.finishDate shouldBe 0
        entry.malId shouldBe 2
        entry.altTitles shouldBe listOf("Frieren: Beyond")
    }

    @Test
    fun `mal patches my_list_status with episode fields`() {
        val request = MyAnimeListAnimeRequests.save(
            track.copy(trackerId = 1, status = AnimeStatus.REWATCHING.value),
            utc,
        )
        request.method shouldBe "PATCH"
        request.url.toString() shouldBe "https://api.myanimelist.net/v2/anime/154587/my_list_status"
        val form = request.body as FormBody
        val fields = (0 until form.size).associate { form.name(it) to form.value(it) }
        fields shouldBe mapOf(
            "status" to "watching",
            "is_rewatching" to "true",
            "score" to "8",
            "num_watched_episodes" to "5",
            "start_date" to "2026-11-02",
            "finish_date" to "",
        )
    }

    @Test
    fun `mal reads a list status`() {
        val anime = Json.parseToJsonElement(
            """{"id":5,"title":"Frieren","num_episodes":28,"my_list_status":{"status":"completed","score":9,
            "num_episodes_watched":28,"is_rewatching":false,"updated_at":"2026-11-01T10:00:00+00:00",
            "start_date":"2026-10","finish_date":"2026-11-01"}}""",
        ).jsonObject
        val entry = MyAnimeListAnimeRequests.parseEntry(anime, utc)!!
        entry.status shouldBe AnimeStatus.COMPLETED
        entry.progress shouldBe 28
        entry.startDate shouldBe LocalDate.of(2026, 10, 1).atStartOfDay(utc).toInstant().toEpochMilli()
        entry.updatedAt shouldBe LocalDate.of(2026, 11, 1).atStartOfDay(utc).toInstant().toEpochMilli() + 36_000_000
        MyAnimeListAnimeRequests.parseEntry(Json.parseToJsonElement("""{"id":5,"title":"x"}""").jsonObject) shouldBe
            null
        MyAnimeListAnimeRequests.search("a".repeat(80)).url.queryParameter("q")!!.length shouldBe 64
    }

    @Test
    fun `kitsu creates and updates anime library entries`() {
        val create = KitsuAnimeRequests.create("77", track.copy(trackerId = 3, score = 7.5)).json()["data"]!!.jsonObject
        create["type"]!!.jsonPrimitive.content shouldBe "libraryEntries"
        val attributes = create["attributes"]!!.jsonObject
        attributes["status"]!!.jsonPrimitive.content shouldBe "current"
        attributes["progress"]!!.jsonPrimitive.content shouldBe "5"
        attributes["ratingTwenty"]!!.jsonPrimitive.content shouldBe "15"
        val relationships = create["relationships"]!!.jsonObject
        relationships["anime"]!!.jsonObject["data"]!!.jsonObject["id"]!!.jsonPrimitive.content shouldBe "154587"
        relationships["user"]!!.jsonObject["data"]!!.jsonObject["id"]!!.jsonPrimitive.content shouldBe "77"

        val update = KitsuAnimeRequests.update(99, track.copy(score = 0.0, status = AnimeStatus.PLAN_TO_WATCH.value))
        update.method shouldBe "PATCH"
        update.url.toString() shouldBe "https://kitsu.app/api/edge/library-entries/99"
        val updated = update.json()["data"]!!.jsonObject["attributes"]!!.jsonObject
        updated["status"]!!.jsonPrimitive.content shouldBe "planned"
        updated["ratingTwenty"]!!.jsonPrimitive.content shouldBe "null"
        KitsuAnimeRequests.entry("77", 1).url.queryParameter("filter[kind]") shouldBe "anime"
    }

    @Test
    fun `kitsu parses entries with the included anime`() {
        val root = Json.parseToJsonElement(
            """{"data":[{"id":"12","type":"libraryEntries","attributes":{"status":"current","reconsuming":true,
            "progress":4,"ratingTwenty":16,"updatedAt":"2026-11-01T00:00:00.000Z"},
            "relationships":{"anime":{"data":{"id":"9","type":"anime"}}}}],
            "included":[{"id":"9","type":"anime","attributes":{"canonicalTitle":"Frieren","episodeCount":28,
            "slug":"frieren","titles":{"en":"Frieren"}}}]}""",
        ).jsonObject
        val entry = KitsuAnimeRequests.parseEntries(root).single()
        entry.libraryId shouldBe 12
        entry.remoteId shouldBe 9
        entry.status shouldBe AnimeStatus.REWATCHING
        entry.score shouldBe 8.0
        entry.remoteUrl shouldBe "https://kitsu.app/anime/frieren"
    }

    @Test
    fun `ani zip mappings give the tracker ids`() {
        AniZipIds.parse("""{"mappings":{"mal_id":52991,"anilist_id":154587,"kitsu_id":"46474"}}""") shouldBe
            mapOf(1L to 52991L, 2L to 154587L, 3L to 46474L)
        AniZipIds.parse("not json") shouldBe emptyMap()
    }
}
