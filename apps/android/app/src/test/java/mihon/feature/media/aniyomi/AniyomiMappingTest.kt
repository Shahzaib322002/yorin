package mihon.feature.media.aniyomi

import eu.kanade.tachiyomi.animesource.model.AnimeFilterList
import eu.kanade.tachiyomi.animesource.model.AnimesPage
import eu.kanade.tachiyomi.animesource.model.ChapterType
import eu.kanade.tachiyomi.animesource.model.SAnime
import eu.kanade.tachiyomi.animesource.model.SEpisode
import eu.kanade.tachiyomi.animesource.model.TimeStamp
import eu.kanade.tachiyomi.animesource.model.Track
import eu.kanade.tachiyomi.animesource.model.Video
import eu.kanade.tachiyomi.animesource.online.AnimeHttpSource
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.runBlocking
import mihon.feature.media.core.SkipSegment
import mihon.feature.media.core.SkipType
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.SubtitleRef
import mihon.feature.media.runtime.MediaRepoFormat
import okhttp3.Headers
import org.junit.jupiter.api.Test
import java.security.MessageDigest

class AniyomiMappingTest {

    @Test
    fun `details without url or title merge into the known title`() {
        // Like most sources' getAnimeDetails: a fresh SAnime with only the details set, url and title never assigned
        val details = SAnime.create().apply {
            description = "A story"
            genre = "Action, Drama"
            status = SAnime.ONGOING
        }
        val merged = AniyomiMapping.merged(AniyomiMapping.anime("/anime/42"), details)
        merged.url shouldBe "/anime/42"
        merged.title shouldBe ""
        merged.description shouldBe "A story"
        merged.status shouldBe SAnime.ONGOING
        merged.initialized shouldBe true
    }

    @Test
    fun `maps an anime and its details`() {
        val anime = SAnime.create().apply {
            url = "/anime/1"
            title = "A title"
            thumbnail_url = "https://example.invalid/cover.jpg"
            genre = "Action, Comedy ,"
            description = "About it"
            status = SAnime.COMPLETED
            author = "A studio"
        }
        val item = AniyomiMapping.item(anime)
        item.id shouldBe "/anime/1"
        item.url shouldBe "/anime/1"
        item.title shouldBe "A title"
        item.cover shouldBe "https://example.invalid/cover.jpg"
        item.genres shouldBe listOf("Action", "Comedy")

        val detail = AniyomiMapping.detail(anime, emptyList())
        detail.description shouldBe "About it"
        detail.status shouldBe "Completed"
        detail.studios shouldBe listOf("A studio")
    }

    @Test
    fun `episodes come oldest first and get numbers when the source has none`() {
        fun episode(url: String, number: Float) = SEpisode.create().apply {
            this.url = url
            name = "Episode $url"
            episode_number = number
        }
        val episodes = AniyomiMapping.episodes(listOf(episode("/e/3", 3f), episode("/e/x", -1f), episode("/e/1", 1f)))
        episodes.map { it.url } shouldBe listOf("/e/1", "/e/x", "/e/3")
        episodes.map { it.number } shouldBe listOf(1.0, 2.0, 3.0)
        episodes[0].title shouldBe "Episode /e/1"
    }

    @Test
    fun `maps a video with headers, subtitles and skips`() {
        val video = Video(
            videoUrl = "https://example.invalid/master.m3u8",
            videoTitle = "Hoster - 1080p",
            headers = Headers.headersOf("Referer", "https://example.invalid/"),
            subtitleTracks = listOf(Track("https://example.invalid/en.vtt", "English")),
            timestamps = listOf(
                TimeStamp(10.0, 100.5, "Opening", ChapterType.Opening),
                TimeStamp(1300.0, 1390.0, "Ending", ChapterType.Ending),
                TimeStamp(0.0, 5.0, "Other", ChapterType.Other),
            ),
        )
        val stream = AniyomiMapping.stream(video, Headers.headersOf("User-Agent", "x"), "Hoster")!!
        stream.url shouldBe "https://example.invalid/master.m3u8"
        stream.quality shouldBe "1080p"
        stream.label shouldBe "Hoster · Hoster - 1080p"
        stream.container shouldBe StreamContainer.sniff("https://example.invalid/master.m3u8")
        stream.headers shouldBe mapOf("Referer" to "https://example.invalid/")
        stream.subtitles shouldBe listOf(SubtitleRef("https://example.invalid/en.vtt", "English"))
        stream.skips shouldBe
            listOf(SkipSegment(SkipType.OP, 10_000, 100_500), SkipSegment(SkipType.ED, 1_300_000, 1_390_000))
    }

    @Test
    fun `a video without headers uses the source's, and one without a url is dropped`() {
        val fallback = Headers.headersOf("User-Agent", "x")
        val video = Video(videoUrl = "https://example.invalid/v.mp4", videoTitle = "720p", resolution = 720)
        val stream = AniyomiMapping.stream(video, fallback, "no_hoster_list")!!
        stream.headers shouldBe mapOf("User-Agent" to "x")
        stream.quality shouldBe "720p"
        stream.label shouldBe "720p"
        AniyomiMapping.stream(Video(videoUrl = "null", videoTitle = "x"), fallback) shouldBe null
    }

    @Test
    fun `titles reconnect to an installed extension by its source id`() = runBlocking {
        val source = FakeSource()
        // AnimeHttpSource's id, which Aniyomi backups store as BackupAnime.source
        val key = "fake/en/1"
        val bytes = MessageDigest.getInstance("MD5").digest(key.toByteArray())
        val expected = (0..7).map { bytes[it].toLong() and 0xff shl 8 * (7 - it) }.reduce(Long::or) and Long.MAX_VALUE
        source.id shouldBe expected

        val extension = AniyomiExtension.Installed(
            name = "Fake",
            pkgName = "eu.kanade.tachiyomi.animeextension.en.fake",
            versionName = "14.1",
            versionCode = 1,
            libVersion = 14.0,
            lang = "en",
            isNsfw = false,
            sources = listOf(source),
            signatures = listOf("sig"),
        )
        val host = AniyomiSourceHost(source, extension) { it }
        val entry = AniyomiExtensionManager.entry(extension, null, host)
        host.id shouldBe expected
        entry.sourceId shouldBe expected
        entry.format shouldBe MediaRepoFormat.ANIYOMI
        entry.verified shouldBe true

        val rows = host.getHome()
        rows.map { it.id } shouldBe listOf(AniyomiSourceHost.ROW_POPULAR)
        rows.single().items.single().url shouldBe "/anime/1"
        host.search("q").single().title shouldBe "Found q"
    }

    private class FakeSource : AnimeHttpSource() {
        override val name = "Fake"
        override val lang = "en"
        override val baseUrl = "https://example.invalid"
        override val supportsLatest = false

        private fun page(title: String) = AnimesPage(
            listOf(
                SAnime.create().apply {
                    url = "/anime/1"
                    this.title = title
                },
            ),
            false,
        )

        override suspend fun getPopularAnime(page: Int) = page("Popular")
        override suspend fun getSearchAnime(page: Int, query: String, filters: AnimeFilterList) = page("Found $query")
    }
}
