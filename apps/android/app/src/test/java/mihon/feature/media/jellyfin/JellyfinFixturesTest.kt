package mihon.feature.media.jellyfin

import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldContain
import io.kotest.matchers.string.shouldNotContain
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.core.MediaHttpResponse
import mihon.feature.media.core.StreamContainer
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows

/** `contracts/fixtures/jellyfin` against its answer key `expected.json`, as iOS and desktop check it. */
class JellyfinFixturesTest {

    private fun text(name: String): String =
        requireNotNull(javaClass.getResource("/jellyfin/$name")) { "missing fixture $name" }.readText()

    private fun fixture(name: String): JsonElement = Json.parseToJsonElement(text(name))

    private val e = fixture("expected.json").jsonObject
    private val base = e.s("base")
    private val client = e["authHeaders"]!!.jsonObject["client"]!!.jsonObject.let {
        ClientInfo(it.s("client"), it.s("device"), it.s("deviceId"), it.s("version"))
    }

    private fun JsonObject.s(key: String): String = this[key]!!.jsonPrimitive.content

    /** Numbers compared as doubles (`1` and `1.0` are the same). */
    private fun norm(v: JsonElement): JsonElement = when (v) {
        is JsonObject -> JsonObject(v.mapValues { norm(it.value) })
        is JsonArray -> JsonArray(v.map(::norm))
        is JsonNull -> v
        is JsonPrimitive -> if (!v.isString && v.booleanOrNull == null) JsonPrimitive(v.doubleOrNull) else v
    }

    private fun same(actual: JsonElement, expected: JsonElement?) {
        norm(actual) shouldBe norm(expected!!)
    }

    private fun obj(vararg pairs: Pair<String, Any?>) = JsonObject(
        pairs.associate { (k, v) ->
            k to when (v) {
                null -> JsonNull
                is JsonElement -> v
                is String -> JsonPrimitive(v)
                is Number -> JsonPrimitive(v)
                is Boolean -> JsonPrimitive(v)
                else -> error("unsupported $v")
            }
        },
    )

    private fun JellyfinCard.json() = obj(
        "url" to url,
        "title" to title,
        "kind" to kind.name.lowercase(),
        "year" to year,
        "posterUrl" to posterUrl,
        "caption" to caption,
        "episodeId" to episodeId,
    )

    private fun JellyfinEpisode.json() = obj(
        "url" to url,
        "season" to season,
        "number" to number,
        "title" to title,
        "stillUrl" to stillUrl,
        "summary" to summary,
        "airDateMs" to airDateMs,
        "durationMs" to durationMs,
        "positionMs" to positionMs,
        "played" to played,
    )

    private fun JellyfinDetails.json() = obj(
        "title" to title,
        "kind" to kind.name.lowercase(),
        "year" to year,
        "description" to description,
        "genres" to JsonArray(genres.map(::JsonPrimitive)),
        "rating" to rating,
        "certification" to certification,
        "status" to status,
        "posterUrl" to posterUrl,
        "backdropUrl" to backdropUrl,
        "externalIds" to JsonObject(externalIds.mapValues { JsonPrimitive(it.value) }),
        "cast" to JsonArray(cast.map { obj("name" to it.name, "role" to it.role) }),
        "director" to director,
        "studio" to studio,
        "runtimeMinutes" to runtimeMinutes,
    )

    private fun JellyfinStream.json() = obj(
        "mediaSourceId" to mediaSourceId,
        "url" to url,
        "container" to container,
        "quality" to quality,
        "label" to label,
        "sizeBytes" to sizeBytes,
        "audioLangs" to JsonArray(audioLangs.map(::JsonPrimitive)),
        "subtitles" to JsonArray(
            subtitles.map { obj("label" to it.label, "lang" to it.lang, "url" to it.url, "isDefault" to it.isDefault) },
        ),
    )

    @Test
    fun `server urls, kinds and the source id`() {
        e["normalizeServerUrl"]!!.jsonArray.forEach {
            val case = it.jsonObject
            JellyfinRules.normalizeServerUrl(case.s("input")) shouldBe case["output"]!!.jsonPrimitive.contentOrNull
        }
        e["serverKind"]!!.jsonArray.forEach {
            val case = it.jsonObject
            val info = ServerInfo.parse(fixture(case.s("file")))!!
            info.kind.raw shouldBe case.s("kind")
            info.name shouldBe case.s("name")
            info.id shouldBe case.s("id")
            info.version shouldBe case.s("version")
        }
        JellyfinRules.sourceId(e.s("serverId"), e.s("userId")) shouldBe
            e["sourceId"]!!.jsonObject["value"]!!.jsonPrimitive.long
    }

