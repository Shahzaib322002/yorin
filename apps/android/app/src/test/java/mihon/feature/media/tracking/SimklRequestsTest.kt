package mihon.feature.media.tracking

import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.data.track.anime.ScrobbleAction
import eu.kanade.tachiyomi.data.track.simkl.SimklDeviceCode
import eu.kanade.tachiyomi.data.track.simkl.SimklRequests
import eu.kanade.tachiyomi.data.track.simkl.SimklSynced
import io.kotest.assertions.throwables.shouldThrow
import io.kotest.matchers.shouldBe
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.Request
import okio.Buffer
import org.junit.jupiter.api.Test
import shiori.domain.media.model.MediaKind

class SimklRequestsTest {

    private fun Request.parsed(): JsonElement = Json.parseToJsonElement(Buffer().also { body!!.writeTo(it) }.readUtf8())

    private fun Request.json(): JsonObject = parsed().jsonObject

    private fun JsonObject.str(key: String) = this[key]!!.jsonPrimitive.content

    @Test
    fun `device code request uses oauth2 and the prefilled link`() {
        val request = SimklRequests.deviceCode("cid")
        request.method shouldBe "POST"
        request.url.encodedPath shouldBe "/oauth2/device"
        request.json().str("client_id") shouldBe "cid"
        val code = SimklRequests.parseDeviceCode(
            """{"device_code":"dev","user_code":"ZGAP-KDGG","verification_uri":"https://simkl.com/pin",
                "verification_uri_complete":"https://simkl.com/pin?user_code=ZGAP-KDGG","expires_in":900,"interval":5}""",
        )
        code shouldBe SimklDeviceCode("dev", "ZGAP-KDGG", "https://simkl.com/pin?user_code=ZGAP-KDGG", 900, 5)
        SimklRequests.parseDeviceCode("""{"device_code":"d","user_code":"AB"}""").verificationUrl shouldBe
            "https://simkl.com/pin"
        shouldThrow<IllegalStateException> {
            SimklRequests.parseDeviceCode("""{"error":"unauthorized_client","message":"no"}""")
        }
    }

    @Test
    fun `device poll request and results`() {
        val request = SimklRequests.pollToken("cid", "dev")
        request.method shouldBe "POST"
        request.url.encodedPath shouldBe "/oauth2/token"
        val body = request.json()
        body.str("client_id") shouldBe "cid"
        body.str("grant_type") shouldBe "urn:ietf:params:oauth:grant-type:device_code"
        body.str("device_code") shouldBe "dev"
        SimklRequests.parsePoll("""{"access_token":"tok","token_type":"bearer","scope":"public"}""") shouldBe
            SimklRequests.PollResult.Token("tok")
        SimklRequests.parsePoll("""{"error":"authorization_pending","error_description":"wait"}""", 400) shouldBe
            SimklRequests.PollResult.Pending
        SimklRequests.parsePoll("""{"error":"slow_down"}""", 400) shouldBe SimklRequests.PollResult.SlowDown
        SimklRequests.parsePoll("""{"error":"expired_token"}""", 400) shouldBe SimklRequests.PollResult.Expired
        SimklRequests.parsePoll("""{"error":"access_denied"}""", 400) shouldBe SimklRequests.PollResult.Denied
        shouldThrow<IllegalStateException> { SimklRequests.parsePoll("""{"error":"invalid_client"}""", 400) }
    }

    @Test
    fun `watched lookup sends every id and parses per-episode state`() {
        val request = SimklRequests.watched(mapOf("imdb" to "tt0944947", "tmdb" to "1399"), episodes = true)
        request.url.query shouldBe "extended=episodes"
        val ids = request.parsed().jsonArray.single().jsonObject["ids"]!!.jsonObject
        ids.str("imdb") shouldBe "tt0944947"
        ids["tmdb"]!!.jsonPrimitive.content shouldBe "1399"
        val body = """[{"result":true,"simkl":17465,"list":"watching","last_watched_at":"2026-11-01T10:00:00Z",
            "episodes_to_be_aired":0,"episodes_total":3,
            "seasons":[{"number":1,"episodes":[{"number":1,"watched":true,"aired":true},
              {"number":2,"watched":true,"aired":true}]},
              {"number":2,"episodes":[{"number":1,"watched":false,"aired":true}]}]}]"""
        val watched = SimklRequests.parseWatched(body, MediaKind.TV)!!
        watched.simklId shouldBe 17465
        watched.aired shouldBe listOf(1001, 1002, 2001)
        watched.watched shouldBe setOf(1001, 1002)
        val entry = SimklRequests.entry(watched, MediaKind.TV, "GoT")!!
        entry.status shouldBe AnimeStatus.WATCHING
        entry.progress shouldBe 1002
        entry.totalEpisodes shouldBe 2001
        entry.remoteUrl shouldBe "https://simkl.com/tv/17465"
        SimklRequests.parseWatched("""[{"result":"not_found"}]""", MediaKind.TV) shouldBe null
    }

