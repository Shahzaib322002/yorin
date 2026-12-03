package mihon.feature.media.tracking

import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.data.track.anime.ScrobbleAction
import eu.kanade.tachiyomi.data.track.trakt.TraktRequests
import eu.kanade.tachiyomi.util.PkceUtil
import io.kotest.matchers.shouldBe
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okio.Buffer
import org.junit.jupiter.api.Test
import shiori.domain.media.model.MediaKind
import java.security.MessageDigest
import java.util.Base64

class TraktRequestsTest {

    private fun Request.json(): JsonObject = Json.parseToJsonElement(Buffer().also { body!!.writeTo(it) }.readUtf8())
        .jsonObject

    private fun JsonObject.str(key: String) = this[key]!!.jsonPrimitive.content

    @Test
    fun `pkce challenge is the base64url sha256 of the verifier`() {
        val codes = PkceUtil.generateS256Codes()
        val digest = MessageDigest.getInstance("SHA-256").digest(codes.codeVerifier.toByteArray())
        codes.codeChallenge shouldBe Base64.getUrlEncoder().withoutPadding().encodeToString(digest)
        (codes.codeVerifier.length in 43..128) shouldBe true
        codes.codeVerifier.all { it.isLetterOrDigit() || it == '-' || it == '_' } shouldBe true
    }

    @Test
    fun `authorize url carries the S256 challenge and the app redirect on auth host`() {
        val url = TraktRequests.authorizeUrl("cid", "chal", "st8").toHttpUrl()
        url.host shouldBe "auth.trakt.tv"
        url.encodedPath shouldBe "/oauth/authorize"
        url.queryParameter("response_type") shouldBe "code"
        url.queryParameter("client_id") shouldBe "cid"
        url.queryParameter("redirect_uri") shouldBe "mihon://trakt-auth"
        url.queryParameter("code_challenge") shouldBe "chal"
        url.queryParameter("code_challenge_method") shouldBe "S256"
        url.queryParameter("state") shouldBe "st8"
        TraktRequests.authorizeUrl("cid", "c", "s", TraktRequests.REDIRECT_OOB).toHttpUrl()
            .queryParameter("redirect_uri") shouldBe "urn:ietf:wg:oauth:2.0:oob"
    }

    @Test
    fun `token exchange sends the verifier and never a secret`() {
        val request = TraktRequests.exchange("cid", "abc", "verifier", TraktRequests.REDIRECT)
        request.url.toString() shouldBe "https://auth.trakt.tv/oauth/token"
        val body = request.json()
        body.str("grant_type") shouldBe "authorization_code"
        body.str("code_verifier") shouldBe "verifier"
        body.str("code") shouldBe "abc"
        body.containsKey("client_secret") shouldBe false
        TraktRequests.refresh("cid", "r1", TraktRequests.REDIRECT).json().str("grant_type") shouldBe "refresh_token"
    }

    @Test
    fun `token parse uses created_at and expires_in`() {
        val token = TraktRequests.parseToken(
            """{"access_token":"a","refresh_token":"r","expires_in":7776000,"created_at":1700000000}""",
            now = 0,
        )
        token.accessToken shouldBe "a"
        token.refreshToken shouldBe "r"
        token.expiresAt shouldBe (1_700_000_000L + 7_776_000L) * 1000
    }

    @Test
    fun `history body groups season codes per season`() {
        val body = TraktRequests.addHistory(MediaKind.TV, 1390, listOf(1001, 1002, 2001), watchedAt = 0).json()
        val show = body["shows"]!!.jsonArray.single().jsonObject
        show["ids"]!!.jsonObject.str("trakt") shouldBe "1390"
        val seasons = show["seasons"]!!.jsonArray.map { it.jsonObject }
        seasons.map { it.str("number") } shouldBe listOf("1", "2")
        seasons[0]["episodes"]!!.jsonArray.map { it.jsonObject.str("number") } shouldBe listOf("1", "2")
        seasons[0]["episodes"]!!.jsonArray[0].jsonObject.str("watched_at") shouldBe "1970-01-01T00:00:00Z"
        val movie = TraktRequests.addHistory(MediaKind.MOVIE, 7, emptyList(), null).json()
        movie["movies"]!!.jsonArray.single().jsonObject["ids"]!!.jsonObject.str("trakt") shouldBe "7"
        TraktRequests.removePlays(listOf(55L)).json()["ids"]!!.jsonArray.single().jsonPrimitive.content shouldBe "55"
    }

