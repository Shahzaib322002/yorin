package mihon.feature.trackerimport

import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test
import shiori.domain.media.model.MediaKind

class TrackerImportRulesTest {

    private fun entry(
        id: Long,
        title: String,
        status: AnimeStatus = AnimeStatus.WATCHING,
        progress: Int = 0,
        malId: Long? = null,
        alt: List<String> = emptyList(),
        kind: MediaKind? = null,
        imdb: String? = null,
    ) = AnimeListEntry(
        remoteId = id, libraryId = null, title = title, status = status, progress = progress, totalEpisodes = 0,
        score = 0.0, startDate = 0, finishDate = 0, updatedAt = 0, private = false, remoteUrl = "", altTitles = alt,
        malId = malId, kind = kind, externalIds = imdb?.let { mapOf("imdb" to it) }.orEmpty(),
    )

    @Test
    fun `maps list statuses, rereading counts as current`() {
        TrackerImportRules.status(AnimeStatus.REWATCHING) shouldBe ImportStatus.CURRENT
        TrackerImportRules.status(AnimeStatus.ON_HOLD) shouldBe ImportStatus.PAUSED
        TrackerImportRules.malStatus("plan_to_read", false) shouldBe AnimeStatus.PLAN_TO_WATCH
        TrackerImportRules.malStatus("completed", true) shouldBe AnimeStatus.REWATCHING
        TrackerImportRules.malStatus("on_hold", false) shouldBe AnimeStatus.ON_HOLD
        TrackerImportRules.mangaCategory(ImportStatus.PLANNING) shouldBe "Plan to read"
        TrackerImportRules.mangaCategory(ImportStatus.PAUSED) shouldBe "Paused"
    }

    @Test
    fun `merges the same title across trackers by MAL id or title, keeping the furthest state`() {
        val items = TrackerImportRules.dedupe(
            ImportKind.MANGA,
            mapOf(
                ImportItem.ANILIST to listOf(
                    entry(10, "Berserk", AnimeStatus.PLAN_TO_WATCH, progress = 0, malId = 2),
                    entry(11, "Vagabond", progress = 40),
                ),
                ImportItem.MAL to listOf(
                    entry(2, "Berserk (Manga)", AnimeStatus.WATCHING, progress = 120, malId = 2),
                    entry(3, "vagabond", AnimeStatus.COMPLETED, progress = 30, malId = 3),
                    entry(4, "Monster", malId = 4),
                ),
            ),
        )
        items.size shouldBe 3
        val berserk = items.first { it.title == "Berserk" }
        berserk.status shouldBe ImportStatus.CURRENT
        berserk.progress shouldBe 120
        berserk.entries.keys shouldBe setOf(ImportItem.ANILIST, ImportItem.MAL)
        berserk.anilistId shouldBe 10
        val vagabond = items.first { it.title == "Vagabond" }
        vagabond.status shouldBe ImportStatus.COMPLETED
        vagabond.progress shouldBe 40
    }

    @Test
    fun `keeps a movie and a show of the same title apart`() {
        val items = TrackerImportRules.dedupe(
            ImportKind.MOVIES_TV,
            mapOf(
                7701L to listOf(
                    entry(1, "Dune", kind = MediaKind.MOVIE, imdb = "tt1160419"),
                    entry(2, "Dune", kind = MediaKind.TV, imdb = "tt0142032"),
                ),
                101L to listOf(entry(9, "Dune: Part One", kind = MediaKind.MOVIE, imdb = "tt1160419")),
            ),
        )
        items.size shouldBe 2
        items.first { it.entries.containsKey(101L) }.entries.keys shouldBe setOf(7701L, 101L)
    }

    @Test
    fun `scores titles over every alternative and needs a strong match`() {
        val ours = listOf("Shingeki no Kyojin", "Attack on Titan", "進撃の巨人")
        val candidates = listOf(
            listOf("Attack on Titan: Before the Fall"),
            listOf("Attack on Titan"),
            listOf("Shingeki no Kyojin 2"),
        )
        TrackerImportRules.bestMatch(ours, candidates) shouldBe 1
        TrackerImportRules.bestMatch(ours, listOf(listOf("One Piece"))) shouldBe null
    }

    @Test
    fun `marks only unread recognized chapters up to the progress`() {
        val chapters = listOf(
            Triple(1L, 1.0, false),
            Triple(2L, 2.0, true),
            Triple(3L, 2.5, false),
            Triple(4L, 3.0, false),
            Triple(5L, -1.0, false),
        )
        TrackerImportRules.chaptersToMarkRead(chapters, 2) shouldBe listOf(1L)
        TrackerImportRules.chaptersToMarkRead(chapters, 3) shouldBe listOf(1L, 3L, 4L)
        TrackerImportRules.chaptersToMarkRead(chapters, 0) shouldBe emptyList()
    }

    @Test
    fun `counts per status`() {
        val items = TrackerImportRules.dedupe(
            ImportKind.ANIME,
            mapOf(2L to listOf(entry(1, "A"), entry(2, "B"), entry(3, "C", AnimeStatus.DROPPED))),
        )
        TrackerImportRules.counts(items) shouldBe mapOf(ImportStatus.CURRENT to 2, ImportStatus.DROPPED to 1)
    }
}
