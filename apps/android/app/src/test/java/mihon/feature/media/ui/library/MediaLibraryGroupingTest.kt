package mihon.feature.media.ui.library

import io.kotest.matchers.shouldBe
import mihon.feature.media.ui.MediaLibrarySort
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.TvFilter
import org.junit.jupiter.api.Test
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaCategory
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaHistory
import shiori.domain.media.model.MediaKind

class MediaLibraryGroupingTest {

    private fun media(id: Long, title: String = "Show $id", kind: MediaKind = MediaKind.ANIME) =
        Media.create(1, "/show/$id", title).copy(id = id, kind = kind, favorite = true)

    private fun episode(id: Long, number: Double, seen: Boolean = false, position: Long = 0, duration: Long = 0) =
        MediaEpisode.create("/ep/$id", "Episode $number").copy(
            id = id,
            mediaId = 1,
            episodeNumber = number,
            seen = seen,
            positionMs = position,
            durationMs = duration,
        )

    @Test
    fun `progress, new episodes and resume come from the episodes`() {
        val episodes = listOf(episode(3, 3.0), episode(1, 1.0, seen = true), episode(2, 2.0, seen = true))
        val entry = MediaLibraryGrouping.entry(media(1), episodes, listOf(MediaHistory(1, 2, 500, 0)), emptyList())
        entry.total shouldBe 3
        entry.seen shouldBe 2
        // All from the first sync: none of them is new.
        entry.newEpisodes shouldBe 0
        entry.resume?.id shouldBe 3
        entry.lastWatched shouldBe 500
        entry.autoStatus shouldBe WatchStatus.WATCHING
    }

    @Test
    fun `an unfinished episode is resumed before the next unwatched one`() {
        val episodes = listOf(episode(1, 1.0, seen = true), episode(2, 2.0), episode(3, 3.0, position = 60_000))
        MediaLibraryGrouping.resumeEpisode(MediaLibraryGrouping.ordered(episodes))?.id shouldBe 3
    }

    @Test
    fun `nothing to resume before the first watch or after the last`() {
        MediaLibraryGrouping.resumeEpisode(listOf(episode(1, 1.0), episode(2, 2.0))) shouldBe null
        MediaLibraryGrouping.resumeEpisode(listOf(episode(1, 1.0, seen = true))) shouldBe null
    }

    @Test
    fun `status follows progress`() {
        MediaLibraryGrouping.entry(media(1), listOf(episode(1, 1.0, seen = true)), emptyList(), emptyList())
            .autoStatus shouldBe WatchStatus.COMPLETED
        MediaLibraryGrouping.entry(media(1), listOf(episode(1, 1.0)), emptyList(), emptyList())
            .autoStatus shouldBe WatchStatus.PLAN_TO_WATCH
    }

    @Test
    fun `entries go to their own categories, else to the status category`() {
        val categories = listOf(
            MediaCategory(10, "Watching", 0, 0),
            MediaCategory(11, "Plan to watch", 1, 0),
            MediaCategory(12, "Completed", 2, 0),
            MediaCategory(20, "Favourites", 3, 0),
        )
        val status = mapOf(WatchStatus.WATCHING to 10L, WatchStatus.PLAN_TO_WATCH to 11L, WatchStatus.COMPLETED to 12L)
        val watching = MediaLibraryGrouping.entry(
            media(1, "B"),
            listOf(episode(1, 1.0, seen = true), episode(2, 2.0)),
            emptyList(),
            emptyList(),
        )
        val planned = MediaLibraryGrouping.entry(media(2, "A"), listOf(episode(3, 1.0)), emptyList(), emptyList())
        val picked = MediaLibraryGrouping.entry(media(3, "C"), emptyList(), emptyList(), listOf(20L, 10L))

        val tabs = MediaLibraryGrouping.tabs(listOf(watching, planned, picked), categories, status, "All")

        tabs.map { it.category.id } shouldBe listOf(10L, 11L, 12L, 20L)
        tabs[0].entries.map { it.media.id } shouldBe listOf(1L, 3L)
        tabs[1].entries.map { it.media.id } shouldBe listOf(2L)
        tabs[2].entries shouldBe emptyList()
        tabs[3].entries.map { it.media.id } shouldBe listOf(3L)
    }

