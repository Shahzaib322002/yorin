package mihon.feature.media.anilist

import io.kotest.matchers.shouldBe
import kotlinx.serialization.json.JsonObject
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.runtime.MediaEpisode
import org.junit.jupiter.api.Test

class AniListAnimeProviderTest {

    private val frieren = CatalogMedia(
        id = 154587,
        idMal = 52991,
        romaji = "Sousou no Frieren",
        english = "Frieren: Beyond Journey's End",
        userPreferred = "Sousou no Frieren",
        format = "TV",
        status = "FINISHED",
        episodes = 28,
        seasonYear = 2023,
        banner = "https://img/banner.jpg",
    )

    @Test
    fun `urls round-trip and match the anilist co path`() {
        AniListAnimeProvider.url(154587) shouldBe "anime/154587"
        AniListAnimeProvider.idOf("anime/154587") shouldBe 154587
        AniListAnimeProvider.episodeOf(AniListAnimeProvider.episodeUrl(154587, 3)) shouldBe (154587 to 3)
        AniListAnimeProvider.episodeOf("anime/154587") shouldBe null
        AniListAnimeProvider.idOf("watch/1") shouldBe null
    }

    @Test
    fun `episode count follows the airing schedule`() {
        AniListAnimeProvider.episodeCount(frieren, null) shouldBe 28
        AniListAnimeProvider.episodeCount(frieren.copy(status = "RELEASING", nextEpisode = 5), null) shouldBe 4
        AniListAnimeProvider.episodeCount(frieren.copy(episodes = null), 12) shouldBe 12
        AniListAnimeProvider.episodeCount(frieren.copy(status = "NOT_YET_RELEASED"), 12) shouldBe 0
        AniListAnimeProvider.episodeCount(frieren.copy(format = "MOVIE", episodes = null), null) shouldBe 1
    }

    @Test
    fun `detail carries the ids, english title and ani zip episode titles`() {
        val aniZip = """{"episodeCount":28,"episodes":{"1":{"title":{"en":"The Journey's End"},"image":"https://img/1.jpg"},
            "2":{"title":{"x-jat":"Sonna"}},"S1":{"title":{"en":"Special"}}}}"""
        val detail = AniListAnimeProvider.detail(frieren, aniZip, english = true)
        detail.item.title shouldBe "Frieren: Beyond Journey's End"
        detail.anilistId shouldBe 154587L
        detail.malId shouldBe 52991L
        detail.item.url shouldBe "anime/154587"
        detail.episodes.size shouldBe 28
        detail.episodes[0].title shouldBe "The Journey's End"
        detail.episodes[0].thumbnail shouldBe "https://img/1.jpg"
        detail.episodes[1].title shouldBe "Sonna"
        detail.episodes[2].title shouldBe null
        AniListAnimeProvider.detail(frieren, null, english = false).item.title shouldBe "Sousou no Frieren"
    }

    private fun episode(number: Double) =
        MediaEpisode("e$number", number, null, "src/$number", null, JsonObject(emptyMap()))

    @Test
    fun `source episode by number, or by position when the source counts on`() {
        val plain = (1..12).map { episode(it.toDouble()) }
        AniListAnimeProvider.sourceEpisode(plain, 3)?.url shouldBe "src/3.0"
        AniListAnimeProvider.sourceEpisode(plain, 13) shouldBe null
        val continued = (13..24).map { episode(it.toDouble()) }
        AniListAnimeProvider.sourceEpisode(continued, 2)?.url shouldBe "src/14.0"
    }

    @Test
    fun `streams are labelled with their source`() {
        AniListAnimeProvider.streamLabel("TestMedia", "HD-1") shouldBe "TestMedia · HD-1"
        AniListAnimeProvider.streamLabel("TestMedia", null) shouldBe "TestMedia"
        AniListAnimeProvider.streamLabel("TestMedia", "testmedia") shouldBe "TestMedia"
    }

    @Test
    fun `the confident match ranks first`() {
        val sequel = frieren.copy(id = 2, romaji = "Sousou no Frieren 2nd Season", english = null, userPreferred = null)
        val other = frieren.copy(id = 3, romaji = "Kusuriya no Hitorigoto", english = "The Apothecary Diaries")
        val ranked = AniListMatchRanking.ranked(listOf(other, sequel, frieren), listOf("Frieren: Beyond Journey's End"))
        ranked.first().first.id shouldBe 154587
        AniListMatchRanking.isConfident(ranked.first().second) shouldBe true
        AniListMatchRanking.isConfident(ranked.last().second) shouldBe false
    }
}
