package mihon.feature.media.stremio

import io.kotest.matchers.nulls.shouldBeNull
import io.kotest.matchers.shouldBe
import io.kotest.matchers.types.shouldBeInstanceOf
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.core.MediaHttpResponse
import org.junit.jupiter.api.Test
import java.nio.file.Files

/** The AniList format rule, a cache from the old rules, and adding a title while the check runs. */
class AnimeDetectRulesTest {

    private fun title(movie: Boolean = false) = AnimeDetect.StremioTitle(
        imdbId = "tt43691353",
        movie = movie,
        name = "Overgeared",
        year = 2026,
        genres = listOf("Animation"),
        country = "Japan",
    )

    @Test
    fun `series formats`() {
        val series = title()
        AnimeDetect.formatFits(series, "TV", 12) shouldBe true
        AnimeDetect.formatFits(series, "TV_SHORT", 12) shouldBe true
        AnimeDetect.formatFits(series, "ONA", null) shouldBe true
        AnimeDetect.formatFits(series, "ona", 12) shouldBe true
        AnimeDetect.formatFits(series, "OVA", null) shouldBe true
        AnimeDetect.formatFits(series, "OVA", 6) shouldBe true
        AnimeDetect.formatFits(series, "OVA", 1) shouldBe false
        AnimeDetect.formatFits(series, "MOVIE", 1) shouldBe false
        AnimeDetect.formatFits(series, "SPECIAL", 3) shouldBe false
    }

    @Test
    fun `movie formats`() {
        val movie = title(movie = true)
        AnimeDetect.formatFits(movie, "MOVIE", 1) shouldBe true
        AnimeDetect.formatFits(movie, "ONA", 1) shouldBe true
        AnimeDetect.formatFits(movie, "OVA", null) shouldBe true
        AnimeDetect.formatFits(movie, "SPECIAL", 1) shouldBe true
        AnimeDetect.formatFits(movie, "ONA", 12) shouldBe false
        AnimeDetect.formatFits(movie, "TV", 1) shouldBe false
    }

    @Test
    fun `Overgeared, an ONA, is anime`() {
        val overgeared = AnimeDetect.AniListCandidate(
            id = 212888,
            format = "ONA",
            country = "JP",
            year = 2026,
            romaji = "Overgeared",
            english = "Overgeared",
        )
        val d = AnimeDetect.afterAniList(title(), false, AnimeDetect.Answer.Found(listOf(overgeared)))
        d.shouldBeInstanceOf<AnimeDetect.Detection.Anime>().ids.anilistId shouldBe 212888L
    }

    private fun aniZip(delayMs: Long, asked: MutableList<String> = mutableListOf()) = MediaHttp { url, _ ->
        asked += url
        delay(delayMs)
        MediaHttpResponse(200, """{"mappings":{"anilist_id":212888}}""")
    }

    @Test
    fun `a not-anime answer cached by the old rules is asked again`() = runBlocking {
        val dir = Files.createTempDirectory("anime-detect").toFile()
        dir.resolve("tt43691353").writeText("${System.currentTimeMillis()}\n{\"result\":\"notAnime\"}")
        val asked = mutableListOf<String>()
        val d = AnimeDetector(aniZip(0, asked), dir).detect(title())
        d.shouldBeInstanceOf<AnimeDetect.Detection.Anime>()
        asked.size shouldBe 1
        dir.deleteRecursively()
        Unit
    }

    @Test
    fun `adding waits for a quick answer`() = runBlocking {
        val d = AnimeDetector(aniZip(20), null).detectForAdd(title(), this, waitMs = 5_000) { error("not late") }
        d.shouldBeInstanceOf<AnimeDetect.Detection.Anime>()
        Unit
    }

    @Test
    fun `a slow answer saves as before and arrives late`() = runBlocking {
        val late = CompletableDeferred<AnimeDetect.Detection>()
        val d = AnimeDetector(aniZip(300), null).detectForAdd(title(), this, waitMs = 20) { late.complete(it) }
        d.shouldBeNull()
        withTimeout(5_000) { late.await() }.shouldBeInstanceOf<AnimeDetect.Detection.Anime>()
        Unit
    }
}
