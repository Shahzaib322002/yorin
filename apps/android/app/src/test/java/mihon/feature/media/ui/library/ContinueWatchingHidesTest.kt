package mihon.feature.media.ui.library

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaHistory

class ContinueWatchingHidesTest {

    private fun started(id: Long, lastSeen: Long) = MediaLibraryGrouping.entry(
        Media.create(1, "/show/$id", "Show $id").copy(id = id, favorite = true),
        listOf(MediaEpisode.create("/ep/$id", "Episode 1").copy(id = id, mediaId = id, positionMs = 5_000)),
        listOf(MediaHistory(id, id, lastSeen, 0)),
        emptyList(),
    )

    @Test
    fun `a removed title leaves the row until it is watched again`() {
        val a = started(1, lastSeen = 100)
        val b = started(2, lastSeen = 200)
        val stored = ContinueWatchingHides.hide(emptySet(), 1, at = 150)
        val hidden = ContinueWatchingHides.decode(stored)
        MediaLibraryGrouping.continueWatching(listOf(a, b), hidden = hidden).map { it.media.id } shouldBe listOf(2L)
        // Watched after it was removed: back in the row.
        val again = started(1, lastSeen = 300)
        MediaLibraryGrouping.continueWatching(listOf(again, b), hidden = hidden).map { it.media.id } shouldBe
            listOf(1L, 2L)
    }

    @Test
    fun `undo and a second removal replace the stored time`() {
        val stored = ContinueWatchingHides.hide(ContinueWatchingHides.hide(emptySet(), 1, at = 10), 1, at = 20)
        ContinueWatchingHides.decode(stored) shouldBe mapOf(1L to 20L)
        ContinueWatchingHides.unhide(stored, 1) shouldBe emptySet()
        ContinueWatchingHides.unhide(ContinueWatchingHides.hide(stored, 11, at = 5), 1) shouldBe setOf("11:5")
    }

    @Test
    fun `broken values are ignored`() {
        ContinueWatchingHides.decode(setOf("x:1", "2", "3:y", "4:40")) shouldBe mapOf(4L to 40L)
    }
}
