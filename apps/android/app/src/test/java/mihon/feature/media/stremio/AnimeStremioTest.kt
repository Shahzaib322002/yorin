package mihon.feature.media.stremio

import io.kotest.matchers.shouldBe
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.core.MediaHttpResponse
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.StreamOffer
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File

/** `contracts/fixtures/stremio-anime` and the rules of `docs/stremio-anime.md`, as desktop and iOS check them. */
class AnimeStremioTest {

    private fun fixture(name: String): String =
        requireNotNull(javaClass.getResource("/stremio-anime/$name")) { "missing fixture $name" }.readText()

    private fun kitsu(name: String) = AnimeStremio.parseKitsuMapping(fixture(name))

    @Test
    fun `kitsu mappings parse`() {
        kitsu("kitsu_mapping_anilist_series.json") shouldBe AnimeStremio.KitsuEntry(46474, "TV", 28)
        kitsu("kitsu_mapping_anilist_season2.json")?.id shouldBe 45857
        kitsu("kitsu_mapping_anilist_movie.json")?.isMovie shouldBe true
        kitsu("kitsu_mapping_empty.json") shouldBe null
        AnimeStremio.parseKitsuMapping("<html>") shouldBe null
        AnimeStremio.kitsuMappingUrl(AnimeStremio.Site.ANILIST, 154587) shouldBe
            "https://kitsu.io/api/edge/mappings?filter%5BexternalSite%5D=anilist%2Fanime" +
            "&filter%5BexternalId%5D=154587&include=item" +
            "&fields%5Bmappings%5D=externalSite,externalId,item&fields%5Banime%5D=subtype,episodeCount"
    }

    @Test
    fun `id precedence and per season refs`() {
        val aniZip = AnimeStremioBridge.parse(fixture("anizip_season2.json"))
        val (ids, movie) = AnimeStremio.ids(
            AnimeStremioBridge.Ids(),
            kitsu("kitsu_mapping_anilist_season2.json"),
            aniZip,
        )
        ids.kitsu shouldBe 45857
        ids.mal shouldBe 51009
        ids.imdb shouldBe "tt12343534"
        movie shouldBe false
        AnimeStremioBridge.videoRefs(ids, 1, movie = false).map { it.url } shouldBe listOf(
            "series/kitsu:45857:1",
            "anime/kitsu:45857:1",
            "series/mal:51009:1",
            "anime/mal:51009:1",
            "series/tt12343534:2:1",
            "anime/tt12343534:2:1",
        )
        val other = AnimeStremio.KitsuEntry(1, "TV")
        AnimeStremio.ids(AnimeStremioBridge.Ids(), other, aniZip).first.kitsu shouldBe 1
        AnimeStremio.ids(AnimeStremioBridge.Ids(), null, aniZip).first.kitsu shouldBe 45857
        AnimeStremio.ids(AnimeStremioBridge.Ids(kitsu = 7), other, aniZip).first.kitsu shouldBe 1
        AnimeStremio.ids(AnimeStremioBridge.Ids(kitsu = 7), null, aniZip).first.kitsu shouldBe 7
        val film = AnimeStremio.ids(AnimeStremioBridge.Ids(), kitsu("kitsu_mapping_anilist_movie.json"), null)
        film.second shouldBe true
        AnimeStremioBridge.videoRefs(film.first, 1, movie = true).first().url shouldBe "movie/kitsu:11614"
    }

    @Test
    fun `capability and defaults`() {
        val streams = StremioManifest.parse(fixture("stream_addon_manifest.json"))
        AnimeStremio.support(streams) shouldBe AnimeStremio.Support.KITSU
        AnimeStremio.useForAnime(streams, null) shouldBe true
        AnimeStremio.useForAnime(streams, false) shouldBe false
        val imdbOnly = StremioManifest.parse(StremioFixtures.manifest(id = "x.imdb"))
        AnimeStremio.support(imdbOnly) shouldBe AnimeStremio.Support.IMDB_ONLY
        AnimeStremio.useForAnime(imdbOnly, null) shouldBe false
        AnimeStremio.useForAnime(imdbOnly, true) shouldBe true
        val cinemeta = StremioManifest.parse(StremioFixtures.manifest(id = "c", resources = """["catalog","meta"]"""))
        AnimeStremio.support(cinemeta) shouldBe AnimeStremio.Support.NONE
        AnimeStremio.useForAnime(cinemeta, true) shouldBe false
        AnimeStremio.prefKey("test.example.streams") shouldBe "stremio_anime_test.example.streams"
    }