    @Test
    fun `auth headers`() {
        val a = e["authHeaders"]!!.jsonObject
        val token = a.s("token")
        fun map(h: Map<String, String>) = JsonObject(h.mapValues { JsonPrimitive(it.value) })
        same(map(JellyfinRules.headers(ServerKind.JELLYFIN, client, token)), a["jellyfin"])
        same(map(JellyfinRules.headers(ServerKind.JELLYFIN, client, null)), a["jellyfinNoToken"])
        same(map(JellyfinRules.headers(ServerKind.EMBY, client, token)), a["emby"])
        same(map(JellyfinRules.headers(ServerKind.EMBY, client, null)), a["embyNoToken"])
    }

    @Test
    fun `request paths`() {
        val p = e["paths"]!!.jsonObject
        val u = e.s("userId")
        JellyfinPaths.SYSTEM_INFO shouldBe p.s("systemInfo")
        JellyfinPaths.LOGOUT shouldBe p.s("logout")
        JellyfinPaths.AUTHENTICATE shouldBe e["authenticate"]!!.jsonObject.s("path")
        JellyfinPaths.views(u) shouldBe p.s("views")
        JellyfinPaths.library(u, "f137a2dd21bbc1b99aa5c0f6bf02a805", 60) shouldBe p.s("library")
        JellyfinPaths.latest(u, "f137a2dd21bbc1b99aa5c0f6bf02a805") shouldBe p.s("latest")
        JellyfinPaths.resume(u) shouldBe p.s("resume")
        JellyfinPaths.nextUp(u) shouldBe p.s("nextUp")
        val search = p["search"]!!.jsonObject
        JellyfinPaths.search(u, search.s("query")) shouldBe search.s("path")
        JellyfinPaths.item(u, "5c2f0e4d7a1b4c3e9f8a6b5d4c3e2f1a") shouldBe p.s("item")
        JellyfinPaths.episodes(u, "7e4b2a6f9c3d4e5fb1ac8d7f6e5a4b3c") shouldBe p.s("episodes")
        JellyfinPaths.playbackInfo(u, "aa000000000000000000000000000102") shouldBe p.s("playbackInfo")
        JellyfinPaths.played(u, "aa000000000000000000000000000102") shouldBe p.s("played")
        JellyfinPaths.PLAYING shouldBe p.s("playing")
        JellyfinPaths.PROGRESS shouldBe p.s("progress")
        JellyfinPaths.STOPPED shouldBe p.s("stopped")
    }

    @Test
    fun `sign-in answer and libraries`() {
        val want = e["authenticate"]!!.jsonObject
        val auth = JellyfinParser.auth(fixture("authenticate_by_name.json"))!!
        auth.token shouldBe want.s("token")
        auth.userId shouldBe want.s("userId")
        auth.userName shouldBe want.s("userName")
        auth.serverId shouldBe want.s("serverId")
        val libraries = JellyfinParser.libraries(fixture("views.json"))
            .map { obj("id" to it.id, "name" to it.name, "collectionType" to it.collectionType) }
        same(JsonArray(libraries), e["libraries"])
    }

    @Test
    fun `cards, details and episodes`() {
        e["cards"]!!.jsonObject.forEach { (file, want) ->
            same(JsonArray(JellyfinParser.cards(base, fixture(file)).map { it.json() }), want)
        }
        e["details"]!!.jsonObject.forEach { (file, want) ->
            same(JellyfinParser.details(base, fixture(file))!!.json(), want)
        }
        val episodes = e["episodes"]!!.jsonObject
        same(
            JsonArray(JellyfinParser.episodes(base, fixture("shows_episodes.json")).map { it.json() }),
            episodes["shows_episodes.json"],
        )
        same(
            JsonArray(listOf(JellyfinParser.movieEpisode(fixture("item_movie.json"))!!.json())),
            episodes["item_movie.json"],
        )
    }

    @Test
    fun `streams, ticks, reports and the watch-state merge`() {
        e["streams"]!!.jsonObject.forEach { (file, value) ->
            val want = value.jsonObject
            val info = JellyfinParser.playbackInfo(base, want.s("itemId"), fixture(file))
            info.playSessionId shouldBe want["playSessionId"]!!.jsonPrimitive.contentOrNull
            same(JsonArray(info.streams.map { it.json() }), want["streams"])
        }
        e["ticks"]!!.jsonArray.forEach {
            JellyfinRules.ticksToMs(it.jsonObject["ticks"]!!.jsonPrimitive.long) shouldBe
                it.jsonObject["ms"]!!.jsonPrimitive.long
        }
        val r = e["reports"]!!.jsonObject
        val input = r["input"]!!.jsonObject
        val report = JellyfinReport(
            input.s("itemId"),
            input.s("mediaSourceId"),
            input.s("playSessionId"),
            input["positionMs"]!!.jsonPrimitive.long,
        )
        same(report.playing(), r["playing"])
        same(report.progress(false), r["progress"])
        same(report.progress(true), r["progressPaused"])
        same(report.stopped(), r["stopped"])
        report.copy(playSessionId = null).stopped().containsKey("PlaySessionId") shouldBe false
        e["userDataMerge"]!!.jsonArray.forEach {
            val case = it.jsonObject
            val local = case["local"]!!.jsonObject
            val server = case["server"]!!.jsonObject
            val result = case["result"]!!.jsonObject
            JellyfinRules.mergeWatchState(
                local["seen"]!!.jsonPrimitive.booleanOrNull!!,
                local["positionMs"]!!.jsonPrimitive.long,
                server["played"]!!.jsonPrimitive.booleanOrNull!!,
                server["positionMs"]!!.jsonPrimitive.long,
            ) shouldBe (result["seen"]!!.jsonPrimitive.booleanOrNull!! to result["positionMs"]!!.jsonPrimitive.long)
        }
    }