    @Test
    fun `without categories there is one All tab`() {
        val entry = MediaLibraryGrouping.entry(media(1), emptyList(), emptyList(), emptyList())
        val tabs = MediaLibraryGrouping.tabs(listOf(entry), emptyList(), emptyMap(), "All")
        tabs.single().category.name shouldBe "All"
        tabs.single().entries shouldBe listOf(entry)
    }

    @Test
    fun `continue watching is started unfinished titles, newest first`() {
        val old = MediaLibraryGrouping.entry(
            media(1),
            listOf(episode(1, 1.0, seen = true), episode(2, 2.0)),
            listOf(MediaHistory(1, 1, 100, 0)),
            emptyList(),
        )
        val recent = MediaLibraryGrouping.entry(
            media(2),
            listOf(episode(3, 1.0, position = 5_000)),
            listOf(MediaHistory(2, 3, 900, 0)),
            emptyList(),
        )
        val done = MediaLibraryGrouping.entry(
            media(3),
            listOf(episode(4, 1.0, seen = true)),
            listOf(MediaHistory(3, 4, 999, 0)),
            emptyList(),
        )
        MediaLibraryGrouping.continueWatching(listOf(old, recent, done)).map { it.media.id } shouldBe listOf(2L, 1L)
    }

    @Test
    fun `modes filter by kind and the shows and movies chip`() {
        val anime = media(1)
        val show = media(2, kind = MediaKind.TV)
        val movie = media(3, kind = MediaKind.MOVIE)
        listOf(anime, show, movie).filter { MediaLibraryGrouping.matches(it, MediaMode.ANIME) } shouldBe listOf(anime)
        listOf(anime, show, movie).filter { MediaLibraryGrouping.matches(it, MediaMode.MOVIES_TV) } shouldBe
            listOf(show, movie)
        listOf(show, movie).filter { MediaLibraryGrouping.matches(it, MediaMode.MOVIES_TV, TvFilter.MOVIES) } shouldBe
            listOf(movie)
        MediaLibraryGrouping.matches(anime, MediaMode.MANGA) shouldBe false
    }

    @Test
    fun `status categories round-trip through the preference`() {
        val map = mapOf(WatchStatus.WATCHING to 4L, WatchStatus.DROPPED to 9L)
        MediaLibraryGrouping.parseStatusCategories(MediaLibraryGrouping.formatStatusCategories(map)) shouldBe map
        MediaLibraryGrouping.parseStatusCategories(setOf("junk", "WATCHING=x")) shouldBe emptyMap()
    }

    @Test
    fun `labels and time left`() {
        episodeLabel(1.0, 5.0) shouldBe "S1·E5"
        episodeLabel(-1.0, 12.5) shouldBe "E12.5"
        remainingText(12 * 60_000, 24 * 60_000) shouldBe "12m"
        remainingText(5 * 60_000, 90 * 60_000) shouldBe "1h 25m"
        remainingText(0, 24 * 60_000) shouldBe null
    }

    @Test
    fun `title sort follows the shown title`() {
        val entries = listOf(
            MediaLibraryGrouping.entry(media(1, "Shingeki no Kyojin"), emptyList(), emptyList(), emptyList()),
            MediaLibraryGrouping.entry(media(2, "Boku no Hero Academia"), emptyList(), emptyList(), emptyList()),
        )
        val english = mapOf("Shingeki no Kyojin" to "Attack on Titan", "Boku no Hero Academia" to "My Hero Academia")
        MediaLibraryGrouping.sorted(entries, MediaLibrarySort.TITLE, false).map { it.media.id } shouldBe listOf(2L, 1L)
        MediaLibraryGrouping.sorted(entries, MediaLibrarySort.TITLE, false) { english.getValue(it.title) }
            .map { it.media.id } shouldBe listOf(1L, 2L)
    }
}