    @Test
    fun `history bodies for TV seasons, anime numbers and movies`() {
        val tv = SimklRequests.addHistory(MediaKind.TV, 1, listOf(1001, 1002, 2001), null, null).json()
        val show = tv["shows"]!!.jsonArray.single().jsonObject
        show["ids"]!!.jsonObject.str("simkl") shouldBe "1"
        show["seasons"]!!.jsonArray.map { it.jsonObject.str("number") } shouldBe listOf("1", "2")
        val anime = SimklRequests.addHistory(MediaKind.ANIME, 2, listOf(3, 4), "watching", null).json()
        val a = anime["shows"]!!.jsonArray.single().jsonObject
        a["episodes"]!!.jsonArray.map { it.jsonObject.str("number") } shouldBe listOf("3", "4")
        a.str("status") shouldBe "watching"
        val movie = SimklRequests.removeHistory(MediaKind.MOVIE, 3, emptyList()).json()
        movie["movies"]!!.jsonArray.single().jsonObject.containsKey("seasons") shouldBe false
    }

    @Test
    fun `lists, ratings and scrobbles`() {
        val list = SimklRequests.addToList(MediaKind.TV, 9, "hold").json()["shows"]!!.jsonArray.single().jsonObject
        list.str("to") shouldBe "hold"
        SimklRequests.listName(AnimeStatus.ON_HOLD, MediaKind.TV) shouldBe "hold"
        SimklRequests.listName(AnimeStatus.WATCHING, MediaKind.MOVIE) shouldBe "plantowatch"
        SimklRequests.listName(AnimeStatus.REWATCHING, MediaKind.TV) shouldBe "watching"
        AnimeStatus.entries.filter { it != AnimeStatus.REWATCHING }.forEach {
            SimklRequests.status(SimklRequests.listName(it, MediaKind.TV)) shouldBe it
        }
        SimklRequests.rate(
            MediaKind.MOVIE,
            9,
            8,
        ).json()["movies"]!!.jsonArray.single().jsonObject.str("rating") shouldBe
            "8"
        val anime = SimklRequests.scrobble(ScrobbleAction.START, MediaKind.ANIME, 5, 12, 3f).json()
        anime.containsKey("anime") shouldBe true
        anime["episode"]!!.jsonObject.str("number") shouldBe "12"
        anime["episode"]!!.jsonObject.containsKey("season") shouldBe false
        val tv = SimklRequests.scrobble(ScrobbleAction.PAUSE, MediaKind.TV, 5, 3004, 50f)
        tv.url.encodedPath shouldBe "/scrobble/pause"
        tv.json()["episode"]!!.jsonObject.str("season") shouldBe "3"
        SimklRequests.kindOfUrl("https://simkl.com/anime/5") shouldBe MediaKind.ANIME
        SimklRequests.kindOfUrl("https://simkl.com/movies/5") shouldBe MediaKind.MOVIE
    }

    @Test
    fun `all-items import keeps external ids`() {
        val body = """{"shows":[{"status":"watching","user_rating":7,"watched_episodes_count":4,
            "show":{"title":"Severance","year":2022,"ids":{"simkl":123,"imdb":"tt11280740","tmdb":"95396"}}}]}"""
        val entry = SimklRequests.parseAllItems(body, MediaKind.TV).single()
        entry.remoteId shouldBe 123
        entry.kind shouldBe MediaKind.TV
        entry.externalIds["imdb"] shouldBe "tt11280740"
        entry.externalIds["simkl"] shouldBe "123"
        entry.score shouldBe 7.0
    }

    @Test
    fun `synced bookkeeping round-trips`() {
        val value = SimklSynced(1002, "watching", 8)
        SimklSynced.parse(value.encode()) shouldBe value
        SimklSynced.parse(SimklSynced(null, null, null).encode()) shouldBe SimklSynced(null, null, null)
    }
}