    @Test
    fun `scrobble sends show and episode numbers or the movie, with progress`() {
        val episode = TraktRequests.scrobble(ScrobbleAction.STOP, MediaKind.TV, 1390, 2005, 91.234f)
        episode.url.encodedPath shouldBe "/scrobble/stop"
        val body = episode.json()
        body["show"]!!.jsonObject["ids"]!!.jsonObject.str("trakt") shouldBe "1390"
        body["episode"]!!.jsonObject.str("season") shouldBe "2"
        body["episode"]!!.jsonObject.str("number") shouldBe "5"
        body.str("progress") shouldBe "91.23"
        val movie = TraktRequests.scrobble(ScrobbleAction.START, MediaKind.MOVIE, 7, 1, 0f)
        movie.url.encodedPath shouldBe "/scrobble/start"
        movie.json().containsKey("movie") shouldBe true
        movie.json().containsKey("episode") shouldBe false
    }

    @Test
    fun `ratings and watchlist bodies`() {
        val rate = TraktRequests.rate(MediaKind.TV, 1, 11).json()["shows"]!!.jsonArray.single().jsonObject
        rate.str("rating") shouldBe "10"
        TraktRequests.addWatchlist(MediaKind.MOVIE, 3).url.encodedPath shouldBe "/sync/watchlist"
        TraktRequests.removeWatchlist(MediaKind.MOVIE, 3).url.encodedPath shouldBe "/sync/watchlist/remove"
    }

    @Test
    fun `progress parses aired and watched episodes and the next one`() {
        val body = """
            {"aired":3,"completed":2,"last_watched_at":"2026-11-01T20:00:00.000Z",
             "seasons":[
               {"number":0,"episodes":[{"number":1,"completed":true}]},
               {"number":1,"episodes":[{"number":1,"completed":true},{"number":2,"completed":true}]},
               {"number":2,"episodes":[{"number":1,"completed":false}]}],
             "next_episode":{"season":2,"number":1,"title":"Return","first_aired":"2030-01-01T00:00:00.000Z"}}
        """.trimIndent()
        val progress = TraktRequests.parseProgress(body)
        progress.aired shouldBe listOf(1001, 1002, 2001)
        progress.watched shouldBe setOf(1001, 1002)
        progress.next shouldBe 2001
        progress.nextTitle shouldBe "Return"
        (progress.nextAiredAt > 0) shouldBe true
        (progress.lastWatchedAt > 0) shouldBe true
    }

    @Test
    fun `search, ratings and list parsers`() {
        val search = """[{"type":"show","score":1,"show":{"title":"Severance","year":2022,
            "ids":{"trakt":154997,"slug":"severance","tvdb":371980,"imdb":"tt11280740","tmdb":95396}}}]"""
        val item = TraktRequests.parseSearch(search).single()
        item.kind shouldBe MediaKind.TV
        item.traktId shouldBe 154997
        item.ids["imdb"] shouldBe "tt11280740"
        item.ids["tmdb"] shouldBe "95396"
        item.url shouldBe "https://trakt.tv/shows/severance"
        val ratings = """[{"rating":8,"type":"movie","movie":{"title":"X","ids":{"trakt":12}}}]"""
        TraktRequests.parseRatings(ratings, MediaKind.MOVIE) shouldBe mapOf(12L to 8)
        val list = """[{"listed_at":"2026-01-01T00:00:00.000Z","type":"movie",
            "movie":{"title":"Y","year":2020,"ids":{"trakt":5}}}]"""
        TraktRequests.parseList(list, MediaKind.MOVIE).single().traktId shouldBe 5
        val plays = """[{"id":9,"watched_at":"2026-01-02T00:00:00.000Z"},
            {"id":8,"watched_at":"2025-01-01T00:00:00.000Z"}]"""
        TraktRequests.parsePlays(plays).first().historyId shouldBe 9
        (Json.parseToJsonElement("[]") as JsonArray).size shouldBe 0
    }

    @Test
    fun `status is worked out from history, watchlist and whether the show ended`() {
        TraktRequests.status(MediaKind.MOVIE, 1, 1, true, false) shouldBe AnimeStatus.COMPLETED
        TraktRequests.status(MediaKind.TV, 10, 10, true, false) shouldBe AnimeStatus.COMPLETED
        TraktRequests.status(MediaKind.TV, 10, 10, false, false) shouldBe AnimeStatus.WATCHING
        TraktRequests.status(MediaKind.TV, 0, 10, false, true) shouldBe AnimeStatus.PLAN_TO_WATCH
        TraktRequests.status(MediaKind.TV, 0, 10, false, false) shouldBe null
        TraktRequests.kindOfUrl("https://trakt.tv/movies/inception") shouldBe MediaKind.MOVIE
        TraktRequests.kindOfUrl("https://trakt.tv/shows/1390") shouldBe MediaKind.TV
        val entry = TraktRequests.entry(null, 1, MediaKind.TV, AnimeStatus.WATCHING, 1002, 0, null, 0)
        entry.statusDerived shouldBe true
        (entry.score < 0) shouldBe true
    }
}