    @Test
    fun `the player stream carries the header, never the token in the url`() {
        val info = JellyfinParser.playbackInfo(base, "aa000000000000000000000000000102", fixture("playback_info.json"))
        val headers = JellyfinRules.headers(ServerKind.JELLYFIN, client, "synthetic-access-token-0000")
        val stream = info.streams[0].toMediaStream(headers)
        stream.url shouldNotContain "synthetic-access-token"
        stream.headers.getValue("Authorization") shouldContain "Token=\"synthetic-access-token-0000\""
        stream.container shouldBe StreamContainer.MKV
        stream.subtitles.size shouldBe 2
    }

    /** Answers by path suffix and records every request. */
    private inner class Stub(private val answers: List<Triple<String, Int, String>>) : MediaHttp {
        val requests = mutableListOf<Triple<String, String, Map<String, String>>>()
        val bodies = mutableListOf<String?>()

        private fun answer(
            method: String,
            url: String,
            headers: Map<String, String>,
            body: String?,
        ): MediaHttpResponse {
            requests += Triple(method, url, headers)
            bodies += body
            val hit = answers.firstOrNull { url.endsWith(it.first) } ?: throw java.io.IOException("refused")
            return MediaHttpResponse(hit.second, if (hit.third.isEmpty()) "" else text(hit.third))
        }

        override suspend fun get(url: String, headers: Map<String, String>) = answer("GET", url, headers, null)

        override suspend fun postJson(url: String, body: String, headers: Map<String, String>) =
            answer("POST", url, headers, body)

        override suspend fun delete(url: String, headers: Map<String, String>) = answer("DELETE", url, headers, null)
    }

    @Test
    fun `sign-in flow and reports`() = runTest {
        val stub = Stub(
            listOf(
                Triple("/System/Info/Public", 200, "system_info_public.json"),
                Triple("/Users/AuthenticateByName", 200, "authenticate_by_name.json"),
                Triple("/Sessions/Playing/Progress", 204, ""),
                Triple("/Sessions/Playing", 204, ""),
            ),
        )
        val probe = JellyfinClient(stub, base, ServerKind.JELLYFIN, client)
        probe.systemInfo().kind shouldBe ServerKind.JELLYFIN
        val auth = probe.authenticate("sample-user", "sample-password")
        auth.token shouldBe "synthetic-access-token-0000"
        stub.requests[1].first shouldBe "POST"
        stub.requests[1].second shouldBe "$base/Users/AuthenticateByName"
        same(Json.parseToJsonElement(stub.bodies[1]!!), e["authenticate"]!!.jsonObject["body"])
        stub.requests[1].third.getValue("Authorization") shouldNotContain "Token="

        val signedIn = probe.signedIn(auth.token, auth.userId)
        signedIn.toString() shouldNotContain "synthetic-access-token"
        val input = e["reports"]!!.jsonObject["input"]!!.jsonObject
        val report = JellyfinReport(
            input.s("itemId"),
            input.s("mediaSourceId"),
            input.s("playSessionId"),
            input["positionMs"]!!.jsonPrimitive.long,
        )
        signedIn.reportPlaying(report)
        signedIn.reportProgress(report, paused = true)
        assertThrows<java.io.IOException> { signedIn.reportStopped(report) }
        stub.requests[3].second shouldBe "$base/Sessions/Playing/Progress"
        same(Json.parseToJsonElement(stub.bodies[3]!!), e["reports"]!!.jsonObject["progressPaused"])
        stub.requests[3].third.getValue("Authorization") shouldContain "Token="
    }

    @Test
    fun `wrong password and not a server`() = runTest {
        val stub = Stub(
            listOf(
                Triple("/Users/AuthenticateByName", 401, ""),
                Triple("/System/Info/Public", 404, ""),
            ),
        )
        val probe = JellyfinClient(stub, base, ServerKind.JELLYFIN, client)
        assertThrows<JellyfinException.Unauthorized> { probe.authenticate("sample-user", "nope") }
        assertThrows<JellyfinException.NotAServer> { probe.systemInfo() }
    }
}
