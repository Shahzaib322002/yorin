package mihon.feature.media.core

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonElement
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.params.ParameterizedTest
import org.junit.jupiter.params.provider.ValueSource

class EpisodeMapperTest {
    private val expected = Fixtures.json("anizip/expected.json")
    private val mapper = EpisodeMapper.fromAniZip(Fixtures.text("anizip/episodes.json"))

    private fun check(mapping: EpisodeMapping?, expect: JsonElement?) {
        val spec = expect.obj()
        if (spec == null) {
            assertNull(mapping)
            return
        }
        assertEquals(spec["key"].string(), mapping?.key)
        assertEquals(spec["entryEpisode"].int(), mapping?.entryEpisode)
        assertEquals(spec["absolute"].int(), mapping?.absolute)
        assertEquals(spec["tvdbSeason"].int(), mapping?.tvdbSeason)
        assertEquals(spec["tvdbEpisode"].int(), mapping?.tvdbEpisode)
        assertEquals(spec["isSpecial"].bool(), mapping?.isSpecial)
        assertEquals(spec["trackerEpisode"].int(), mapping?.trackerEpisode)
    }

    @Test
    fun `maps ani zip`() {
        assertEquals(expected["episodeCount"].int(), mapper.episodeCount)
        expected["byEntry"].objects().forEach { check(mapper.forEntry(it["entry"].int() ?: 0), it["expect"]) }
        expected["byAbsolute"].objects().forEach {
            assertEquals(it["entryEpisode"].int(), mapper.forAbsolute(it["absolute"].int() ?: 0)?.entryEpisode)
        }
        expected["byTvdb"].objects().forEach {
            check(mapper.forTvdb(it["season"].int() ?: 0, it["episode"].int() ?: 0), it["expect"])
        }
        assertEquals(expected["specials"].list().map { it.string() }, mapper.specials.map { it.key })
        expected["resolveSourceNumber"].objects().forEach {
            assertEquals(it["entryEpisode"].int(), mapper.resolveSourceNumber(it["number"].int() ?: 0), it.toString())
        }
    }

    @Test
    fun `prequel chain fallback`() {
        for (item in expected["prequelFallback"].objects()) {
            val entry = EpisodeMapper.entryFromAbsolute(
                item["number"].int() ?: 0,
                item["prequelCounts"].list().mapNotNull { it.int() },
                item["entryCount"].int(),
            )
            assertEquals(item["entryEpisode"].int(), entry, item.toString())
        }
    }
}

class AniSkipClientTest {
    private val expected = Fixtures.json("aniskip/expected.json")
    private val request = expected["request"].obj()!!
    private val malId = request["malId"].int()!!
    private val episode = request["episode"].int()!!
    private val duration = request["durationMs"].long()!!

    @Test
    fun `builds request`() {
        assertEquals(request["url"].string(), AniSkipClient.url(malId, episode, duration))
        assertEquals(request["cacheKey"].string(), AniSkipClient.cacheKey(malId, episode))
        assertEquals(request["cacheTtlMs"].long(), AniSkipClient.CACHE_TTL_MS)
    }

    @ParameterizedTest
    @ValueSource(strings = ["found.json", "not-found.json"])
    fun `fetches and caches`(file: String) = runBlocking {
        val spec = expected["responses"].obj()?.get(file).obj()!!
        val url = request["url"].string()!!
        val stub =
            StubMediaHttp(mapOf(url to MediaHttpResponse(spec["status"].int()!!, Fixtures.text("aniskip/$file"))))
        var now = 1_000_000L
        val client = AniSkipClient(stub) { now }

        val segments = spec["segments"].objects().map {
            SkipSegment(SkipType.fromRaw(it["type"].string())!!, it["startMs"].long()!!, it["endMs"].long()!!)
        }
        assertEquals(segments, client.skipTimes(malId, episode, duration))
        now += AniSkipClient.CACHE_TTL_MS - 1
        client.skipTimes(malId, episode, duration)
        assertEquals(1, stub.requests.size)
        now += 1
        client.skipTimes(malId, episode, duration)
        assertEquals(listOf(url, url), stub.requests)
    }

    @Test
    fun `network failure is empty and not cached`() = runBlocking {
        val stub = StubMediaHttp(emptyMap())
        val client = AniSkipClient(stub) { 0L }
        assertTrue(client.skipTimes(1, 1, 0).isEmpty())
        assertTrue(client.skipTimes(1, 1, 0).isEmpty())
        assertEquals(2, stub.requests.size)
    }
}

class OpenSubtitlesAddonTest {
    private val expected = Fixtures.json("opensubtitles/expected.json")

    @Test
    fun `builds urls`() {
        for (item in expected["urls"].objects()) {
            val url = OpenSubtitlesAddon.url(
                item["imdbId"].string().orEmpty(),
                item["season"].int(),
                item["episode"].int(),
            )
            assertEquals(item["url"].string(), url)
        }
    }

    @Test
    fun `language names`() {
        for (pair in expected["languageNames"].list()) {
            val (code, name) = pair.list()
            assertEquals(name.string(), MediaLanguage.displayName(code.string()), code.toString())
        }
    }

    @Test
    fun `fetches subtitles`() = runBlocking {
        val url = "https://opensubtitles-v3.strem.io/subtitles/series/tt0944947:1:2.json"
        val stub = StubMediaHttp(mapOf(url to MediaHttpResponse(200, Fixtures.text("opensubtitles/response.json"))))
        val refs = OpenSubtitlesAddon(stub).subtitles("tt0944947", 1, 2)
        val subtitles = expected["subtitles"].objects().map {
            SubtitleRef(it["url"].string().orEmpty(), it["label"].string().orEmpty(), it["lang"].string())
        }
        assertEquals(subtitles, refs)
        assertTrue(OpenSubtitlesAddon(StubMediaHttp(emptyMap())).subtitles("tt1").isEmpty())
    }
}
