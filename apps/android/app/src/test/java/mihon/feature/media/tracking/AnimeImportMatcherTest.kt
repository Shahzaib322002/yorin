package mihon.feature.media.tracking

import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import io.kotest.matchers.shouldBe
import kotlinx.serialization.json.JsonObject
import mihon.feature.media.runtime.MediaItem
import mihon.feature.media.tracking.importer.AnimeImportMatcher
import mihon.feature.media.ui.library.WatchStatus
import org.junit.jupiter.api.Test

class AnimeImportMatcherTest {

    private fun item(title: String, year: Int?, english: String? = null) = MediaItem(
        id = title, title = title, url = "/$title", cover = null, englishTitle = english, type = "TV", year = year,
        genres = emptyList(), subCount = null, dubCount = null, raw = JsonObject(emptyMap()),
    )

    private val entry = AnimeListEntry(
        remoteId = 1, libraryId = null, title = "Sousou no Frieren", status = AnimeStatus.REWATCHING, progress = 3,
        totalEpisodes = 28, score = 0.0, startDate = 0, finishDate = 0, updatedAt = 0, private = false,
        remoteUrl = "", altTitles = listOf("Frieren: Beyond Journey's End"), year = 2023,
    )

    @Test
    fun `picks the strong title match from any source and respects the year`() {
        val candidates = listOf(
            AnimeImportMatcher.Candidate(1, item("Frieren: Beyond Journey's End", 2023)),
            AnimeImportMatcher.Candidate(2, item("Sousou no Frieren", 2010)),
            AnimeImportMatcher.Candidate(3, item("Something Else", 2023)),
        )
        AnimeImportMatcher.best(entry, candidates)!!.sourceId shouldBe 1
        AnimeImportMatcher.best(entry, candidates.drop(2)) shouldBe null
    }

    @Test
    fun `list statuses land in the seeded categories`() {
        AnimeImportMatcher.category(AnimeStatus.REWATCHING) shouldBe WatchStatus.WATCHING
        AnimeImportMatcher.category(AnimeStatus.PLAN_TO_WATCH) shouldBe WatchStatus.PLAN_TO_WATCH
    }
}