    @Test
    fun `each add-on is asked for the id it takes`() {
        val aniZip = AnimeStremioBridge.parse(fixture("anizip_season2.json"))
        val ids = AnimeStremio.ids(AnimeStremioBridge.Ids(), kitsu("kitsu_mapping_anilist_season2.json"), aniZip).first
        val refs = AnimeStremioBridge.videoRefs(ids, 3, movie = false)
        val manifests = listOf(
            StremioManifest.parse(fixture("stream_addon_manifest.json")),
            StremioManifest.parse(
                """{"id":"x.anime","name":"A","version":"1","types":["anime"],""" +
                    """"resources":[{"name":"stream","types":["anime"],"idPrefixes":["kitsu"]}]}""",
            ),
            StremioManifest.parse(StremioFixtures.manifest(id = "x.imdb", types = """["series"]""")),
        )
        manifests.map { m -> "${m.id} ${refs.first { m.answers("stream", it.type, it.id) }.url}" } shouldBe listOf(
            "test.example.streams series/kitsu:45857:3",
            "x.anime anime/kitsu:45857:3",
            "x.imdb series/tt12343534:2:3",
        )
    }

    @Test
    fun `release kinds`() {
        val cases = Json.parseToJsonElement(fixture("release-kinds.json")).jsonObject["cases"]!!.jsonArray
        (cases.size > 10) shouldBe true
        cases.forEach { item ->
            val obj = item.jsonObject
            val text = obj["text"]!!.jsonPrimitive.content
            val title = obj["title"]?.jsonPrimitive?.content
            (text to AnimeStremio.audio(text, title).name.lowercase()) shouldBe
                (text to obj["kind"]!!.jsonPrimitive.content)
        }
        AnimeStremio.Audio.BOTH.kind(StreamKind.SUB) shouldBe StreamKind.SUB
        AnimeStremio.Audio.BOTH.kind(null) shouldBe StreamKind.DUB
        AnimeStremio.Audio.SUB.kind(StreamKind.DUB) shouldBe StreamKind.SUB
    }

    @Test
    fun `classified streams carry their kind`() {
        val offer = StreamOffer(
            listOf(
                MediaStream("https://x/1.mkv", label = "T", detail = "Show - 01 [Dual Audio]"),
                MediaStream("https://x/2.mkv", label = "T", detail = "Show - 01 English Dub"),
                MediaStream("https://x/3.mkv", label = "T", detail = "[GroupA] Show - 01"),
            ),
        )
        AnimeStremio.classified(offer, "Show", StreamKind.SUB).streams.map { it.kind } shouldBe
            listOf(StreamKind.SUB, StreamKind.DUB, StreamKind.SUB)
    }

    @Test
    fun `kitsu answers are cached and misses fall back to mal`(@TempDir dir: File): Unit = runBlocking {
        val asked = mutableListOf<String>()
        var now = 1_000L
        val http = MediaHttp { url, _ ->
            asked += url
            val body = if ("anilist" in
                url
            ) {
                fixture("kitsu_mapping_empty.json")
            } else {
                fixture("kitsu_mapping_anilist_season2.json")
            }
            MediaHttpResponse(200, body)
        }
        val client = KitsuMappingClient(http, dir, now = { now })
        client.entry(anilist = 1, mal = 2)?.id shouldBe 45857
        client.entry(anilist = 1, mal = 2)?.id shouldBe 45857
        asked.size shouldBe 2
        now += AnimeStremio.MISS_MAX_AGE_MS + 1
        client.entry(anilist = 1, mal = 2)?.id shouldBe 45857
        asked.size shouldBe 3
    }
}
