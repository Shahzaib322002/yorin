package mihon.feature.media.stremio

import io.kotest.matchers.shouldBe
import kotlinx.coroutines.test.runTest
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.core.MediaHttpResponse
import mihon.feature.media.discover.MemoryCatalogCache
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows
import java.io.IOException

class StremioClientTest {

    private val base = "https://v3-cinemeta.strem.io/manifest.json"
    private val catalog = StremioCatalog("movie", "top", "Popular")

    private class Http(var status: Int = 200, var body: String = "", var fail: Boolean = false) : MediaHttp {
        val requests = mutableListOf<String>()
        override suspend fun get(url: String, headers: Map<String, String>): MediaHttpResponse {
            requests += url
            if (fail) throw IOException("offline")
            return MediaHttpResponse(status, body)
        }
    }

    @Test
    fun `catalogs are cached for six hours and served stale when the add-on fails`() = runTest {
        var now = 0L
        val http = Http(body = StremioFixtures.text("cinemeta_catalog_movie_top.json"))
        val client = StremioClient(http, MemoryCatalogCache(), now = { now })
        client.catalog(base, catalog).size shouldBe 3
        now += 5 * 60 * 60_000L
        client.catalog(base, catalog).size shouldBe 3
        http.requests.size shouldBe 1
        now += 2 * 60 * 60_000L
        http.fail = true
        client.catalog(base, catalog).size shouldBe 3
        http.requests.size shouldBe 2
    }

    @Test
    fun `a 404 means nothing there, other errors throw`() = runTest {
        val http = Http(status = 404)
        val client = StremioClient(http, MemoryCatalogCache())
        client.meta(base, "series", "tt0").shouldBe(null)
        client.streams(base, "series", "tt0:1:1") shouldBe emptyList()
        http.status = 500
        assertThrows<StremioHttpException> { client.streams(base, "series", "tt0:1:1") }
    }

    @Test
    fun `streams are always fetched fresh and cache keys hide the URL`() = runTest {
        val http = Http(body = """{"streams":[{"url":"https://x/a.m3u8"}]}""")
        val client = StremioClient(http, MemoryCatalogCache())
        client.streams(base, "movie", "tt1")
        client.streams(base, "movie", "tt1")
        http.requests.size shouldBe 2
        StremioClient.key("https://a.example/secret/manifest.json").contains("secret") shouldBe false
    }
}
